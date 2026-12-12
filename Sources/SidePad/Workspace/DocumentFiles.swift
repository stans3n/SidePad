import Foundation
import Darwin

enum NotebookID: Codable, Hashable, Identifiable {
    case day(PlanDay)
    case project(UUID)

    var id: String {
        switch self {
        case .day(let day): "day-" + day.id
        case .project(let id): "project-" + id.uuidString.lowercased()
        }
    }
}

enum StorageChoice: String, Codable, CaseIterable {
    case automatic = "Automatic"
    case local = "Local Only"
    case sync = "Notion Sync"
    case linked = "Linked Notion Page"
}

struct StorageRules: Codable, Equatable {
    var workspace = StorageChoice.local
    var days = StorageChoice.automatic
    var projects = StorageChoice.automatic
    var projectOverrides: [UUID: StorageChoice] = [:]

    func resolve(_ document: NotebookID, choice: StorageChoice) -> StorageChoice {
        let candidates: [StorageChoice]
        switch document {
        case .day: candidates = [choice, days, workspace]
        case .project(let id): candidates = [choice, projectOverrides[id] ?? .automatic, projects, workspace]
        }
        return candidates.first { $0 != .automatic } ?? .local
    }
}

/// Both the connection manifest and document must agree. A new connection,
/// default or recycled page ID never grants write access to old documents.
struct PageGrant: Codable, Equatable, Identifiable {
    var id = UUID()
    let document: NotebookID
    let page: UUID
    let mode: StorageChoice
    let connection: UUID
}

struct LibrarySettings: Codable, Equatable {
    var version = 1
    var rules = StorageRules()
    var bot: UUID?
    var keychainID: UUID?
    var grants: [PageGrant] = []
    var preferDesktop = true

    func validate() throws {
        guard version == 1, bot == nil || keychainID != nil, Set(grants.map(\.page)).count == grants.count,
              Set(grants.map(\.document)).count == grants.count,
              grants.allSatisfy({ $0.connection == bot && [.sync, .linked].contains($0.mode) })
        else { throw NotebookError.invalid }
    }
}

struct PageMirror: Codable, Equatable {
    let grant: PageGrant
    var base: String?
    var lastChecked: Date?
    var conflict: NotionDocumentPage?
    var pending = true
    var waitingForEditor: Bool?
    var sent: String?
    var attempts = 0
    var retryAt: Date?
    var issue: String?

    // Phase II persisted the English description directly. New offline
    // records keep a language-neutral identifier in the same optional field.
    static let offlineCode = "notion.offline"
    var isOffline: Bool { issue == Self.offlineCode || issue == "Offline. Changes remain on this Mac." }
    var issueMessage: String? { isOffline ? NotionDocumentError.offline.errorDescription : issue }
}

struct NotebookRecord: Codable, Equatable {
    var version = 1
    let id: NotebookID
    var body = ""
    var choice = StorageChoice.automatic
    var mirror: PageMirror?
    var modified: Date?

    /// A linked preview is a separate, read-only cache. The previous local
    /// body survives both linking and unlinking, even when the page is empty.
    var preview: String {
        if mirror?.grant.mode == .linked { return mirror?.base ?? "" }
        return body
    }

    func validate(for expected: NotebookID) throws {
        guard version == 1, id == expected, mirror.map({ $0.grant.document == id }) ?? true else {
            throw NotebookError.invalid
        }
    }
}

enum NotebookError: LocalizedError {
    case invalid, changed, denied, inUse, unsafe, storage, busy
    var errorDescription: String? {
        switch self {
        case .invalid: "This file is damaged or uses another version. The original file has been preserved."
        case .changed: "The file changed outside SidePad. Copy your draft before reopening. Sync is paused."
        case .denied: "Review this document’s storage and destination before connecting it."
        case .inUse: "This page is already connected to a different document. Choose a dedicated page."
        case .unsafe: "SidePad needs a private local folder. Check the folder and any symbolic links."
        case .storage: "Couldn’t save on this Mac. Keep SidePad open and check permissions and free space."
        case .busy: "Finish the current edit or wait for the active request to finish."
        }
    }
}

enum LocalPrivacy {
    static func appearsSynced(_ url: URL) -> Bool {
        let roots = ["cloudstorage", "mobile documents", "icloud drive", "dropbox", "google drive", "googledrive",
                     "onedrive", "icloud~com~apple~clouddocs", "box sync", "box drive"]
        let path = url.standardizedFileURL.resolvingSymlinksInPath()
        if (try? path.resourceValues(forKeys: [.isUbiquitousItemKey]))?.isUbiquitousItem == true { return true }
        return path.pathComponents.contains { part in
            let name = part.lowercased()
            return roots.contains { name == $0 || name.hasPrefix($0 + "-") || name.hasPrefix($0 + " ") }
        }
    }
}

/// One independent, atomic file per document. A directory lock serializes
/// compare-before-save across instances. Only typed IDs determine filenames.
struct DocumentFiles {
    let directory: URL
    var manifest: URL { directory.appendingPathComponent("settings.json") }
    func url(_ id: NotebookID) -> URL { directory.appendingPathComponent(id.id + ".json") }

    func read<T: Decodable>(_ type: T.Type, at url: URL) throws -> (T?, String?) {
        guard let data = try bytes(url) else { return (nil, nil) }
        guard let value = try? JSONDecoder().decode(type, from: data) else { throw NotebookError.invalid }
        return (value, MemoryRevision.hash(data))
    }

    func verify(_ url: URL, _ revision: String?) throws {
        guard try bytes(url).map(MemoryRevision.hash) == revision else { throw NotebookError.changed }
    }

    @discardableResult
    func write<T: Encodable>(_ item: T, to url: URL, expected: String?) throws -> String {
        guard !LocalPrivacy.appearsSynced(directory) else { throw NotebookError.unsafe }
        let data = try JSONEncoder().encode(item)
        guard data.count <= Self.limit else { throw NotebookError.storage }
        let fm = FileManager.default
        try fm.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let fd = open(directory.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard fd >= 0 else { throw NotebookError.unsafe }
        defer { close(fd) }
        guard flock(fd, LOCK_EX | LOCK_NB) == 0 else { throw NotebookError.busy }
        defer { flock(fd, LOCK_UN) }
        try verify(url, expected)
        try data.write(to: url, options: .atomic)
        try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
        return MemoryRevision.hash(data)
    }

    private static let limit = 32 * 1024 * 1024
    private func bytes(_ url: URL) throws -> Data? {
        guard url.deletingLastPathComponent().standardizedFileURL.path == directory.standardizedFileURL.path,
              directory.standardizedFileURL.path == directory.standardizedFileURL.resolvingSymlinksInPath().path
        else { throw NotebookError.unsafe }
        let fd = open(url.path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
        if fd < 0 && errno == ENOENT { return nil }
        guard fd >= 0 else { throw NotebookError.unsafe }
        let file = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        defer { try? file.close() }
        var info = stat()
        guard fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFREG,
              info.st_nlink == 1, info.st_size <= Self.limit else { throw NotebookError.unsafe }
        guard let data = try file.read(upToCount: Int(info.st_size) + 1), data.count == info.st_size else {
            throw NotebookError.invalid
        }
        return data
    }
}
