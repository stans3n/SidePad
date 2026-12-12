import AppKit
import Combine

@MainActor
final class Notebook: ObservableObject {
    @Published private(set) var record: NotebookRecord
    @Published private(set) var saveError: String?
    @Published private(set) var dirty = false
    @Published var syncing = false
    @Published var editing = false
    @Published var syncError: String?
    private var autosave: Task<Void, Never>?
    private let files: DocumentFiles
    private var revision: String?
    private(set) var unreadable = false
    weak var library: DocumentLibrary?
    var id: NotebookID { record.id }
    var linked: Bool { record.mirror?.grant.mode == .linked }
    var needsReview: Bool { record.mirror?.waitingForEditor == true }

    init(id: NotebookID, library: DocumentLibrary) {
        self.files = library.files
        self.library = library
        record = NotebookRecord(id: id)
        do {
            let (saved, hash) = try files.read(NotebookRecord.self, at: files.url(id))
            try saved?.validate(for: id)
            if let saved { record = saved }
            revision = hash
        } catch {
            unreadable = true
            saveError = (error as? NotebookError ?? .storage).localizedDescription
        }
    }

    /// Keep native IME edits responsive. The first edit starts a bounded save
    /// interval. Continued typing cannot push the write indefinitely into the future.
    func edit(_ text: String) {
        guard !unreadable, !linked, !text.utf8.elementsEqual(record.body.utf8) else { return }
        if let grant = record.mirror?.grant, library?.authorized(self, grant) != true {
            // A lost/restored manifest must not retroactively authorize typing
            // done while the UI showed Local Only.
            record.mirror = nil
            record.choice = .local
        }
        record.body = text
        record.modified = Date()
        if record.mirror != nil {
            record.mirror?.pending = true
            record.mirror?.issue = nil
        }
        dirty = true
        library?.editingChanged(self)
        guard autosave == nil else { return }
        autosave = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(280))
            guard !Task.isCancelled else { return }
            self?.flush()
        }
    }

    @discardableResult
    func flush() -> Bool {
        autosave?.cancel()
        autosave = nil
        guard dirty else { return !unreadable }
        do {
            try save(record)
            library?.saved(self)
            return true
        } catch { return false }
    }

    func verify() throws {
        guard !unreadable else { throw NotebookError.invalid }
        try files.verify(files.url(id), revision)
    }

    func save(_ next: NotebookRecord) throws {
        guard !unreadable else { throw NotebookError.invalid }
        do {
            try next.validate(for: id)
            revision = try files.write(next, to: files.url(id), expected: revision)
            record = next
            saveError = nil
            dirty = false
        } catch {
            let reason = error as? NotebookError ?? .storage
            saveError = reason.localizedDescription
            throw reason
        }
    }

    func focus(_ value: Bool) {
        editing = value
        if !value {
            flush()
            if needsReview { library?.refresh(self) }
        }
    }
}

@MainActor
final class DocumentLibrary: ObservableObject {
    let files: DocumentFiles
    private let injected: (any NotionDocumentRemote)?
    lazy var remote: any NotionDocumentRemote = injected ?? NotionDocumentClient(token: { [weak self] in
        guard let self, self.connected, let account = self.settings.keychainID else { throw NotebookError.denied }
        return try NotionKeychainCredentials(account: account).read()
    })
    let allowConnection: Bool
    let automated: Bool
    @Published private(set) var settings = LibrarySettings()
    @Published var message: String?
    @Published var connecting = false
    private var settingsRevision: String?
    private var settingsBlocked = false
    private var sessions: [NotebookID: Notebook] = [:]
    private var recent: [NotebookID] = []
    private var notifications = Set<AnyCancellable>()
    private var lastActivation: Date?
    private var active = Set<NotebookID>()
    private var connectAttempt = UUID()
    var projectAvailable: ((UUID) -> Bool)?
    var authenticatedBot: UUID?
    var jobs: [NotebookID: Task<Void, Never>] = [:]
    var generations: [NotebookID: UUID] = [:]
    var cooldown: Date?
    var processing: UUID?
    var connected: Bool { settings.bot != nil && allowConnection && !settingsBlocked }

    init(directory: URL, remote: (any NotionDocumentRemote)? = nil, allowConnection: Bool = true,
         automated: Bool = true) {
        files = DocumentFiles(directory: directory.standardizedFileURL)
        self.injected = remote
        self.allowConnection = allowConnection
        self.automated = automated
        do {
            let (saved, hash) = try files.read(LibrarySettings.self, at: files.manifest)
            try saved?.validate()
            if let saved { settings = saved }
            settingsRevision = hash
            if settings.bot == nil && settings.keychainID != nil {
                message = "A previous disconnect did not finish. Remove the remaining Keychain entry."
            }
        } catch {
            settingsBlocked = true
            message = "Storage settings cannot be read. Sync is disabled. The original file is unchanged."
        }
    }

    func start() {
        guard notifications.isEmpty else { return }
        for (center, name) in [(NotificationCenter.default, NSApplication.didBecomeActiveNotification),
                               (NSWorkspace.shared.notificationCenter, NSWorkspace.didWakeNotification)] {
            center.publisher(for: name).receive(on: RunLoop.main).sink { [weak self] _ in
                self?.resume(recoverQueue: name == NSWorkspace.didWakeNotification)
            }.store(in: &notifications)
        }
        NotificationCenter.default.publisher(for: NSApplication.willResignActiveNotification)
            .sink { [weak self] _ in self?.flushAll() }.store(in: &notifications)
        resume(recoverQueue: true)
    }

    func refreshOnReturn() { lastActivation = nil }

    func resume(now: Date = Date(), recoverQueue: Bool = false) {
        guard connected, automated else { return }
        guard recoverQueue || lastActivation.map({ now.timeIntervalSince($0) > 20 }) ?? true else { return }
        lastActivation = now
        // Only launch and wake need to reconstruct the persistent queue.
        // Ordinary returns must not churn through old notebooks on disk.
        let candidates = recoverQueue ? settings.grants : active.compactMap { sessions[$0]?.record.mirror?.grant }
        for grant in candidates {
            guard jobs[grant.document] == nil else { continue }
            let doc = document(grant.document)
            guard let state = doc.record.mirror, state.grant == grant, state.conflict == nil, !doc.syncing else { continue }
            if state.retryAt != nil || ((state.sent != nil || state.pending || doc.needsReview) && state.issue == nil)
                || active.contains(doc.id) {
                enqueue(doc, delay: 1)
            }
        }
    }

    func observe(_ doc: Notebook, visible: Bool) {
        if visible {
            active.insert(doc.id)
            if connected, automated, let mirror = doc.record.mirror, mirror.conflict == nil,
               doc.needsReview || (mirror.lastChecked.map({ Date().timeIntervalSince($0) > 60 }) ?? true) {
                enqueue(doc, delay: 1)
            }
        } else {
            active.remove(doc.id)
            doc.focus(false)
        }
    }

    func document(_ id: NotebookID) -> Notebook {
        let doc = sessions[id] ?? Notebook(id: id, library: self)
        sessions[id] = doc
        recent.removeAll { $0 == id }
        recent.append(id)
        while recent.count > 8, let oldest = recent.first(where: { key in
            key != id && !active.contains(key) && jobs[key] == nil &&
                sessions[key]?.dirty == false && sessions[key]?.syncing == false && sessions[key]?.editing == false
        }) {
            sessions.removeValue(forKey: oldest)
            recent.removeAll { $0 == oldest }
        }
        return doc
    }

    @discardableResult
    func flushAll() -> Bool {
        var allSaved = true
        for doc in sessions.values where doc.dirty {
            if !doc.flush() { allSaved = false }
        }
        return allSaved
    }

    func stop() {
        notifications.removeAll()
        connectAttempt = UUID()
        flushAll()
        for id in Array(jobs.keys) { cancel(id) }
    }

    private func saveSettings(_ next: LibrarySettings) throws {
        guard !settingsBlocked else { throw NotebookError.invalid }
        try next.validate()
        do {
            settingsRevision = try files.write(next, to: files.manifest, expected: settingsRevision)
        } catch { throw error as? NotebookError ?? .storage }
        settings = next
    }

    func changeRules(_ rules: StorageRules) throws {
        var next = settings
        next.rules = rules
        let revoked = settings.grants.filter { grant in
            let doc = document(grant.document)
            return doc.record.choice == .automatic && rules.resolve(doc.id, choice: .automatic) != grant.mode
        }
        for grant in revoked { cancel(grant.document) }
        next.grants.removeAll { revoked.contains($0) }
        try saveSettings(next)
        for grant in revoked { try detach(document(grant.document), choice: .automatic) }
    }

    func setDesktop(_ enabled: Bool) throws {
        var next = settings
        next.preferDesktop = enabled
        try saveSettings(next)
    }

    func connect(token: String) async {
        guard allowConnection, !connecting, settings.bot == nil, !settingsBlocked else { return }
        let attempt = UUID()
        connectAttempt = attempt
        connecting = true
        defer { if connectAttempt == attempt { connecting = false } }
        do {
            let key = token.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !key.isEmpty, key.utf8.count <= 8192,
                  key.utf8.allSatisfy({ (33...126).contains($0) }) else { throw NotionDocumentError.notConnected }
            let bot = try await NotionDocumentClient(token: { key }).testConnection()
            guard !Task.isCancelled, attempt == connectAttempt else { return }
            try files.verify(files.manifest, settingsRevision)
            guard settings.keychainID == nil else { throw NotionDocumentError.notConnected }
            let account = UUID()
            let vault = NotionKeychainCredentials(account: account)
            try vault.save(key)
            do { try authorize(bot: bot, account: account) }
            catch { try? vault.remove(); throw error }
            message = "Connection verified. Each page needs separate approval."
        } catch { message = (error as? NotionDocumentError ?? .notConnected).localizedDescription }
    }

    func authorize(bot: UUID, account: UUID = UUID()) throws {
        guard allowConnection, settings.bot == nil else { throw NotebookError.denied }
        var next = settings
        next.bot = bot
        next.keychainID = account
        next.grants = []
        try saveSettings(next)
        authenticatedBot = nil
    }

    func testConnection() async {
        guard connected, !connecting else { return }
        let attempt = UUID()
        connectAttempt = attempt
        connecting = true
        defer { if connectAttempt == attempt { connecting = false } }
        do {
            let id = try await remote.testConnection()
            guard attempt == connectAttempt else { return }
            guard id == settings.bot else { throw NotionDocumentError.notConnected }
            authenticatedBot = id
            message = "Connection verified."
        } catch {
            guard attempt == connectAttempt else { return }
            authenticatedBot = nil
            message = (error as? NotionDocumentError ?? .notConnected).localizedDescription
        }
    }

    func disconnect(removeToken: (() throws -> Void)? = nil) {
        guard allowConnection else { return }
        connectAttempt = UUID()
        authenticatedBot = nil
        connecting = false
        let revoked = settings.grants
        for id in Array(generations.keys) { cancel(id) }
        var next = settings
        next.grants = []
        next.bot = nil
        var errors: [String] = []
        func removeCredential(_ id: UUID) throws {
            if let removeToken { try removeToken() }
            else { try NotionKeychainCredentials(account: id).remove() }
        }
        do { try saveSettings(next) } catch {
            settingsBlocked = true
            errors.append("Sync paused. Could not persist disconnect. Check storage before reopening.")
            // A failed disk write must not leave working credentials for the
            // next launch. A stale process must never delete another grant's key.
            if let reason = error as? NotebookError, reason == .storage || reason == .busy,
               let id = settings.keychainID, (try? files.verify(files.manifest, settingsRevision)) != nil {
                do {
                    try removeCredential(id)
                    errors.append("The Keychain entry was removed. Retry disconnect after reopening.")
                } catch {
                    errors.append("Credentials may still be active. Revoke the integration in Notion before reopening.")
                }
            }
        }
        if !settingsBlocked {
            if let id = next.keychainID {
                do {
                    try removeCredential(id)
                    next.keychainID = nil
                    try saveSettings(next)
                } catch { errors.append("Could not finish removing the Keychain entry. Retry disconnect.") }
            }
            for grant in revoked {
                do { try detach(document(grant.document), choice: .local) }
                catch { errors.append("A local file needs review. Its permission was revoked.") }
            }
        }
        message = errors.isEmpty ? "Disconnected. No Notion pages were deleted." : errors.joined(separator: " ")
    }

    func effective(_ doc: Notebook) -> StorageChoice {
        guard let mirror = doc.record.mirror, authorized(doc, mirror.grant) else { return .local }
        return mirror.grant.mode
    }

    func authorized(_ doc: Notebook, _ grant: PageGrant) -> Bool {
        connected && settings.bot == grant.connection && grant.document == doc.id &&
            doc.record.mirror?.grant == grant && settings.grants.contains(grant) &&
            settings.rules.resolve(doc.id, choice: doc.record.choice) == grant.mode
    }

    func verifyAuthorization(_ doc: Notebook, _ grant: PageGrant) throws {
        guard authorized(doc, grant), !doc.dirty, !doc.unreadable else { throw NotebookError.denied }
        if case .project(let id) = doc.id, projectAvailable?(id) == false { throw NotebookError.denied }
        try files.verify(files.manifest, settingsRevision)
        try doc.verify()
    }

    /// Only a body explicitly reviewed for this page may reach the transport.
    /// There is deliberately no input for task projections, files or progress.
    func payload(_ doc: Notebook, grant: PageGrant) throws -> String {
        try verifyAuthorization(doc, grant)
        guard grant.mode == .sync, doc.record.mirror?.conflict == nil else { throw NotebookError.denied }
        try NotionMarkdownPolicy.validate(doc.record.body)
        return doc.record.body
    }

    func bind(_ doc: Notebook, choice: StorageChoice, page: UUID, reviewedBody: String) throws {
        guard connected, let bot = settings.bot, doc.record.mirror == nil, doc.flush(),
              reviewedBody.utf8.elementsEqual(doc.record.body.utf8) else { throw NotebookError.denied }
        let mode = settings.rules.resolve(doc.id, choice: choice)
        guard mode == .sync || mode == .linked else { throw NotebookError.denied }
        if mode == .sync { try NotionMarkdownPolicy.validate(reviewedBody) }
        guard !settings.grants.contains(where: { $0.page == page || $0.document == doc.id }) else { throw NotebookError.inUse }
        let grant = PageGrant(document: doc.id, page: page, mode: mode, connection: bot)
        var record = doc.record
        record.choice = choice
        record.mirror = PageMirror(grant: grant)
        try doc.save(record)
        var next = settings
        next.grants.append(grant)
        do { try saveSettings(next) }
        catch { try? detach(doc, choice: .local); throw error }
        if automated { enqueue(doc, delay: 0) }
    }

    func detach(_ doc: Notebook, choice: StorageChoice = .local) throws {
        guard [.local, .automatic].contains(choice) else { throw NotebookError.denied }
        cancel(doc.id)
        if settings.grants.contains(where: { $0.document == doc.id }) {
            var next = settings
            next.grants.removeAll { $0.document == doc.id }
            try saveSettings(next)
        }
        var record = doc.record
        record.mirror = nil
        record.choice = choice
        try doc.save(record)
        doc.syncError = nil
    }
}
