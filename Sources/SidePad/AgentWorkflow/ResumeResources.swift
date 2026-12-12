import Foundation

/// A user-entered mapping. There is intentionally no initializer from Markdown,
/// tasks, attachments or Notion content. Stored values must pass policy again at use.
struct ResumeResource: Codable, Identifiable, Equatable {
    enum Kind: String, Codable, CaseIterable {
        case folder = "Folder"
        case repository = "Repository"
        case document = "Document"
        case application = "Application"
        case terminal = "Terminal folder"
        case notion = "Notion page"
        case web = "Web link"
        case ssh = "SSH reference"

        var local: Bool { ![.web, .notion, .ssh].contains(self) }
        var directory: Bool { [.folder, .repository, .terminal].contains(self) }
    }

    enum Action: Equatable {
        case web(URL), finder(URL), reader(URL, app: URL), launch(URL), reference

        var title: String {
            switch self {
            case .web: "Open link"
            case .finder: "Show in Finder"
            case .reader(_, let app): "Open in " + app.deletingPathExtension().lastPathComponent
            case .launch: "Launch app"
            case .reference: "Reference only"
            }
        }
    }

    var id = UUID()
    let kind: Kind
    let value: String

    func validate() throws {
        guard !value.isEmpty, value.utf8.count <= 4096,
              value.rangeOfCharacter(from: .controlCharacters.union(.newlines)) == nil else {
            throw TaskLinkError.invalid("Enter a location without control characters.")
        }
        switch kind {
        case .ssh:
            guard value.wholeMatch(of: #/(?:[a-zA-Z0-9_][a-zA-Z0-9_.-]*@)?[a-zA-Z0-9][a-zA-Z0-9_.-]*/#) != nil else {
                throw TaskLinkError.invalid("Use a host alias or user@host. Omit commands, ports and passwords.")
            }
        case .web, .notion:
            _ = try webURL()
        default:
            guard value.hasPrefix("/"), !value.hasPrefix("//"),
                  !value.split(separator: "/").contains(where: { $0 == "." || $0 == ".." }) else {
                throw TaskLinkError.invalid("Choose an absolute path on this Mac.")
            }
        }
    }

    private func webURL() throws -> URL {
        guard !value.contains("\\"), NotionMarkdownPolicy.safeLink(value),
              let url = URL(string: value, encodingInvalidCharacters: false),
              url.scheme?.lowercased() == "https", url.user == nil, url.password == nil,
              let host = url.host(percentEncoded: true)?.lowercased(),
              host.wholeMatch(of: #/[a-z0-9][a-z0-9.-]*/#) != nil else {
            throw TaskLinkError.invalid("Use a public HTTPS address without login details.")
        }
        if kind == .notion {
            guard host == "app.notion.com" || ["notion.so", "notion.site"].contains(where: { host == $0 || host.hasSuffix("." + $0) }),
                  url.port == nil, url.path.count > 1 else {
                throw TaskLinkError.invalid("Use an app.notion.com, notion.so or notion.site page link.")
            }
        }
        return url
    }

    /// Inspect only the selected target, never its contents or a repository's config.
    /// Unsafe document handlers (scripts, custom URL files, disk images) are avoided
    /// by dispatching a small extension set to fixed readers and revealing the rest.
    func action() throws -> Action {
        try validate()
        if kind == .ssh { return .reference }
        if !kind.local { return .web(try webURL()) }
        let url = URL(fileURLWithPath: value, isDirectory: kind.directory || kind == .application)
        let missing = TaskLinkError.invalid("Moved, unavailable or unsafe location. Choose Edit to locate it again.")
        guard url.resolvingSymlinksInPath().path == value,
              let info = try? url.resourceValues(forKeys: [.isDirectoryKey, .isRegularFileKey, .isAliasFileKey,
                                                           .isPackageKey, .isApplicationKey, .isReadableKey]),
              info.isAliasFile != true, info.isReadable == true else { throw missing }
        if kind == .application {
            guard value.hasPrefix("/Applications/") || value.hasPrefix("/System/Applications/"),
                  url.pathExtension.lowercased() == "app", info.isApplication == true else {
                throw TaskLinkError.invalid("Choose an installed .app in Applications or System Applications.")
            }
            return .launch(url)
        }
        if kind.directory {
            guard info.isDirectory == true, info.isPackage != true else { throw missing }
            return .finder(url)
        }
        guard info.isRegularFile == true else { throw missing }
        switch url.pathExtension.lowercased() {
        case "md", "txt":
            return .reader(url, app: URL(fileURLWithPath: "/System/Applications/TextEdit.app"))
        case "pdf", "png", "jpg", "jpeg":
            return .reader(url, app: URL(fileURLWithPath: "/System/Applications/Preview.app"))
        default: return .finder(url)
        }
    }
}

/// Persist independently of Thread Markdown and the document sync manifest.
/// Refuse to clobber corrupt, newer or concurrently edited mappings.
struct ResumeResources {
    private struct Mapping: Codable {
        var version = 1
        let project: UUID
        var items: [ResumeResource] = []

        func validate(for id: UUID) throws {
            guard version == 1, project == id, Set(items.map(\.id)).count == items.count else {
                throw NotebookError.invalid
            }
            for item in items { try item.validate() }
        }
    }

    private let files: DocumentFiles
    private let url: URL
    private var revision: String?
    private var mapping: Mapping
    var items: [ResumeResource] { mapping.items }

    init(directory: URL, project: UUID) throws {
        files = DocumentFiles(directory: directory.appendingPathComponent("DeviceResources"))
        url = files.directory.appendingPathComponent(project.uuidString.lowercased() + ".json")
        let (saved, hash) = try files.read(Mapping.self, at: url)
        try saved?.validate(for: project)
        mapping = saved ?? Mapping(project: project)
        revision = hash
    }

    mutating func save(_ item: ResumeResource) throws {
        _ = try item.action()
        var next = mapping
        if let index = next.items.firstIndex(where: { $0.id == item.id }) {
            next.items[index] = item
        } else { next.items.append(item) }
        try commit(next)
    }

    mutating func remove(_ id: UUID) throws {
        var next = mapping
        next.items.removeAll { $0.id == id }
        try commit(next)
    }

    private mutating func commit(_ next: Mapping) throws {
        try next.validate(for: mapping.project)
        revision = try files.write(next, to: url, expected: revision)
        mapping = next
    }
}
