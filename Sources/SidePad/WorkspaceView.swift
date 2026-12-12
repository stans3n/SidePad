import AppKit
import SwiftUI
import UniformTypeIdentifiers
import WebKit

enum RailMetrics {
    static let iconSize: CGFloat = 20
    static let minimumHitSize = PadStyle.iconTarget
    static let itemHeight: CGFloat = 32
    static let visualHeight: CGFloat = 29
    static let itemSpacing: CGFloat = 2
    static let dividerPadding: CGFloat = 2
    static let verticalPadding: CGFloat = 7
    static let bottomActionPadding: CGFloat = 6
    static func requiredHeight(websiteCount: Int) -> CGFloat {
        let count = max(0, websiteCount)
        // Five fixed controls, two dividers, the bottom action and every website icon.
        return 2 * verticalPadding + bottomActionPadding + 6 * itemHeight
            + 2 * (1 + 2 * dividerPadding) + 9 * itemSpacing
            + CGFloat(count) * itemHeight + CGFloat(max(0, count - 1)) * itemSpacing
    }
    static func width(_ preference: RailWidthPreference) -> CGFloat {
        switch preference { case .minimal: minimumHitSize + 4; case .compact: 40; case .standard: 44 }
    }
    static func hit(_ preference: RailWidthPreference) -> CGFloat {
        preference == .minimal ? minimumHitSize : 38
    }
    static func visual(_ preference: RailWidthPreference) -> CGFloat {
        switch preference { case .minimal: 28; case .compact: 28; case .standard: 36 }
    }
}

private enum TaskLayout {
    static let rowSpacing: CGFloat = 2
    static let rowPadding: CGFloat = 3
    static let sectionSpacing: CGFloat = 8
    static let todayInset: CGFloat = 10
    static let tasksInset: CGFloat = 10
    static let checkboxSpacing: CGFloat = 4
    static let iconColumnWidth: CGFloat = 36
}

enum HeaderMetrics {
    static let regularHeight: CGFloat = 44
    static let todayHeight: CGFloat = 58
}

private struct RailChevron: Shape {
    let edge: DockEdge

    func path(in rect: CGRect) -> Path {
        let tailX = edge == .right ? rect.minX + rect.width * 0.25 : rect.maxX - rect.width * 0.25
        let tipX = edge == .right ? rect.maxX - rect.width * 0.25 : rect.minX + rect.width * 0.25
        var path = Path()
        path.move(to: CGPoint(x: tailX, y: rect.minY))
        path.addLine(to: CGPoint(x: tipX, y: rect.midY))
        path.addLine(to: CGPoint(x: tailX, y: rect.maxY))
        return path
    }
}

@MainActor
final class FaviconStore: ObservableObject {
    static let shared = FaviconStore()
    @Published private(set) var images: [String: NSImage] = [:]
    @Published private(set) var failed = Set<String>()
    private var attempted = Set<String>()

    private func cacheURL(for host: String) -> URL? {
        guard let root = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else { return nil }
        let safeHost = "favicon-" + host.lowercased().replacingOccurrences(of: ":", with: "_")
        return root.appendingPathComponent("SidePad/Favicons", isDirectory: true)
            .appendingPathComponent(safeHost, isDirectory: false)
    }

    func load(url: URL) {
        guard Bundle.main.object(forInfoDictionaryKey: "SidePadDemo") as? Bool != true,
              let host = url.host, attempted.insert(host).inserted else { return }
        let cached = cacheURL(for: host)
        if let cached, let data = try? Data(contentsOf: cached), let image = NSImage(data: data) {
            images[host] = image
        }
        Task {
            guard var components = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return }
            components.user = nil; components.password = nil
            components.path = ""; components.query = nil; components.fragment = nil
            guard let origin = components.url else { return }
            var candidates = [origin.appendingPathComponent("favicon.ico")]
            if let (html, response) = try? await URLSession.shared.data(for: URLRequest(url: origin, timeoutInterval: 8)),
               (response as? HTTPURLResponse)?.statusCode == 200,
               let source = String(data: html.prefix(512_000), encoding: .utf8) {
                candidates.insert(contentsOf: Self.iconURLs(in: source, base: response.url ?? origin), at: 0)
            }
            for candidate in candidates.prefix(8) {
                guard let (data, response) = try? await URLSession.shared.data(for: URLRequest(url: candidate, timeoutInterval: 8)),
                      (response as? HTTPURLResponse)?.statusCode == 200,
                      data.count < 1_000_000, let image = NSImage(data: data) else { continue }
                images[host] = image
                if let cached {
                    try? FileManager.default.createDirectory(at: cached.deletingLastPathComponent(),
                                                              withIntermediateDirectories: true)
                    try? data.write(to: cached, options: .atomic)
                }
                return
            }
            if images[host] == nil { failed.insert(host) }
        }
    }

    static func iconURLs(in html: String, base: URL) -> [URL] {
        guard let tags = try? NSRegularExpression(pattern: #"<link\b[^>]*>"#, options: .caseInsensitive),
              let attributes = try? NSRegularExpression(pattern: #"([\w-]+)\s*=\s*(["'])(.*?)\2"#,
                                                        options: .caseInsensitive) else { return [] }
        let source = html as NSString
        return tags.matches(in: html, range: NSRange(location: 0, length: source.length)).compactMap { match in
            let tag = source.substring(with: match.range)
            let nsTag = tag as NSString
            var values: [String: String] = [:]
            for attribute in attributes.matches(in: tag, range: NSRange(location: 0, length: nsTag.length)) {
                values[nsTag.substring(with: attribute.range(at: 1)).lowercased()] =
                    nsTag.substring(with: attribute.range(at: 3))
            }
            guard values["rel"]?.lowercased().contains("icon") == true,
                  let href = values["href"]?.replacingOccurrences(of: "&amp;", with: "&"),
                  let icon = URL(string: href, relativeTo: base)?.absoluteURL,
                  ["http", "https"].contains(icon.scheme?.lowercased() ?? "") else { return nil }
            return icon
        }
    }
}

struct FaviconView: View {
    let item: WebItem
    @ObservedObject private var favicons = FaviconStore.shared

    var body: some View {
        Group {
            if let host = item.url.host, let image = favicons.images[host] {
                Image(nsImage: image).resizable().interpolation(.high).scaledToFit()
            } else if let host = item.url.host, !favicons.failed.contains(host) {
                Image(systemName: "globe").font(.system(size: 15)).foregroundStyle(.secondary)
            } else {
                Text(String(item.name.prefix(1)).uppercased())
                    .font(.system(size: 15, weight: .semibold, design: .rounded))
                    .foregroundStyle(.primary)
            }
        }
        .frame(width: RailMetrics.iconSize, height: RailMetrics.iconSize)
        .task(id: item.url) { favicons.load(url: item.url) }
    }
}

struct WebContainer: NSViewRepresentable {
    let webView: WKWebView
    func makeNSView(context: Context) -> WKWebView { webView }
    func updateNSView(_ nsView: WKWebView, context: Context) {}
}

struct WebsiteIconTarget: NSViewRepresentable {
    let label: String
    let selected: Bool
    let tooltip: String
    let leftClick: () -> Void
    let rightClick: () -> Void
    func makeNSView(context: Context) -> WebsiteIconView {
        let view = WebsiteIconView()
        view.leftClick = leftClick
        view.rightClick = rightClick
        view.setAccessibilityLabel(label)
        view.setAccessibilitySelected(selected)
        view.toolTip = tooltip
        return view
    }
    func updateNSView(_ view: WebsiteIconView, context: Context) {
        view.leftClick = leftClick
        view.rightClick = rightClick
        view.setAccessibilityLabel(label)
        view.setAccessibilitySelected(selected)
        view.toolTip = tooltip
    }
}

final class WebsiteIconView: NSButton {
    var leftClick: (() -> Void)?
    var rightClick: (() -> Void)?
    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        isBordered = false
        title = ""
        target = self
        action = #selector(open)
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    @objc private func open() { leftClick?() }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func rightMouseDown(with event: NSEvent) { rightClick?() }
}

struct RailActionMenu: NSViewRepresentable {
    let width: CGFloat
    let interaction: (Bool) -> Void
    let addTask: () -> Void
    let addWebsite: () -> Void

    func makeNSView(context: Context) -> RailActionButton { RailActionButton() }
    func updateNSView(_ view: RailActionButton, context: Context) {
        view.interaction = interaction
        view.addTask = addTask
        view.addWebsite = addWebsite
        view.frame.size = NSSize(width: width, height: RailMetrics.itemHeight)
    }
}

final class RailActionButton: NSButton {
    var interaction: ((Bool) -> Void)?
    var addTask: (() -> Void)?
    var addWebsite: (() -> Void)?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        isBordered = false
        image = NSImage(systemSymbolName: "plus", accessibilityDescription: "Add Task or Website")?
            .withSymbolConfiguration(.init(pointSize: 16, weight: .medium))
        imagePosition = .imageOnly
        setAccessibilityLabel("Add Task or Website")
        toolTip = "Add Task or Website"
        target = self
        action = #selector(openMenu)
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    @objc private func openMenu() {
        let menu = NSMenu()
        let task = menu.addItem(withTitle: "Add Task…", action: #selector(selectTask), keyEquivalent: "")
        let website = menu.addItem(withTitle: "Add Website…", action: #selector(selectWebsite), keyEquivalent: "")
        task.target = self
        website.target = self
        interaction?(true)
        defer { interaction?(false) }
        menu.popUp(positioning: nil, at: NSPoint(x: bounds.midX, y: bounds.minY), in: self)
    }
    @objc private func selectTask() { addTask?() }
    @objc private func selectWebsite() { addWebsite?() }
}

enum WebsitePopoverLevel { case controls, settings }

enum WebsiteRailAction: Equatable {
    case controls, settings, switchAndWake
    static func resolve(current: Bool, active: Bool, rightClick: Bool) -> Self {
        if current && active { return .controls }
        return rightClick ? .settings : .switchAndWake
    }
}

struct WorkspaceView: View {
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @StateObject private var entries = TaskEntryDrafts()
    @ObservedObject var presentation: WindowPresentation
    @ObservedObject var store: WorkspaceStore
    @ObservedObject var webContent: WebContent
    let threads: ThreadStore
    let aiSettings: AISettingsStore
    let threadsCoordinator: ThreadsCoordinator
    let threadsViewState: ThreadsViewState
    let attachments: AttachmentStore
    let changeMode: () -> Void
    let hide: () -> Void
    let beginMove: (NSPoint) -> Void
    let move: (NSPoint) -> Void
    let endMove: (NSPoint) -> Void
    let beginResize: (NSPoint) -> Void
    let resize: (NSPoint) -> Void
    let endResize: (NSPoint) -> Void
    let preferredTodayHeight: (CGFloat) -> Void
    let actionMenuInteraction: (Bool) -> Void
    @State private var showTaskSheet = false
    @State private var showWebsiteSheet = false
    @State private var popoverWebID: UUID?
    @State private var popoverLevel: WebsitePopoverLevel = .controls
    @State private var popoverFromHeader = false
    @State private var progressTarget: ProgressMemoryTarget?
    private var isEdge: Bool { presentation.mode == .edge }
    private var leadingRail: Bool { !isEdge || store.side == .right }

    var body: some View {
        HStack(spacing: 0) {
            if leadingRail { rail }
            VStack(spacing: 0) {
                if store.selection != .threads { header }
                if let error = store.persistenceError ?? store.taskError {
                    ScrollView {
                        PadNotice(message: error, dismiss: store.persistenceError == nil ? { store.taskError = nil } : nil)
                            .padding(.horizontal, PadStyle.gutter).padding(.vertical, PadStyle.rowInset)
                    }
                    .frame(maxHeight: 80)
                }
                content
                    .disabled(store.isReadOnly)
                if isEdge && store.placement != .floating && store.selection.presentation != .today {
                    InteractionRegion(kind: .resize, began: beginResize, changed: resize, ended: endResize)
                        .frame(height: 8)
                        .help("Drag to resize the workspace")
                }
            }
            .overlay(alignment: .bottomTrailing) {
                if isEdge && store.placement == .floating { floatingResizeHandle }
            }
            .overlay(alignment: store.side == .right ? .bottomLeading : .bottomTrailing) {
                if isEdge && store.placement != .floating && store.selection.presentation == .today { todayWidthResizeHandle }
            }
            if !leadingRail { rail }
        }
        .background(PadStyle.surface.opacity(reduceTransparency || !isEdge ? 1 : 0.9))
        .overlay(alignment: .bottom) {
            if presentation.waitingForInput {
                Text("Finish composing text to switch modes.")
                    .font(PadStyle.secondary).padding(PadStyle.rowInset)
                    .background(.regularMaterial, in: PadStyle.shape)
                    .padding(PadStyle.rowInset).allowsHitTesting(false)
            }
        }
        .environment(\.workspaceMode, presentation.mode)
        .environmentObject(entries)
        .onChange(of: popoverWebID) { _, id in actionMenuInteraction(id != nil) }
        .sheet(isPresented: $showTaskSheet) { AddTaskView(store: store) }
        .sheet(isPresented: $showWebsiteSheet) { AddWebsiteView(store: store) }
        .sheet(item: $progressTarget) { target in
            ProgressMemorySheet(target: target, workspace: store, threads: threads,
                                coordinator: threadsCoordinator, viewState: threadsViewState)
        }
        .onChange(of: store.selection) { _, selection in
            if case let .web(id) = selection, id == popoverWebID { return }
            popoverWebID = nil
        }
    }

    private var moveRegion: InteractionRegion {
        InteractionRegion(kind: .move, began: beginMove, changed: move, ended: endMove)
    }

    private var header: some View {
        moveRegion
            .accessibilityLabel("Drag SidePad window")
            .overlay {
                HStack(spacing: PadStyle.rowInset) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(store.selection == .today ? "Today" : store.selection == .tasks ? "Tasks" : store.activeWebsiteTitle)
                            .font(PadStyle.title).lineLimit(1).truncationMode(.middle)
                            .accessibilityAddTraits(.isHeader)
                        if store.selection == .today {
                            Text(store.currentDay, format: .dateTime.weekday(.wide).month(.abbreviated).day())
                                .font(PadStyle.secondary).foregroundStyle(.secondary).lineLimit(1)
                        }
                    }.allowsHitTesting(false)
                    Spacer(minLength: 0)
                    if case let .web(id) = store.selection, let item = store.webItem(id: id) {
                        Button { showCurrentWebsiteControls(for: item, fromHeader: true) } label: {
                            Image(systemName: "ellipsis").padIcon("Website controls")
                        }
                        .buttonStyle(PadRowStyle())
                        .popover(isPresented: Binding(get: { popoverFromHeader && popoverWebID == id },
                                                      set: { if !$0 { popoverWebID = nil } }),
                                 arrowEdge: .top) { websitePopover(item) }
                    } else {
                        let count = store.selection == .today ? store.todayTasks.count : store.tasks.lazy.filter { !$0.isCompleted }.count
                        Text(count == 0 ? "All done" : "\(count) remaining")
                            .font(PadStyle.secondary).monospacedDigit().foregroundStyle(.secondary)
                            .lineLimit(1).fixedSize().allowsHitTesting(false)
                    }
                }
                .padding(.horizontal, PadStyle.gutter)
            }
            .frame(height: store.selection == .today ? HeaderMetrics.todayHeight : HeaderMetrics.regularHeight)
    }

    private var todayWidthResizeHandle: some View {
        InteractionRegion(kind: .resizeWidth, began: beginResize, changed: resize, ended: endResize)
            .frame(width: 9, height: 42)
            .padding(.bottom, 8)
            .help("Drag to resize Today width")
    }

    private var floatingResizeHandle: some View {
        InteractionRegion(kind: .resize, began: beginResize, changed: resize, ended: endResize)
        .frame(width: 20, height: 20)
        .padding(3)
    }

    private var content: some View {
        Group {
            switch store.selection {
            case .today:
                TodayView(store: store, preferredHeight: preferredTodayHeight,
                          openTaskHistory: { progressTarget = .task($0) })
            case .tasks:
                TasksView(store: store, openTaskHistory: { progressTarget = .task($0) })
            case .threads:
                ThreadsView(workspace: store, threads: threads, settings: aiSettings, attachments: attachments,
                            coordinator: threadsCoordinator, viewState: threadsViewState, moveRegion: moveRegion)
            case let .web(id):
                if let item = store.webItem(id: id) {
                    WebWorkspaceView(item: item, webContent: webContent)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var rail: some View {
        VStack(spacing: RailMetrics.itemSpacing) {
            if isEdge {
                Button(action: hide) {
                    RailChevron(edge: store.side)
                        .stroke(Color.primary, style: StrokeStyle(lineWidth: 1.8, lineCap: .round, lineJoin: .round))
                        .frame(width: 12, height: 12)
                        .frame(width: RailMetrics.visual(store.railWidthPreference), height: RailMetrics.visualHeight)
                        .frame(width: RailMetrics.hit(store.railWidthPreference), height: RailMetrics.itemHeight)
                }
                .buttonStyle(PadRowStyle()).help("Hide panel").accessibilityLabel("Hide panel")
                railButton("arrow.up.left.and.arrow.down.right", label: "Expand into Window", selected: false, action: changeMode)
            } else {
                railButton(store.side == .left ? "sidebar.left" : "sidebar.right",
                           label: store.side == .left ? "Attach to Left Edge" : "Attach to Right Edge",
                           selected: false, action: changeMode)
                railButton("gearshape", label: "Settings", selected: false) {
                    NSApp.sendAction(Selector(("showSettings")), to: NSApp.delegate, from: nil)
                }
            }
            Divider().opacity(0.55).padding(.vertical, RailMetrics.dividerPadding)
            railButton("checkmark.circle", label: "Today", selected: store.selection == .today) { select(.today) }
            railButton("list.bullet", label: "Tasks", selected: store.selection == .tasks) { select(.tasks) }
            railButton("point.3.connected.trianglepath.dotted", label: "Threads", selected: store.selection == .threads) { select(.threads) }
            Divider().opacity(0.55).padding(.vertical, RailMetrics.dividerPadding)
            ScrollView {
                VStack(spacing: RailMetrics.itemSpacing) {
                    if isEdge && store.placement != .floating {
                        railButton(store.autoHide ? "pin.slash" : "pin.fill",
                                   label: store.autoHide ? "Pin panel" : "Turn on Auto Hide",
                                   selected: false) { store.autoHide.toggle() }
                            .accessibilityValue(store.autoHide ? "Auto Hide" : "Pinned")
                    }
                    ForEach(store.webItems) { item in
                        ZStack {
                            Group {
                                // A local page can display the rail without contacting any website.
                                if webContent.activeID == item.id {
                                    FaviconView(item: item)
                                } else {
                                    Image(systemName: "globe").font(PadStyle.icon).foregroundStyle(.secondary)
                                }
                            }
                                .opacity(webContent.isActive(item.id) ? 1 : 0.44)
                                .frame(width: RailMetrics.visual(store.railWidthPreference), height: RailMetrics.visualHeight)
                                .background(store.selection == .web(item.id) ? PadStyle.selection : .clear, in: PadStyle.shape)
                                .overlay(alignment: .leading) { if store.selection == .web(item.id) { selectionMark } }
                                .accessibilityHidden(true)
                                .frame(width: RailMetrics.hit(store.railWidthPreference), height: RailMetrics.itemHeight)
                            WebsiteIconTarget(label: item.name, selected: store.selection == .web(item.id),
                                tooltip: item.name + (webContent.isActive(item.id) ? "" : " — Sleeping; click to wake"),
                                leftClick: { handleWebsiteRail(item, rightClick: false) },
                                rightClick: { handleWebsiteRail(item, rightClick: true) })
                                .frame(width: RailMetrics.hit(store.railWidthPreference), height: RailMetrics.itemHeight)
                        }
                        .frame(width: RailMetrics.hit(store.railWidthPreference), height: RailMetrics.itemHeight)
                        .accessibilityLabel(item.name)
                        .popover(isPresented: Binding(get: { !popoverFromHeader && popoverWebID == item.id },
                                                      set: { if !$0 { popoverWebID = nil } }),
                                 arrowEdge: leadingRail ? .trailing : .leading) {
                            websitePopover(item)
                        }
                    }
                }
            }
            Spacer(minLength: 0)
            RailActionMenu(width: RailMetrics.hit(store.railWidthPreference),
                interaction: actionMenuInteraction,
                addTask: { showTaskSheet = true }, addWebsite: { showWebsiteSheet = true })
                .frame(width: RailMetrics.hit(store.railWidthPreference), height: RailMetrics.itemHeight)
                .padding(.bottom, RailMetrics.bottomActionPadding)
                .disabled(store.isReadOnly)
        }
        .padding(.vertical, RailMetrics.verticalPadding)
        .frame(width: RailMetrics.width(store.railWidthPreference))
        .frame(maxHeight: .infinity)
        .background(Color.primary.opacity(0.035))
        .overlay(alignment: leadingRail ? .trailing : .leading) {
            Rectangle().fill(PadStyle.separator).frame(width: PadStyle.outline)
        }
    }

    private func select(_ selection: WorkspaceSelection) {
        guard selection != store.selection else { return }
        store.selection = selection
    }

    private var selectionMark: some View {
        Capsule().fill(Color.accentColor).frame(width: 3, height: 14)
    }

    private func railButton(_ symbol: String, label: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(PadStyle.icon)
                .foregroundStyle(selected ? Color.accentColor : Color.primary)
                .frame(width: RailMetrics.hit(store.railWidthPreference), height: RailMetrics.itemHeight)
                .overlay(alignment: .leading) { if selected { selectionMark } }
        }
        .buttonStyle(PadRowStyle(selected: selected))
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityRemoveTraits(selected ? [] : .isSelected)
        .help(label)
        .accessibilityLabel(label)
    }

    private func showCurrentWebsiteControls(for item: WebItem, fromHeader: Bool = false) {
        popoverLevel = .controls
        popoverFromHeader = fromHeader
        popoverWebID = item.id
    }

    private func handleWebsiteRail(_ item: WebItem, rightClick: Bool) {
        switch WebsiteRailAction.resolve(current: store.selection == .web(item.id),
                                         active: webContent.isActive(item.id), rightClick: rightClick) {
        case .controls: showCurrentWebsiteControls(for: item)
        case .settings:
            popoverLevel = .settings
            popoverFromHeader = false
            popoverWebID = item.id
        case .switchAndWake:
            popoverWebID = nil
            if store.selection == .web(item.id) {
                webContent.wake(item.id, url: webContent.lastURL(for: item))
            } else { select(.web(item.id)) }
        }
    }

    @ViewBuilder private func websitePopover(_ item: WebItem) -> some View {
        if popoverLevel == .controls {
            WebControlsView(item: item, webContent: webContent,
                            showSettings: { popoverLevel = .settings })
        } else {
            WebsiteSettingsView(item: item, store: store, webContent: webContent,
                showBack: store.selection == .web(item.id),
                onBack: { popoverLevel = .controls },
                onClose: { popoverWebID = nil },
                onDelete: {
                    webContent.sleep(item.id)
                    store.deleteWebsite(item.id)
                    popoverWebID = nil
                })
        }
    }
}

/// Session-only text belongs to the panel, independent of the current page.
@MainActor
final class TaskEntryDrafts: ObservableObject {
    @Published var today = ""
    @Published var inbox = ""

    func commit(toToday: Bool, in store: WorkspaceStore) {
        guard store.addTask(toToday ? today : inbox, toToday: toToday) else { return }
        if toToday { today = "" } else { inbox = "" }
    }
}

private struct TaskEntryView: View {
    let title: String
    let toToday: Bool
    @ObservedObject var store: WorkspaceStore
    @EnvironmentObject private var entries: TaskEntryDrafts
    @FocusState private var focused: Bool
    @State private var hovered = false

    var body: some View {
        HStack(spacing: TaskLayout.checkboxSpacing) {
            Image(systemName: "plus").foregroundStyle(focused ? Color.accentColor : Color.secondary)
                .frame(width: TaskLayout.iconColumnWidth, height: PadStyle.controlHeight)
                .accessibilityHidden(true)
            TextField(title, text: toToday ? $entries.today : $entries.inbox)
                .textFieldStyle(.plain).focused($focused)
                .onSubmit { entries.commit(toToday: toToday, in: store); focused = true }
                .onExitCommand { focused = false }
                .accessibilityLabel(title).help("Press Return to add a task")
                .padding(.trailing, PadStyle.rowInset)
        }
        .background(hovered ? PadStyle.hover : Color.clear, in: PadStyle.shape)
        .overlay {
            if focused { PadStyle.shape.strokeBorder(Color.accentColor, lineWidth: 1.5).allowsHitTesting(false) }
        }
        .contentShape(Rectangle()).onTapGesture { focused = true }.onHover { hovered = $0 }
        .padding(.vertical, TaskLayout.rowPadding)
    }
}

struct AddTaskView: View {
    @ObservedObject var store: WorkspaceStore
    @Environment(\.dismiss) private var dismiss
    @State private var title = ""
    @State private var toToday = true
    @FocusState private var titleFocused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Add Task").font(PadStyle.title)
            TextField("Task title", text: $title)
                .focused($titleFocused)
                .onSubmit(add)
            Picker("Place in", selection: $toToday) {
                Text("Today").tag(true)
                Text("Inbox").tag(false)
            }
            if let error = store.persistenceError { PadNotice(message: error) }
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Add", action: add)
                    .disabled(store.isReadOnly || title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padDialog()
        .onAppear { titleFocused = true }
    }

    private func add() {
        guard !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        if store.addTask(title, toToday: toToday) { dismiss() }
    }
}

struct TaskRow: View {
    let task: TaskItem
    @ObservedObject var store: WorkspaceStore
    var addSubtask: (() -> Void)? = nil
    var editDetails: (() -> Void)? = nil
    var openHistory: (() -> Void)? = nil
    @State private var editing = false
    @State private var title = ""
    @FocusState private var titleFocused: Bool

    var body: some View {
        HStack(spacing: TaskLayout.checkboxSpacing) {
            Button { store.toggleCompleted(task.id) } label: {
                Image(systemName: task.isCompleted ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 17))
                    .foregroundStyle(task.isCompleted ? Color.secondary : Color.accentColor)
                    .frame(width: TaskLayout.iconColumnWidth, height: 36)
                    .contentShape(Rectangle())
            }
            .buttonStyle(PadRowStyle())
            .accessibilityLabel(task.isCompleted ? "Reopen \(task.title)" : "Complete \(task.title)")
            .accessibilityValue(task.isCompleted ? "Completed" : "Open")
            if editing {
                TextField("Task title", text: $title)
                    .textFieldStyle(.plain)
                    .focused($titleFocused).padding(6).padField(focused: titleFocused)
                    .onSubmit { finishEditing() }
                    .onExitCommand { editing = false; titleFocused = false }
                    .onChange(of: titleFocused) { _, focused in if !focused { finishEditing() } }
                    .onAppear { titleFocused = true }
            } else {
                if task.isCompleted {
                    titleView
                } else {
                    titleView.overlay {
                        TaskDragSurface(id: task.id, title: task.title,
                            clicked: activateTitle,
                            dragBegan: { store.draggedTaskID = task.id },
                            dragEnded: {
                                store.draggedTaskID = nil
                                store.hoveredTaskID = nil
                                store.hoveredTaskSection = nil
                            })
                    }
                }
            }
            Menu {
                taskActions
            } label: {
                Image(systemName: "ellipsis")
                    .frame(width: PadStyle.iconTarget, height: PadStyle.iconTarget)
                    .contentShape(Rectangle())
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .help("Task actions")
            .accessibilityLabel("Actions for \(task.title)")
        }
        .padding(.vertical, TaskLayout.rowPadding)
        .contextMenu { taskActions }
    }

    @ViewBuilder private var taskActions: some View {
        Button("Edit Title") { beginEditing() }
        if let openHistory { Button("View Progress…", action: openHistory) }
        if let addSubtask { Button("Add Subtask…", action: addSubtask) }
        if let editDetails { Button("Task Details…", action: editDetails) }
        Divider()
        Button(task.isToday ? "Remove from Today" : "Move to Today") { store.setToday(task.id, !task.isToday) }
        Button("Move Up") { store.moveTask(task.id, by: -1) }
        Button("Move Down") { store.moveTask(task.id, by: 1) }
        Divider()
        Button("Delete Task", role: .destructive) { store.deleteTask(task.id) }
    }

    private func beginEditing() { title = task.title; editing = true }
    private func activateTitle() {
        if let openHistory { openHistory() }
        else { beginEditing() }
    }
    private var titleView: some View {
        Button(action: activateTitle) {
            Text(task.title)
                .strikethrough(task.isCompleted)
                .foregroundStyle(task.isCompleted ? .secondary : .primary)
                .lineLimit(2)
                .frame(maxWidth: .infinity, alignment: .leading)
                .frame(minHeight: 36)
                .contentShape(Rectangle())
        }
        .buttonStyle(PadRowStyle())
        .accessibilityLabel(openHistory == nil ? "Edit \(task.title)" : "Progress for \(task.title)")
        .help(openHistory == nil ? "Edit task" : "View progress history; use Edit in the task menu to rename")
    }
    private func finishEditing() {
        guard editing else { return }
        if title != task.title { store.updateTask(task.id, title: title) }
        editing = false
    }
}

private struct TaskDropTarget: ViewModifier {
    @ObservedObject var store: WorkspaceStore
    let toToday: Bool
    let targetID: UUID?
    @State private var targeted = false

    func body(content: Content) -> some View {
        content
            .background(targeted && store.draggedTaskID != nil ? Color.accentColor.opacity(0.09) : Color.clear,
                        in: RoundedRectangle(cornerRadius: 8))
            .overlay(alignment: insertionAfterTarget ? .bottom : .top) {
                if targeted, store.draggedTaskID != nil, store.draggedTaskID != targetID {
                    RoundedRectangle(cornerRadius: 2).fill(Color.accentColor)
                        .frame(height: 3).padding(.horizontal, 8)
                }
            }
            .onDrop(of: [UTType.plainText], isTargeted: $targeted) { providers in
                guard let provider = providers.first else { return false }
                _ = provider.loadObject(ofClass: NSString.self) { value, _ in
                    guard let text = value as? String, let id = UUID(uuidString: text) else { return }
                    DispatchQueue.main.async {
                        withAnimation(PadMotion.selection.animation(reduced: NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)) {
                            store.placeTask(id, inToday: toToday, relativeTo: targetID)
                            store.draggedTaskID = nil
                            store.hoveredTaskSection = nil
                            store.hoveredTaskID = nil
                        }
                    }
                }
                return true
            }
            .onChange(of: targeted) { _, active in
                if active {
                    store.hoveredTaskSection = toToday
                    store.hoveredTaskID = targetID
                } else if store.hoveredTaskID == targetID {
                    store.hoveredTaskID = nil
                }
            }
    }

    private var insertionAfterTarget: Bool {
        guard targeted, let dragged = store.draggedTaskID, dragged != targetID else { return false }
        let section = toToday ? store.todayTasks : store.inboxTasks
        guard let from = section.firstIndex(where: { $0.id == dragged }),
              let to = section.firstIndex(where: { $0.id == targetID }) else { return false }
        return from < to
    }
}

private struct TaskSection: View {
    let title: String
    let tasks: [TaskItem]
    @ObservedObject var store: WorkspaceStore
    var showHeader = true
    var dropToToday: Bool? = nil
    var openTaskHistory: ((UUID) -> Void)? = nil
    @State private var targeted = false
    @State private var confirmingClear = false
    private var highlighted: Bool {
        store.draggedTaskID != nil && (targeted || (dropToToday != nil && store.hoveredTaskSection == dropToToday))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: TaskLayout.rowSpacing) {
            if showHeader {
                HStack {
                    Text(title).font(PadStyle.heading).accessibilityAddTraits(.isHeader)
                    Text("\(tasks.count)").font(PadStyle.secondary).monospacedDigit().foregroundStyle(.secondary)
                    Spacer()
                    if dropToToday == nil, !tasks.isEmpty {
                        Button("Clear…") { confirmingClear = true }
                            .controlSize(.small).buttonStyle(.borderless)
                            .confirmationDialog("Clear \(tasks.count) completed tasks?", isPresented: $confirmingClear,
                                                titleVisibility: .visible) {
                                Button("Clear Completed Tasks", role: .destructive) { store.clearCompleted() }
                                Button("Cancel", role: .cancel) {}
                            } message: {
                                Text("This removes completed tasks and their local task history across all projects. Saved project checkpoints remain. This cannot be undone.")
                            }
                    }
                }
                .frame(minHeight: 24)
                .padding(.bottom, 3)
            }
            ForEach(tasks) { task in
                TaskRow(task: task, store: store,
                        openHistory: openTaskHistory.map { action in { action(task.id) } })
                    .modifier(TaskDragAndDrop(store: store, task: task, toToday: dropToToday))
            }
            if tasks.isEmpty && !showHeader && dropToToday == true {
                Text("No tasks for today")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .padding(.vertical, 4)
            }
            if let dropToToday {
                TaskEntryView(title: dropToToday ? "Add to Today" : "Add to Inbox",
                              toToday: dropToToday, store: store)
                    .overlay(alignment: .top) {
                        if highlighted, !tasks.isEmpty, store.hoveredTaskID == nil {
                            RoundedRectangle(cornerRadius: 2).fill(Color.accentColor)
                                .frame(height: 3).padding(.horizontal, 8)
                                .allowsHitTesting(false)
                        }
                    }
            }
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .padding(.horizontal, showHeader ? 6 : 0)
        .padding(.vertical, showHeader ? 8 : 3)
        .background(highlighted ? PadStyle.selection : Color.clear, in: PadStyle.shape)
        .contentShape(Rectangle())
        .onDrop(of: [UTType.plainText], isTargeted: $targeted) { providers in
            guard let dropToToday, let provider = providers.first else { return false }
            _ = provider.loadObject(ofClass: NSString.self) { value, _ in
                guard let text = value as? String, let id = UUID(uuidString: text) else { return }
                DispatchQueue.main.async {
                    withAnimation(PadMotion.selection.animation(reduced: NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)) {
                        store.placeTask(id, inToday: dropToToday)
                        store.draggedTaskID = nil
                        store.hoveredTaskSection = nil
                        store.hoveredTaskID = nil
                    }
                }
            }
            return true
        }
        .onChange(of: targeted) { _, active in
            if active { store.hoveredTaskSection = dropToToday }
            else if store.hoveredTaskSection == dropToToday { store.hoveredTaskSection = nil }
        }
    }
}

private struct TaskDragAndDrop: ViewModifier {
    @ObservedObject var store: WorkspaceStore
    let task: TaskItem
    let toToday: Bool?

    @ViewBuilder func body(content: Content) -> some View {
        if let toToday, !task.isCompleted {
            content
                .modifier(TaskDropTarget(store: store, toToday: toToday, targetID: task.id))
        } else { content }
    }
}

private struct NativePage<Content: View>: View {
    var horizontalInset: CGFloat = 26
    var verticalInset: CGFloat = 27
    @ViewBuilder let content: Content
    var body: some View {
        ScrollView {
            content
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, horizontalInset)
                .padding(.vertical, verticalInset)
        }
    }
}

struct TodayView: View {
    @ObservedObject var store: WorkspaceStore
    let preferredHeight: (CGFloat) -> Void
    var openTaskHistory: ((UUID) -> Void)? = nil
    @State private var taskHeight: CGFloat = 0
    @State private var navigationHeight: CGFloat = 0

    var body: some View {
        GeometryReader { viewport in
            ScrollView {
                VStack(alignment: .leading, spacing: TaskLayout.sectionSpacing) {
                    TaskSection(title: "Today", tasks: store.todayPageTasks, store: store,
                                showHeader: false, dropToToday: true, openTaskHistory: openTaskHistory)
                        .background {
                            GeometryReader { proxy in
                                Color.clear
                                    .onAppear { taskHeight = proxy.size.height }
                                    .onChange(of: proxy.size.height) { _, height in taskHeight = height }
                            }
                        }
                    Spacer(minLength: 0)
                    VStack(alignment: .leading, spacing: TaskLayout.sectionSpacing) {
                        Divider()
                        Button { store.selection = .tasks } label: {
                            HStack {
                                Text("All Tasks")
                                Spacer()
                                Image(systemName: "chevron.right").foregroundStyle(.secondary)
                            }
                            .padding(.vertical, 4)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(PadRowStyle())
                        .foregroundStyle(.primary)
                    }
                    .background {
                        GeometryReader { proxy in
                            Color.clear
                                .onAppear { navigationHeight = proxy.size.height }
                                .onChange(of: proxy.size.height) { _, height in navigationHeight = height }
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .frame(minHeight: max(0, viewport.size.height - 18), alignment: .topLeading)
                .padding(.horizontal, TaskLayout.todayInset)
                .padding(.vertical, 9)
            }
        }
        .onChange(of: taskHeight) { _, _ in reportPreferredHeight() }
        .onChange(of: navigationHeight) { _, _ in reportPreferredHeight() }
    }

    private func reportPreferredHeight() {
        guard taskHeight > 0, navigationHeight > 0 else { return }
        preferredHeight(taskHeight + navigationHeight + 2 * TaskLayout.sectionSpacing + 18)
    }
}

struct TasksView: View {
    @ObservedObject var store: WorkspaceStore
    var openTaskHistory: ((UUID) -> Void)? = nil
    var body: some View {
        NativePage(horizontalInset: TaskLayout.tasksInset, verticalInset: 13) {
            VStack(alignment: .leading, spacing: TaskLayout.sectionSpacing) {
                TaskSection(title: "Today", tasks: store.todayTasks, store: store, dropToToday: true,
                            openTaskHistory: openTaskHistory)
                Divider()
                TaskSection(title: "Inbox", tasks: store.inboxTasks, store: store, dropToToday: false,
                            openTaskHistory: openTaskHistory)
                Divider()
                TaskSection(title: "Completed", tasks: store.completedTasks, store: store,
                            openTaskHistory: openTaskHistory)
            }
        }
    }
}

struct WebWorkspaceView: View {
    let item: WebItem
    @ObservedObject var webContent: WebContent

    var body: some View {
        VStack(spacing: 0) {
            if let webView = webContent.webView, webContent.activeID == item.id {
                WebContainer(webView: webView)
                    .id(ObjectIdentifier(webView))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .overlay(alignment: .top) {
                        if webContent.isLoading {
                            ProgressView().controlSize(.small).padding(8).background(PadStyle.surface, in: Capsule())
                                .accessibilityLabel("Loading website")
                        }
                    }
                    .overlay {
                        if let message = webContent.loadError {
                            VStack(spacing: 12) {
                                Image(systemName: "network.slash").font(.title2).foregroundStyle(.secondary)
                                Text("Couldn’t load \(item.name)").font(PadStyle.heading).lineLimit(2)
                                Text(message).font(PadStyle.secondary).foregroundStyle(.secondary).lineLimit(4).help(message)
                                Button("Try Again") { webContent.retry(item) }
                            }.multilineTextAlignment(.center).padding(PadStyle.gutter)
                                .frame(maxWidth: .infinity, maxHeight: .infinity).background(PadStyle.surface)
                        }
                    }
            } else {
                VStack(spacing: 10) {
                    Image(systemName: "moon.zzz").font(.system(size: 24)).foregroundStyle(.secondary)
                    Text("Website sleeping").font(PadStyle.heading)
                    Button("Wake Website") { webContent.wake(item.id, url: webContent.lastURL(for: item)) }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }
}

struct WebControlsView: View {
    let item: WebItem
    @ObservedObject var webContent: WebContent
    let showSettings: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                FaviconView(item: item)
                VStack(alignment: .leading, spacing: 2) {
                    Text(item.name).font(.headline)
                    Text(item.url.host ?? item.url.absoluteString).font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
            }
            HStack(spacing: 10) {
                control("chevron.left", "Back", enabled: webContent.canGoBack) { webContent.goBack() }
                control("chevron.right", "Forward", enabled: webContent.canGoForward) { webContent.goForward() }
                control("house", "Home", enabled: webContent.webView != nil) { webContent.load(item.url) }
                control("arrow.clockwise", "Reload", enabled: webContent.webView != nil) { webContent.reload() }
                control("arrow.up.right", "Open in Default Browser") {
                    NSWorkspace.shared.open(webContent.lastURL(for: item))
                }
            }
            Toggle("Active", isOn: Binding(get: { webContent.isActive(item.id) }, set: { active in
                if active { webContent.wake(item.id, url: webContent.lastURL(for: item)) }
                else { webContent.sleep(item.id) }
            }))
            .toggleStyle(.switch)
            .controlSize(.small)
            Divider()
            Button(action: showSettings) {
                HStack { Text("Website Settings"); Spacer(); Image(systemName: "chevron.right") }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 4)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .padding(16)
        .frame(width: 290, alignment: .leading)
    }

    private func control(_ symbol: String, _ label: String, enabled: Bool = true, action: @escaping () -> Void) -> some View {
        Button(action: action) { Image(systemName: symbol).padIcon(label) }
            .buttonStyle(PadRowStyle()).disabled(!enabled).help(label).accessibilityLabel(label)
    }
}

struct WebsiteSettingsView: View {
    let item: WebItem
    @ObservedObject var store: WorkspaceStore
    @ObservedObject var webContent: WebContent
    let showBack: Bool
    let onBack: () -> Void
    let onClose: () -> Void
    let onDelete: () -> Void
    @State private var name = ""
    @State private var url = ""
    @State private var error: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if showBack {
                Button(action: onBack) { Label("Website Settings", systemImage: "chevron.left") }
                    .buttonStyle(.plain).font(.headline)
            } else { Text("Website Settings").font(.headline) }
            Text("Name").font(.caption).foregroundStyle(.secondary)
            TextField("Name", text: $name).disabled(item.id == WebItem.chatGPTID)
            Text("URL").font(.caption).foregroundStyle(.secondary)
            TextField("URL", text: $url)
                .textContentType(.URL)
                .disabled(item.id == WebItem.chatGPTID)
            Toggle("Auto Sleep When Inactive", isOn: Binding(
                get: { store.webItem(id: item.id)?.autoSleepWhenInactive ?? false },
                set: { store.setAutoSleep(item.id, enabled: $0) }))
            .toggleStyle(.switch)
            .controlSize(.small)
            if let error { Text(error).font(.caption).foregroundStyle(PadStyle.error) }
            if item.id != WebItem.chatGPTID {
                HStack {
                    Button("Remove Website", role: .destructive, action: onDelete)
                    Spacer()
                    Button("Save") {
                        if let message = store.updateWebsite(item.id, name: name, urlText: url) { error = message }
                        else {
                            if let updated = store.webItem(id: item.id) {
                                webContent.rememberURL(updated.url, for: item.id)
                                if store.selection == .web(item.id) { webContent.load(updated.url) }
                            }
                            onClose()
                        }
                    }
                    .keyboardShortcut(.defaultAction)
                }
            }
        }
        .padding(PadStyle.gutter)
        .frame(width: 290)
        .onAppear { name = item.name; url = item.url.absoluteString }
    }
}

struct AddWebsiteView: View {
    @ObservedObject var store: WorkspaceStore
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var url = ""
    @State private var error: String?

    private var preview: WebItem? {
        let candidate = url.contains("://") ? url : "https://\(url)"
        guard let value = URL(string: candidate), value.host != nil else { return nil }
        return WebItem(name: name.isEmpty ? (value.host ?? "Website") : name, url: value)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Add Website").font(PadStyle.title)
            TextField("Name", text: $name)
            TextField("URL", text: $url)
                .textContentType(.URL)
            HStack(spacing: 10) {
                if let preview { FaviconView(item: preview) }
                Text(preview?.url.host ?? "Icon preview")
                    .foregroundStyle(.secondary)
            }
            if let error { Text(error).font(.caption).foregroundStyle(PadStyle.error) }
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Add") {
                    if let message = store.addWebsite(name: name, urlText: url) { error = message }
                    else { dismiss() }
                }
                .keyboardShortcut(.defaultAction)
            }
        }
        .padDialog()
    }
}
