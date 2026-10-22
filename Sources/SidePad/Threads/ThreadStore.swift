import Foundation
import Combine

enum ThreadStoreError: LocalizedError {
    case invalidHierarchy(String)
    case invalidFile(String)
    case externalChange
    case readOnly(String)
    case recoveryRequired(String)

    var errorDescription: String? {
        switch self {
        case .invalidHierarchy(let reason), .invalidFile(let reason): return reason
        case .externalChange: return "Markdown files changed outside SidePad. Your draft was not saved. Reload the files, then review or save your draft as a new Thread."
        case .readOnly(let reason): return "Threads are read-only until a successful reload. \(reason)"
        case .recoveryRequired(let path): return "An interrupted Thread transaction needs recovery. Original files and planned changes are preserved at \(path). See docs/threads/MARKDOWN_SCHEMA.md before reloading."
        }
    }
}

@MainActor
final class ThreadStore: ObservableObject {
    @Published private(set) var threads: [ThreadRecord] = []
    @Published var errorMessage: String?
    @Published private(set) var isReadOnly = false
    let directory: URL

    private struct Loaded {
        var url: URL
        var markdown: ThreadMarkdown
    }
    private struct Mutation {
        var url: URL
        var before: Data?
        var after: Data?
    }
    private var documents: [UUID: Loaded] = [:]
    private var snapshot: [URL: Data] = [:]
    private let fileManager = FileManager.default
    private static let transactionPrefix = ".thread-transaction-"
    /// Fault injection before a file mutation; used only by deterministic rollback tests.
    var writeFailureInjector: ((Int) throws -> Void)?

    nonisolated static var defaultDirectory: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("SidePad/Threads", isDirectory: true)
    }

    init(directory: URL = ThreadStore.defaultDirectory) {
        self.directory = directory.standardizedFileURL
        do { try reload() }
        catch { errorMessage = error.localizedDescription }
    }

    func fileURL(for id: UUID) -> URL {
        documents[id]?.url ?? directory.appendingPathComponent(id.uuidString.lowercased() + ".md")
    }

    /// Reload is explicit. A failed reload preserves the last valid model and blocks mutation.
    func reload() throws {
        do {
            try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
            if let pending = try fileManager.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
                .first(where: { $0.lastPathComponent.hasPrefix(Self.transactionPrefix) }) {
                throw ThreadStoreError.recoveryRequired(pending.path)
            }
            let disk = try readSnapshot()
            var loaded: [UUID: Loaded] = [:]
            for url in disk.keys.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
                guard let source = String(data: disk[url]!, encoding: .utf8) else {
                    throw ThreadStoreError.invalidFile("\(url.lastPathComponent) is not UTF-8 Markdown.")
                }
                let markdown: ThreadMarkdown
                do { markdown = try ThreadMarkdown.parse(source) }
                catch { throw ThreadStoreError.invalidFile("\(url.lastPathComponent): \(error.localizedDescription)") }
                guard UUID(uuidString: url.deletingPathExtension().lastPathComponent) == markdown.record.id else {
                    throw ThreadStoreError.invalidFile("\(url.lastPathComponent): filename must match its frontmatter UUID.")
                }
                guard loaded[markdown.record.id] == nil else {
                    throw ThreadStoreError.invalidFile("Duplicate Thread UUID: \(markdown.record.id)")
                }
                loaded[markdown.record.id] = Loaded(url: url, markdown: markdown)
            }
            let parsedRecords: [ThreadRecord] = loaded.values.map { $0.markdown.record }
            let records = parsedRecords.sorted { (lhs: ThreadRecord, rhs: ThreadRecord) -> Bool in
                if lhs.title == rhs.title { return lhs.id.uuidString < rhs.id.uuidString }
                return lhs.title.localizedStandardCompare(rhs.title) == .orderedAscending
            }
            try Self.validateHierarchy(records)
            documents = loaded
            snapshot = disk
            threads = records
            isReadOnly = false
            errorMessage = nil
        } catch {
            isReadOnly = true
            errorMessage = error.localizedDescription
            throw error
        }
    }

    func save(_ record: ThreadRecord) throws {
        var records = threads
        if let index = records.firstIndex(where: { $0.id == record.id }) { records[index] = record }
        else { records.append(record) }
        try commit(records)
    }

    /// Check persisted evidence without changing the loaded model or writing any files.
    func verifyUnchanged() throws {
        guard !isReadOnly else { throw ThreadStoreError.readOnly(errorMessage ?? "Fix the Markdown files and reload.") }
        guard try readSnapshot() == snapshot else { throw ThreadStoreError.externalChange }
    }

    /// Replace the collection, including removals used to undo an earlier creation batch.
    func commit(_ records: [ThreadRecord]) throws {
        do {
            try verifyUnchanged()
            try Self.validateHierarchy(records)
            var desired: [URL: Data] = [:]
            var loaded: [UUID: Loaded] = [:]
            for record in records {
                if let existing = documents[record.id], existing.markdown.record == record {
                    loaded[record.id] = existing
                    desired[existing.url] = snapshot[existing.url]
                    continue
                }
                let source = try documents[record.id]?.markdown.updating(record) ?? ThreadMarkdown.serialize(record)
                let parsed = try ThreadMarkdown.parse(source)
                let url = fileURL(for: record.id)
                let data = Data(source.utf8)
                guard data.count <= 5 * 1_024 * 1_024 else {
                    throw ThreadStoreError.invalidFile("\(url.lastPathComponent): prototype Thread size limit is 5 MiB.")
                }
                desired[url] = data
                loaded[record.id] = Loaded(url: url, markdown: parsed)
            }
            try Self.validateHierarchy(loaded.values.map(\.markdown.record))
            let mutations = Set(snapshot.keys).union(desired.keys).sorted(by: { $0.path < $1.path }).compactMap { url -> Mutation? in
                guard snapshot[url] != desired[url] else { return nil }
                return Mutation(url: url, before: snapshot[url], after: desired[url])
            }
            if !mutations.isEmpty { try apply(mutations) }
            documents = loaded
            snapshot = desired
            // Disk timestamps use ISO 8601 millisecond precision; publish the canonical parsed values.
            threads = records.compactMap { loaded[$0.id]?.markdown.record }
            errorMessage = nil
        } catch {
            errorMessage = error.localizedDescription
            throw error
        }
    }

    static func validateHierarchy(_ records: [ThreadRecord]) throws {
        var byID: [UUID: ThreadRecord] = [:]
        var eventsByID: [UUID: ProgressEvent] = [:]
        for record in records {
            guard byID[record.id] == nil else { throw ThreadStoreError.invalidHierarchy("Duplicate Thread UUID: \(record.id)") }
            guard !record.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  !record.title.contains(where: { $0.isNewline || $0 == "\0" }),
                  record.createdAt.timeIntervalSince1970.isFinite, record.updatedAt.timeIntervalSince1970.isFinite,
                  record.lastActivity.timeIntervalSince1970.isFinite else {
                throw ThreadStoreError.invalidHierarchy("Thread titles must be nonempty single lines and timestamps must be valid.")
            }
            byID[record.id] = record
            try ProgressEvent.validate(record.progressEvents)
            for event in record.progressEvents {
                if let existing = eventsByID[event.id], existing != event {
                    throw ThreadStoreError.invalidHierarchy("Conflicting copies of progress event UUID: \(event.id)")
                }
                eventsByID[event.id] = event
            }
        }
        var checked = Set<UUID>()
        for record in records {
            var path = Set<UUID>()
            var current: UUID? = record.id
            while let id = current, !checked.contains(id) {
                guard path.insert(id).inserted else { throw ThreadStoreError.invalidHierarchy("A Thread cannot be its own ancestor.") }
                guard let node = byID[id] else { throw ThreadStoreError.invalidHierarchy("A parent Thread is missing: \(id)") }
                current = node.parentID
            }
            checked.formUnion(path)
        }
    }

    private func readSnapshot() throws -> [URL: Data] {
        let urls = try fileManager.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])
        var result: [URL: Data] = [:]
        for url in urls where url.pathExtension.lowercased() == "md" {
            let properties = try url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])
            guard properties.isRegularFile == true, properties.isSymbolicLink != true else {
                throw ThreadStoreError.invalidFile("\(url.lastPathComponent): Thread files must be regular files, not symbolic links.")
            }
            guard (properties.fileSize ?? 0) <= 5 * 1_024 * 1_024 else {
                throw ThreadStoreError.invalidFile("\(url.lastPathComponent): prototype Thread size limit is 5 MiB.")
            }
            result[url.standardizedFileURL] = try Data(contentsOf: url)
        }
        return result
    }

    private func currentData(at url: URL) throws -> Data? {
        guard fileManager.fileExists(atPath: url.path) else { return nil }
        let properties = try url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
        guard properties.isRegularFile == true, properties.isSymbolicLink != true else { throw ThreadStoreError.externalChange }
        return try Data(contentsOf: url)
    }

    private func write(_ data: Data?, to url: URL) throws {
        if let data { try data.write(to: url, options: .atomic) }
        else if fileManager.fileExists(atPath: url.path) { try fileManager.removeItem(at: url) }
    }

    private func apply(_ mutations: [Mutation]) throws {
        let transaction = directory.appendingPathComponent(Self.transactionPrefix + UUID().uuidString.lowercased(), isDirectory: true)
        let before = transaction.appendingPathComponent("before", isDirectory: true)
        let after = transaction.appendingPathComponent("after", isDirectory: true)
        var applied: [Mutation] = []
        do {
            try fileManager.createDirectory(at: before, withIntermediateDirectories: true)
            try fileManager.createDirectory(at: after, withIntermediateDirectories: true)
            for mutation in mutations {
                try mutation.before?.write(to: before.appendingPathComponent(mutation.url.lastPathComponent), options: .atomic)
                try mutation.after?.write(to: after.appendingPathComponent(mutation.url.lastPathComponent), options: .atomic)
            }
            let manifest: [[String: Any]] = mutations.map {
                ["filename": $0.url.lastPathComponent, "existed_before": $0.before != nil, "exists_after": $0.after != nil]
            }
            try JSONSerialization.data(withJSONObject: manifest, options: [.prettyPrinted, .sortedKeys])
                .write(to: transaction.appendingPathComponent("manifest.json"), options: .atomic)
            guard try readSnapshot() == snapshot else { throw ThreadStoreError.externalChange }
            for (index, mutation) in mutations.enumerated() {
                try writeFailureInjector?(index)
                guard try currentData(at: mutation.url) == mutation.before else { throw ThreadStoreError.externalChange }
                try write(mutation.after, to: mutation.url)
                applied.append(mutation)
            }
            // An unrelated new or edited file appearing during the batch also forces rollback.
            var expected = snapshot
            for mutation in mutations { expected[mutation.url] = mutation.after }
            guard try readSnapshot() == expected else { throw ThreadStoreError.externalChange }
            try fileManager.removeItem(at: transaction)
        } catch {
            let originalError = error
            do {
                for mutation in applied.reversed() {
                    // Never overwrite a new external edit while trying to roll back our own write.
                    guard try currentData(at: mutation.url) == mutation.after else { throw ThreadStoreError.externalChange }
                    try write(mutation.before, to: mutation.url)
                }
                if fileManager.fileExists(atPath: transaction.path) { try fileManager.removeItem(at: transaction) }
            } catch {
                isReadOnly = true
                throw ThreadStoreError.recoveryRequired(transaction.path)
            }
            throw originalError
        }
    }
}
