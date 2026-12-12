import Foundation

extension DocumentLibrary {
    func cancel(_ id: NotebookID) {
        generations.removeValue(forKey: id)
        jobs.removeValue(forKey: id)?.cancel()
    }

    func editingChanged(_ doc: Notebook) {
        if !doc.syncing { cancel(doc.id) }
    }

    func saved(_ doc: Notebook) {
        guard automated, !doc.syncing, let mirror = doc.record.mirror, mirror.pending,
              mirror.conflict == nil, authorized(doc, mirror.grant) else { return }
        enqueue(doc, delay: 1.6)
    }

    func refresh(_ doc: Notebook) {
        guard !doc.syncing, doc.flush(), doc.record.mirror?.conflict == nil else { return }
        enqueue(doc, delay: 0)
    }

    /// One sleeping job per pending document and at most one active network
    /// operation. Pending state is in the atomic local snapshot, never in the timer.
    func enqueue(_ doc: Notebook, delay: TimeInterval) {
        guard !doc.syncing, let mirror = doc.record.mirror, authorized(doc, mirror.grant) else { return }
        cancel(doc.id)
        let generation = UUID()
        generations[doc.id] = generation
        let hold = max(delay, mirror.retryAt?.timeIntervalSinceNow ?? 0, cooldown?.timeIntervalSinceNow ?? 0)
        jobs[doc.id] = Task { [weak self, weak doc] in
            if hold > 0 {
                try? await Task.sleep(for: .seconds(min(hold, 86_400)))
            }
            guard !Task.isCancelled, let self, let doc, self.generations[doc.id] == generation else { return }
            if self.processing != nil || (self.cooldown?.timeIntervalSinceNow ?? 0) > 0 ||
               (doc.record.mirror?.retryAt?.timeIntervalSinceNow ?? 0) > 0 {
                self.enqueue(doc, delay: 1)
                return
            }
            self.processing = generation
            await self.reconcile(doc, generation: generation)
            self.processing = nil
            guard self.generations[doc.id] == generation else { return }
            self.jobs.removeValue(forKey: doc.id)
            self.generations.removeValue(forKey: doc.id)
            guard let current = doc.record.mirror, current.conflict == nil, doc.saveError == nil,
                  doc.syncError == nil || current.retryAt != nil,
                  !doc.needsReview, !doc.dirty, current.retryAt != nil || (current.pending && current.issue == nil)
            else { return }
            self.enqueue(doc, delay: 1.6)
        }
    }

    /// Exposed to the deterministic test driver without waiting for debounce.
    func reconcile(_ doc: Notebook, generation: UUID = UUID()) async {
        guard !doc.syncing, doc.flush(), let start = doc.record.mirror,
              start.conflict == nil, authorized(doc, start.grant) else { return }
        let grant = start.grant
        generations[doc.id] = generation
        doc.syncing = true
        doc.syncError = nil
        defer {
            doc.syncing = false
            if jobs[doc.id] == nil { generations.removeValue(forKey: doc.id) }
        }
        func stillValid() throws {
            try Task.checkCancellation()
            guard generations[doc.id] == generation, authorized(doc, grant) else { throw CancellationError() }
            guard doc.flush() else { throw NotebookError.storage }
            try verifyAuthorization(doc, grant)
        }
        do {
            try stillValid()
            if authenticatedBot != grant.connection {
                let bot = try await remote.testConnection()
                try stillValid()
                guard bot == grant.connection else { throw NotionDocumentError.notConnected }
                authenticatedBot = bot
            }
            let page = try await remote.fetch(pageID: grant.page)
            try stillValid()
            guard page.pageID == grant.page else { throw NotionDocumentError.invalidResponse }
            var record = doc.record
            var state = record.mirror!
            state.retryAt = nil
            state.issue = nil
            let same = NotionMarkdownPolicy.equivalent
            if grant.mode == .linked {
                state.base = page.markdown
                state.pending = false
                state.lastChecked = Date()
                state.attempts = 0
                if !page.isEditable { state.issue = "Partial preview. Open in Notion for the complete page." }
                record.mirror = state
                try doc.save(record)
                return
            }
            // Never turn an unreadable or truncated response into a blank import.
            guard page.isEditable else {
                try conflict(page, in: doc)
                return
            }
            try NotionMarkdownPolicy.validate(page.markdown)
            if same(record.body, page.markdown) {
                try confirmed(page, in: doc)
                return
            }
            if let sent = state.sent {
                // A process may have died at any point after the write intent.
                // Unknown outcomes always require a new read, never a second blind PATCH.
                if same(sent, page.markdown) { try confirmed(page, in: doc) }
                else { try conflict(page, in: doc) }
                return
            }

            let blankRemote = page.markdown.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            let blankLocal = record.body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            let changedRemotely = state.base.map { !same($0, page.markdown) } ?? !blankRemote
            let changedLocally = state.base.map { !same($0, record.body) } ?? !blankLocal
            if changedRemotely && changedLocally {
                try conflict(page, in: doc)
                return
            }
            if changedRemotely {
                if doc.editing {
                    state.waitingForEditor = true
                    record.mirror = state
                    try doc.save(record)
                    return
                }
                // Blank remote content can be accidental. Preserve the old local body for review.
                if blankRemote && !blankLocal { try conflict(page, in: doc); return }
                try confirmed(page, in: doc, importing: true)
                return
            }

            let body = try payload(doc, grant: grant)
            guard !body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                try conflict(page, in: doc)
                return
            }
            state.sent = body
            state.pending = true
            record.mirror = state
            try doc.save(record)
            try stillValid()
            let verified = try await remote.update(expected: page, markdown: body) {
                // The REST adapter awaits its own preflight. Recheck both files at
                // dispatch so a revoked grant cannot survive that suspension.
                try stillValid()
                guard authenticatedBot == grant.connection else { throw NotionDocumentError.notConnected }
                if !doc.record.body.utf8.elementsEqual(body.utf8) {
                    var newer = doc.record
                    newer.mirror?.sent = nil
                    try doc.save(newer)
                    throw CancellationError()
                }
            }
            try stillValid()
            guard verified.pageID == page.pageID, verified.isEditable, same(verified.markdown, body) else {
                throw NotionDocumentError.uncertainWrite
            }
            // A newer local edit during PATCH stays queued against the confirmed base.
            try confirmed(verified, in: doc)
        } catch is CancellationError {
            return
        } catch {
            guard generations[doc.id] == generation, !Task.isCancelled, authorized(doc, grant) else { return }
            if let reason = error as? NotebookError {
                doc.syncError = reason.localizedDescription
                return
            }
            let failure = error as? NotionDocumentError ?? .unavailable
            if failure == .notConnected { authenticatedBot = nil }
            var record = doc.record
            guard var state = record.mirror else { return }
            state.issue = failure == .offline ? PageMirror.offlineCode : failure.errorDescription
            doc.syncError = state.issueMessage
            state.attempts = min(10, state.attempts + 1)
            state.retryAt = nil
            if let delay = failure.retryAfter {
                cooldown = Date().addingTimeInterval(delay)
            }
            // A preflight read can fail before a PATCH starts. An earlier
            // ambiguous intent must survive a throttled reconciliation read.
            if failure.isRetryable && start.sent == nil {
                state.sent = nil
            }
            if failure.isRetryable || failure.requiresReconciliation {
                let wait = max(failure.retryAfter ?? 0, min(3600, pow(2, Double(state.attempts))))
                state.retryAt = Date().addingTimeInterval(wait)
            }
            // A stale preflight must never get silently re-issued as a fresh edit.
            // For non-retryable failures, retain a possibly-sent intent for manual refresh.
            record.mirror = state
            try? doc.save(record)
        }
    }

    private func confirmed(_ remote: NotionDocumentPage, in doc: Notebook, importing: Bool = false) throws {
        var record = doc.record
        guard let grant = record.mirror?.grant, grant.page == remote.pageID else { throw NotebookError.denied }
        if importing { record.body = remote.markdown; record.modified = Date() }
        var state = PageMirror(grant: grant)
        state.base = remote.markdown
        state.lastChecked = Date()
        state.pending = !NotionMarkdownPolicy.equivalent(record.body, remote.markdown)
        record.mirror = state
        try doc.save(record)
        doc.syncError = nil
    }

    private func conflict(_ remote: NotionDocumentPage, in doc: Notebook) throws {
        var record = doc.record
        record.mirror?.conflict = remote
        record.mirror?.waitingForEditor = nil
        record.mirror?.issue = nil
        record.mirror?.retryAt = nil
        try doc.save(record)
    }

    /// The user sees both versions. A subsequent upload still requires a fresh
    /// comparison with the inspected remote. Keep a private rollback copy on disk.
    func resolve(_ doc: Notebook, reviewed: NotebookRecord, result: String) throws {
        guard !doc.editing, !doc.syncing, doc.flush(), doc.record == reviewed,
              let state = reviewed.mirror, let remote = state.conflict,
              remote.isEditable, remote.pageID == state.grant.page else { throw NotebookError.changed }
        try verifyAuthorization(doc, state.grant)
        try NotionMarkdownPolicy.validate(result)
        let backup = files.directory.appendingPathComponent("review-" + UUID().uuidString + ".json")
        try files.write(reviewed, to: backup, expected: nil)
        var next = reviewed
        next.body = result
        next.modified = Date()
        next.mirror = PageMirror(grant: state.grant, base: remote.markdown)
        try doc.save(next)
        doc.syncError = nil
        if automated { enqueue(doc, delay: 0) }
    }
}
