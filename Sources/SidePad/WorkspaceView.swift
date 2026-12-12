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
    static let gripHeight: CGFloat = 16
    static func requiredHeight(websiteCount: Int) -> CGFloat {
        // Two top actions, three pages, a drag grip, divider and three bottom actions.
        let count = CGFloat(8 + max(0, websiteCount))
        return 2 * verticalPadding + count * itemHeight + gripHeight + 1 + 2 * dividerPadding
            + (count + 1) * itemSpacing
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

enum TaskLayout {
    static let rowSpacing: CGFloat = 2
    static let rowPadding: CGFloat = 4
    static let sectionSpacing: CGFloat = 8
    static let readable: CGFloat = 700
    static func inset(_ width: CGFloat) -> CGFloat { width < 380 ? 10 : 22 }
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

struct WebContainer: NSViewRepresentable {
    let webView: WKWebView
    func makeNSView(context: Context) -> WKWebView { webView }
    func updateNSView(_ nsView: WKWebView, context: Context) {
        nsView.isHidden = context.environment.workspaceCovered
    }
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

enum AddMenuPlacement {
    /// Screen coordinates, including displays with negative origins.
    static func frame(button: NSRect, menu: NSSize, screen: NSRect, leadingRail: Bool) -> NSRect {
        let gap: CGFloat = 6
        let right = button.maxX + gap
        let left = button.minX - gap - menu.width
        let fitsRight = right + menu.width <= screen.maxX
        let fitsLeft = left >= screen.minX
        let x = (leadingRail && fitsRight) || !fitsLeft ? right : left
        var top = button.midY + menu.height / 2
        if !fitsLeft && !fitsRight {
            // A menu wider than either side must also clear the adjacent actions.
            top = button.maxY + button.height + 2 * gap + menu.height
            if top > screen.maxY { top = button.minY - button.height - 2 * gap }
        }
        return NSRect(x: max(screen.minX, min(x, screen.maxX - menu.width)),
                      y: max(screen.minY, min(top, screen.maxY) - menu.height),
                      width: menu.width, height: menu.height)
    }
}

struct RailActionMenu: NSViewRepresentable {
    let leadingRail: Bool
    let interaction: (Bool) -> Void
    let addTask: () -> Void
    let addWebsite: () -> Void

    func makeNSView(context: Context) -> RailActionButton { RailActionButton() }
    func updateNSView(_ view: RailActionButton, context: Context) {
        view.toolTip = tr("Add Task or Website")
        view.setAccessibilityLabel(tr("Add Task or Website"))
        view.isEnabled = context.environment.isEnabled
        view.leadingRail = leadingRail
        view.interaction = interaction
        view.addTask = addTask
        view.addWebsite = addWebsite
    }
}

final class RailActionButton: NSButton {
    var leadingRail = true
    var interaction: ((Bool) -> Void)?
    var addTask: (() -> Void)?
    var addWebsite: (() -> Void)?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        isBordered = false
        title = ""
        target = self
        action = #selector(openMenu)
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    @objc private func openMenu() {
        guard isEnabled, let window, !window.hasMarkedInput else { return }
        let rect = window.convertToScreen(convert(bounds, to: nil))
        let center = NSPoint(x: rect.midX, y: rect.midY)
        guard let screen = WindowGeometry.screen(containing: center) ?? window.screen else { return }
        let menu = NSMenu()
        menu.addItem(withTitle: tr("Add Task…"), action: #selector(selectTask), keyEquivalent: "").target = self
        menu.addItem(withTitle: tr("Add Website…"), action: #selector(selectWebsite), keyEquivalent: "").target = self
        menu.update()
        let frame = AddMenuPlacement.frame(button: rect, menu: menu.size,
            screen: screen.visibleFrame, leadingRail: leadingRail)
        let focus = WorkspaceFocus(window)
        interaction?(true)
        defer { interaction?(false) }
        let chosen = menu.popUp(positioning: nil, at: NSPoint(x: frame.minX, y: frame.maxY), in: nil)
        if !chosen && window.isKeyWindow && !window.hasMarkedInput { focus.restore(in: window) }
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
    @ObservedObject var settingsPresenter: SettingsPresenter
    private var covered: Bool { !isEdge && settingsPresenter.isOpen }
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
    let dismissSidebar: () -> Void
    @State private var addHovered = false
    @State private var showTaskSheet = false
    @State private var showWebsiteSheet = false
    @State private var popoverWebID: UUID?
    @State private var popoverLevel: WebsitePopoverLevel = .controls
    @State private var popoverFromMenu = false
    @State private var progressTarget: ProgressMemoryTarget?
    private var isEdge: Bool { presentation.mode == .edge }
    private var leadingRail: Bool { !isEdge || store.side == .right }

    var body: some View {
        HStack(spacing: 0) {
            if presentation.sidebarWidth > 0 { sidebar.frame(width: presentation.sidebarWidth) }
            if isEdge && leadingRail { rail }
            page
                .environment(\.workspaceCovered, covered)
                .disabled(covered)
                .accessibilityHidden(covered)
                .allowsHitTesting(!covered)
                .opacity(covered ? 0 : 1)
                .overlay {
                    if covered, let host = settingsPresenter.host { SettingsSlot(host: host) }
                }
                .padding(.top, titleInset)
                .background(alignment: .top) {
                    if titleInset > 0 { moveRegion.frame(height: titleInset) }
                }
                .popover(isPresented: Binding(get: { popoverFromMenu && popoverWebID != nil },
                    set: { if !$0 { popoverWebID = nil } }), arrowEdge: .top) {
                    if let id = popoverWebID, let item = store.webItem(id: id) { websitePopover(item) }
                }
            if !leadingRail { rail }
        }
        .overlay(alignment: .leading) {
            if !isEdge && !presentation.sidebarExpanded && presentation.sidebarPeeking {
                sidebar.background(PadStyle.surface.shadow(color: .black.opacity(0.20), radius: 12, x: 3))
            }
        }
        .onReceive(presentation.websiteControls) {
            guard !covered, case let .web(id) = store.selection, let item = store.webItem(id: id) else { return }
            showCurrentWebsiteControls(for: item, fromMenu: true)
        }
        .background(isEdge ? PadStyle.surface.opacity(reduceTransparency ? 1 : 0.90) : PadStyle.document)
        .ignoresSafeArea(.container, edges: .top)
        .overlay(alignment: .bottom) {
            if presentation.waitingForInput {
                Text(tr("Finish composing text to switch modes."))
                    .font(PadStyle.secondary).padding(PadStyle.rowInset)
                    .background(PadStyle.field, in: PadStyle.shape)
                    .padding(PadStyle.rowInset).allowsHitTesting(false)
            }
        }
        .environment(\.workspaceMode, presentation.mode)
        .environmentObject(entries)
        .environmentObject(threadsCoordinator)
        .onChange(of: popoverWebID) { _, id in actionMenuInteraction(id != nil) }
        .sheet(isPresented: $showTaskSheet) { AddTaskView(store: store) }
        .sheet(isPresented: $showWebsiteSheet) { AddWebsiteView(store: store) }
        .environmentObject(webContent.icons)
        .sheet(item: $progressTarget) { target in
            ProgressMemorySheet(target: target, workspace: store, threads: threads,
                                coordinator: threadsCoordinator, viewState: threadsViewState)
        }
        .environment(\.locale, Localization.shared.locale)
        .onChange(of: store.selection) { _, selection in
            if case let .web(id) = selection, id == popoverWebID { return }
            popoverWebID = nil
        }
    }

    private var titleInset: CGFloat {
        !isEdge && !presentation.sidebarExpanded ? presentation.titleInset : 0
    }

    private var page: some View {
        VStack(spacing: 0) {
            if store.selection == .today || store.selection == .tasks { header }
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
                    .help(tr("Drag to resize the workspace"))
            }
        }
        .overlay(alignment: .bottomTrailing) {
            if isEdge && store.placement == .floating { floatingResizeHandle }
        }
        .overlay(alignment: store.side == .right ? .bottomLeading : .bottomTrailing) {
            if isEdge && store.placement != .floating && store.selection.presentation == .today { todayWidthResizeHandle }
        }
    }

    private var moveRegion: InteractionRegion {
        InteractionRegion(kind: .move, began: beginMove, changed: move, ended: endMove)
    }

    private var header: some View {
        moveRegion
            .accessibilityLabel(tr("Drag SidePad window"))
            .overlay {
                if store.selection == .today {
                    PlanHeader(store: store).padding(.horizontal, 10)
                } else {
                    HStack(spacing: PadStyle.rowInset) {
                        Text(tr("Tasks")).font(PadStyle.title)
                            .accessibilityAddTraits(.isHeader).allowsHitTesting(false)
                        Spacer(minLength: 0)
                        let count = store.tasks.lazy.filter { !$0.isCompleted && $0.isAction }.count
                        Text(count == 0 ? tr("All done") : tr("{0} remaining", count))
                            .font(PadStyle.secondary).monospacedDigit().foregroundStyle(.secondary)
                            .lineLimit(1).fixedSize().allowsHitTesting(false)
                    }
                    .frame(maxWidth: TaskLayout.readable)
                    .padding(.horizontal, isEdge ? 10 : 22)
                }
            }
            .frame(height: store.selection == .today ? HeaderMetrics.todayHeight : HeaderMetrics.regularHeight)
    }

    private var todayWidthResizeHandle: some View {
        InteractionRegion(kind: .resizeWidth, began: beginResize, changed: resize, ended: endResize)
            .frame(width: 9, height: 42)
            .padding(.bottom, 8)
            .help(tr("Drag to resize Today width"))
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

    private var sidebar: some View {
        VStack(spacing: 3) {
            moveRegion.frame(height: max(44, presentation.titleInset))
                .accessibilityLabel(tr("Drag SidePad window"))
            navigation
            bottomActions
        }
        .padding(.horizontal, 10).padding(.bottom, 10)
        .frame(width: DesktopLayout.expanded)
        .background(Color.primary.opacity(0.035))
        .background(PadStyle.surface.contentShape(Rectangle()))
        .overlay(alignment: .trailing) { Rectangle().fill(PadStyle.separator).frame(width: PadStyle.outline) }
    }

    private var actionWidth: CGFloat {
        isEdge ? RailMetrics.hit(store.railWidthPreference) : DesktopLayout.expanded - 20
    }
    private var actionHeight: CGFloat { isEdge ? RailMetrics.itemHeight : PadStyle.controlHeight }

    private var navigation: some View {
        ScrollView {
            VStack(spacing: isEdge ? RailMetrics.itemSpacing : 3) {
                navigationButton("checkmark.circle", tr("Today"), selected: !covered && store.selection == .today) {
                    select(.today)
                }
                navigationButton("list.bullet", tr("Tasks"), selected: !covered && store.selection == .tasks) {
                    select(.tasks)
                }
                navigationButton("point.3.connected.trianglepath.dotted", tr("Threads"),
                                 selected: !covered && store.selection == .threads) { select(.threads) }
                if isEdge {
                    Divider().opacity(0.55).padding(.vertical, RailMetrics.dividerPadding)
                } else {
                    Text(tr("Websites")).font(PadStyle.metadata.weight(.semibold)).foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.leading, 12).padding(.top, 17).padding(.bottom, 3)
                        .accessibilityAddTraits(.isHeader)
                }
                ForEach(store.webItems) { item in websiteButton(item, width: actionWidth, named: !isEdge) }
            }
        }
        .scrollIndicators(isEdge ? .never : .automatic, axes: .vertical)
        .frame(maxHeight: .infinity)
    }

    @ViewBuilder private var bottomActions: some View {
        let left = store.side == .left
        let symbol = left ? "rectangle.lefthalf.inset.filled" : "rectangle.righthalf.inset.filled"
        let attach = left ? tr("Dock to Left") : tr("Dock to Right")
        navigationButton(isEdge ? "arrow.up.left.and.arrow.down.right" : symbol,
                         isEdge ? tr("Expand into Window") : attach, action: changeMode)
        actionLabel("plus", tr("Add"))
            .accessibilityHidden(true)
            .background(addHovered ? PadStyle.hover : .clear, in: PadStyle.shape)
            .overlay {
                RailActionMenu(leadingRail: leadingRail, interaction: actionMenuInteraction,
                    addTask: { if settingsPresenter.dismiss() { dismissSidebar(); showTaskSheet = true } },
                    addWebsite: { if settingsPresenter.dismiss() { dismissSidebar(); showWebsiteSheet = true } })
                    .frame(width: actionWidth, height: actionHeight)
            }
            .onHover { addHovered = $0 }
            .disabled(store.isReadOnly).opacity(store.isReadOnly ? 0.48 : 1)
        navigationButton("gearshape", tr("Settings"), selected: covered, action: settings)
    }

    private func actionLabel(_ symbol: String, _ title: String) -> some View {
        HStack(spacing: 10) {
            Image(systemName: symbol).font(PadStyle.icon).frame(width: 22)
            if !isEdge {
                Text(title).lineLimit(1)
                Spacer(minLength: 0)
            }
        }
        .padding(.horizontal, isEdge ? 0 : 10)
        .frame(width: actionWidth, height: actionHeight).contentShape(Rectangle())
    }

    private func navigationButton(_ symbol: String, _ title: String, selected: Bool = false,
                                  action: @escaping () -> Void) -> some View {
        Button(action: action) {
            actionLabel(symbol, title)
                .font(selected ? PadStyle.body.weight(.semibold) : PadStyle.body)
                .foregroundStyle(isEdge && selected ? Color.accentColor : Color.primary)
                .overlay(alignment: .leading) {
                    if selected && isEdge { Capsule().fill(Color.accentColor).frame(width: 3, height: 14) }
                }
                .background(selected && !isEdge ? PadStyle.press : .clear, in: PadStyle.shape)
        }
        .buttonStyle(PadRowStyle(selected: selected && isEdge)).help(title).accessibilityLabel(title)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityRemoveTraits(selected ? [] : .isSelected)
    }

    private func settings() {
        NSApp.sendAction(#selector(SidePadApp.showSettings), to: NSApp.delegate, from: nil)
    }

    private func websiteButton(_ item: WebItem, width: CGFloat, named: Bool) -> some View {
        let selected = !covered && store.selection == .web(item.id)
        let sleeping = !webContent.isActive(item.id)
        let height = isEdge ? RailMetrics.itemHeight : PadStyle.controlHeight
        let tooltip = item.name + (sleeping ? tr(" — Sleeping; click to wake")
            : selected ? tr(" — Click again for website controls") : "")
        return ZStack {
            HStack(spacing: 10) {
                FaviconView(item: item)
                    .frame(width: 22)
                    .overlay(alignment: .bottomTrailing) {
                        if sleeping && !named {
                            Image(systemName: "moon.fill").font(.system(size: 9))
                                .padding(2).background(PadStyle.surface, in: Circle()).offset(x: 3, y: 3)
                        }
                    }
                if named {
                    Text(verbatim: item.name).lineLimit(1).truncationMode(.middle)
                    Spacer(minLength: 0)
                    if selected && !sleeping { Image(systemName: "ellipsis").foregroundStyle(.secondary) }
                    if sleeping { Image(systemName: "moon.fill").font(PadStyle.metadata).foregroundStyle(.secondary) }
                }
            }
            .padding(.horizontal, named ? 10 : 0)
            .frame(width: width, height: height)
            .background(selected ? (isEdge ? PadStyle.selection : PadStyle.press) : .clear, in: PadStyle.shape)
            .accessibilityHidden(true)
            WebsiteIconTarget(label: tooltip, selected: selected, tooltip: tooltip,
                leftClick: { handleWebsiteRail(item, rightClick: false) },
                rightClick: { handleWebsiteRail(item, rightClick: true) })
                .frame(width: width, height: height)
        }
        .popover(isPresented: Binding(get: { !popoverFromMenu && popoverWebID == item.id },
                                      set: { if !$0 { popoverWebID = nil } }),
                 arrowEdge: leadingRail ? .trailing : .leading) { websitePopover(item) }
    }

    private var rail: some View {
        let hit = RailMetrics.hit(store.railWidthPreference)
        return VStack(spacing: RailMetrics.itemSpacing) {
            Button(action: hide) {
                RailChevron(edge: store.side)
                    .stroke(Color.primary, style: StrokeStyle(lineWidth: 1.8, lineCap: .round, lineJoin: .round))
                    .frame(width: 12, height: 12)
                    .frame(width: hit, height: RailMetrics.itemHeight)
            }
            .buttonStyle(PadRowStyle()).help(tr("Hide panel")).accessibilityLabel(tr("Hide panel"))
            if store.placement != .floating {
                navigationButton(store.autoHide ? "pin.slash" : "pin.fill",
                                 store.autoHide ? tr("Pin panel") : tr("Turn on Auto Hide")) { store.autoHide.toggle() }
                    .accessibilityValue(store.autoHide ? tr("Auto Hide") : tr("Pinned"))
            }
            moveRegion.frame(width: hit, height: RailMetrics.gripHeight)
                .overlay { Capsule().fill(Color.secondary.opacity(0.55)).frame(width: 18, height: 3).allowsHitTesting(false) }
                .help(tr("Drag SidePad window")).accessibilityLabel(tr("Drag SidePad window"))
            navigation
            bottomActions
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
        if covered && !settingsPresenter.dismiss() { return }
        if store.navigate(to: selection, composing: NSApp.keyWindow?.hasMarkedInput == true) { dismissSidebar() }
    }

    private func showCurrentWebsiteControls(for item: WebItem, fromMenu: Bool = false) {
        popoverLevel = .controls
        popoverFromMenu = fromMenu
        popoverWebID = item.id
    }

    private func handleWebsiteRail(_ item: WebItem, rightClick: Bool) {
        if covered {
            guard settingsPresenter.dismiss() else { return }
            if !rightClick && store.selection == .web(item.id) && webContent.isActive(item.id) { dismissSidebar(); return }
        }
        switch WebsiteRailAction.resolve(current: store.selection == .web(item.id),
                                         active: webContent.isActive(item.id), rightClick: rightClick) {
        case .controls: showCurrentWebsiteControls(for: item)
        case .settings:
            popoverLevel = .settings
            popoverFromMenu = false
            popoverWebID = item.id
        case .switchAndWake:
            popoverWebID = nil
            if store.selection == .web(item.id) {
                webContent.wake(item.id, url: item.url)
                dismissSidebar()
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
    var today: String {
        get { planned[PlanDay()] ?? "" }
        set { planned[PlanDay()] = newValue.isEmpty ? nil : newValue }
    }
    @Published var inbox = ""
    @Published var inboxKind = CaptureKind.task
    @Published var planned: [PlanDay: String] = [:]

    func commit(toToday: Bool, in store: WorkspaceStore) {
        guard store.capture(toToday ? today : inbox, kind: toToday ? .task : inboxKind,
                            day: toToday ? store.today : nil) else { return }
        if toToday { today = "" } else { inbox = "" }
    }
}

/// The native popup owns the entire icon cell, including the disclosure arrow.
/// A borderless SwiftUI Menu alone can shrink its hit target to the glyph.
struct CaptureTypePicker: NSViewRepresentable {
    @Binding var kind: CaptureKind

    final class Popup: NSPopUpButton {
        var choose: ((CaptureKind) -> Void)?
        override var intrinsicContentSize: NSSize { .init(width: TaskLayout.iconColumnWidth, height: PadStyle.controlHeight) }
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        @objc func picked() {
            let i = indexOfSelectedItem
            if CaptureKind.allCases.indices.contains(i) { choose?(CaptureKind.allCases[i]) }
        }
    }

    func makeNSView(context: Context) -> NSView {
        // NSControl alignment insets extend a popup beyond SwiftUI's frame.
        // The plain container keeps the native hit rectangle exactly 36 × 36.
        let cell = NSView()
        let button = Popup(frame: cell.bounds, pullsDown: false)
        button.autoresizingMask = [.width, .height]
        (button.cell as? NSPopUpButtonCell)?.arrowPosition = .noArrow
        cell.addSubview(button)
        button.isBordered = false
        button.isTransparent = true
        button.target = button
        button.action = #selector(Popup.picked)
        return cell
    }

    func updateNSView(_ container: NSView, context: Context) {
        guard let button = container.subviews.first as? Popup else { return }
        let titles = CaptureKind.allCases.map { tr($0.rawValue) }
        if button.itemTitles != titles {
            button.removeAllItems()
            button.addItems(withTitles: titles)
            for (i, item) in CaptureKind.allCases.enumerated() {
                button.item(at: i)?.image = NSImage(systemSymbolName: item.icon, accessibilityDescription: nil)
            }
        }
        button.selectItem(at: CaptureKind.allCases.firstIndex(of: kind)!)
        button.choose = { kind = $0 }
        button.setAccessibilityLabel(tr("Capture as"))
        button.setAccessibilityValue(tr(kind.rawValue))
        button.toolTip = tr("Choose task, note, idea, link or unsorted text")
    }
}

private struct TaskEntryView: View {
    let title: String
    let toToday: Bool
    @ObservedObject var store: WorkspaceStore
    @EnvironmentObject private var entries: TaskEntryDrafts
    @Environment(\.workspaceFieldEditor) private var fieldEditor
    @FocusState private var focused: Bool
    @State private var hovered = false

    var day: PlanDay? = nil

    private var input: Binding<String> {
        if toToday {
            let key = day ?? store.today
            return Binding(get: { entries.planned[key] ?? "" }, set: { value in
                entries.planned[key] = value.isEmpty ? nil : value
                store.draftingDay = value.isEmpty ? nil : key
            })
        }
        return $entries.inbox
    }

    private func submit() {
        if toToday {
            let key = day ?? store.today
            if store.capture(input.wrappedValue, kind: .task, day: key) {
                entries.planned[key] = nil
                store.draftingDay = nil
            }
        } else { entries.commit(toToday: false, in: store) }
        focused = true
    }

    var body: some View {
        HStack(spacing: TaskLayout.checkboxSpacing) {
            ZStack {
                Image(systemName: "plus").font(PadStyle.icon)
                    .foregroundStyle(focused ? Color.accentColor : Color.secondary)
                    .accessibilityHidden(true)
                if !toToday {
                    Image(systemName: "chevron.down").font(.system(size: 8, weight: .semibold))
                        .offset(x: 13).foregroundStyle(.secondary).accessibilityHidden(true)
                    CaptureTypePicker(kind: $entries.inboxKind)
                }
            }
            .frame(width: TaskLayout.iconColumnWidth, height: PadStyle.controlHeight)
            let prompt = toToday || entries.inboxKind == .task ? title : tr("Add {0} to Inbox", tr(entries.inboxKind.rawValue).lowercased())
            TextField(prompt, text: input, axis: .vertical)
                .lineLimit(1...5).textFieldStyle(.plain).focused($focused)
                .onKeyPress(.return, phases: [.down, .repeat]) { press in
                    guard press.modifiers.contains(.shift),
                          let editor = fieldEditor(),
                          !editor.hasMarkedText() else { return .ignored }
                    editor.insertNewlineIgnoringFieldEditor(nil)
                    return .handled
                }
                .onSubmit(submit)
                .onExitCommand { focused = false }
                .accessibilityLabel(prompt).help(tr("Return to add · Shift-Return for a new line"))
                .padding(.trailing, PadStyle.rowInset)
            if !input.wrappedValue.isEmpty {
                Button(action: submit) { Image(systemName: "arrow.up.circle.fill").padIcon(tr("Save item")) }
                    .buttonStyle(PadRowStyle()).foregroundStyle(Color.accentColor)
            }
        }
        .font(PadStyle.body)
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
            Text(tr("Add Task")).font(PadStyle.title)
            TextField(tr("Task title"), text: $title)
                .focused($titleFocused)
                .onSubmit(add)
            Picker(tr("Place in"), selection: $toToday) {
                Text(tr("Today")).tag(true)
                Text(tr("Inbox")).tag(false)
            }
            if let error = store.persistenceError { PadNotice(message: error) }
            HStack {
                Spacer()
                Button(tr("Cancel")) { dismiss() }.keyboardShortcut(.cancelAction)
                Button(tr("Add"), action: add)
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
    @EnvironmentObject private var coordinator: ThreadsCoordinator
    @State private var scheduling = false
    @State private var filing = false
    @State private var editing = false
    @State private var title = ""
    @FocusState private var titleFocused: Bool

    var body: some View {
        HStack(spacing: TaskLayout.checkboxSpacing) {
            if task.isAction {
                Button { store.toggleCompleted(task.id) } label: {
                    Image(systemName: task.isCompleted ? "checkmark.circle.fill" : "circle")
                        .font(.system(size: 16))
                        .foregroundStyle(task.isCompleted ? Color.secondary : Color.accentColor)
                        .frame(width: TaskLayout.iconColumnWidth, height: 36)
                        .contentShape(Rectangle())
                }
                .buttonStyle(PadRowStyle())
                .accessibilityLabel(task.isCompleted ? tr("Reopen {0}", task.title) : tr("Complete {0}", task.title))
                .accessibilityValue(task.isCompleted ? tr("Completed") : tr("Open"))
            } else {
                Image(systemName: task.kind?.icon ?? "note.text").font(PadStyle.icon)
                    .foregroundStyle(.secondary).frame(width: TaskLayout.iconColumnWidth, height: PadStyle.controlHeight)
                    .accessibilityLabel(tr(task.kind?.rawValue ?? "Note"))
            }
            if editing {
                TextField(task.isAction ? tr("Task title") : tr("Text"), text: $title, axis: .vertical)
                    .lineLimit(1...8).textFieldStyle(.plain)
                    .focused($titleFocused).padding(.vertical, 6).padField(focused: titleFocused)
                    .onSubmit { finishEditing() }
                    .onExitCommand { editing = false; titleFocused = false }
                    .onChange(of: titleFocused) { _, focused in if !focused { finishEditing() } }
                    .onAppear { titleFocused = true }
            } else {
                if task.isCompleted {
                    titleView
                } else {
                    titleView.overlay {
                        TaskDragSurface(title: task.title,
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
            .frame(width: PadStyle.iconTarget, height: PadStyle.iconTarget)
            .help(task.isAction ? tr("Task actions") : tr("Item actions"))
            .accessibilityLabel(tr("Actions for {0}", task.title))
        }
        .padding(.vertical, TaskLayout.rowPadding)
        .font(PadStyle.body)
        .contextMenu { taskActions }
        .sheet(isPresented: $scheduling) { ItemScheduleSheet(store: store, task: task) }
        .sheet(isPresented: $filing) { FileCaptureSheet(task: task, coordinator: coordinator) }
    }

    @ViewBuilder private var taskActions: some View {
        Button(task.isAction ? tr("Edit Title") : tr("Edit Text")) { beginEditing() }
        if let openHistory { Button(tr("View Progress…"), action: openHistory) }
        if task.isAction, let addSubtask { Button(tr("Add Subtask…"), action: addSubtask) }
        if task.isAction, let editDetails { Button(tr("Task Details…"), action: editDetails) }
        Divider()
        Button(task.isToday ? tr("Remove from Today") : tr("Move to Today")) { store.setToday(task.id, !task.isToday) }
        Button(tr("Schedule…")) { scheduling = true }
        if !task.isCompleted {
            if task.scheduled != store.today.adding(1) {
                Button(tr("Move to Tomorrow")) { store.schedule(task.id, on: store.today.adding(1)) }
            }
            if let date = task.scheduled, date > store.today {
                Button(tr("Carry to Next Day")) { store.schedule(task.id, on: date.adding(1)) }
            }
            if task.scheduled != nil || task.filed == true {
                Button(tr("Return to Inbox")) { store.schedule(task.id, on: nil) }
            }
            if task.threadID == nil {
                Button(tr("File in Project…")) { filing = true }
                if task.filed != true {
                    Button(tr("Keep as Note")) { changeKind(.note, retain: true) }
                }
            }
            Menu(tr("Convert to")) {
                ForEach(CaptureKind.allCases, id: \.self) { kind in
                    Button(tr(kind.rawValue)) { changeKind(kind) }
                }
            }
        }
        Divider()
        Button(tr("Move Up")) { store.moveTask(task.id, by: -1) }
        Button(tr("Move Down")) { store.moveTask(task.id, by: 1) }
        Divider()
        Button(task.isAction ? tr("Delete Task") : tr("Delete Item"), role: .destructive) { store.deleteTask(task.id) }
    }

    private func changeKind(_ kind: CaptureKind, retain: Bool = false) {
        do { try store.classify(task.id, as: kind, retain: retain) }
        catch { store.taskError = error.localizedDescription }
    }
    private func beginEditing() { title = task.title; editing = true }
    private func activateTitle() {
        if let openHistory { openHistory() }
        else { beginEditing() }
    }
    private var titleView: some View {
        Button(action: activateTitle) {
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: task.title)
                    .strikethrough(task.isCompleted)
                    .foregroundStyle(task.isCompleted ? .secondary : .primary)
                    .fixedSize(horizontal: false, vertical: true)
                if store.selection != .today, let date = task.scheduled, date != store.today {
                    Text(tr("Planned {0}", date.localNoon.display(time: .omitted)))
                        .font(PadStyle.metadata).foregroundStyle(.secondary)
                }
                if task.isAction, let due = task.dueDate {
                    Text(tr("Due {0}", due.display(time: .omitted)))
                        .font(PadStyle.metadata).foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .frame(minHeight: 36)
            .contentShape(Rectangle())
        }
        .buttonStyle(PadRowStyle())
        .accessibilityLabel(openHistory == nil ? tr("Edit {0}", task.title) : tr("Progress for {0}", task.title))
        .help(openHistory == nil ? tr("Edit task") : tr("View progress history; use Edit in the task menu to rename"))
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
            .onDrop(of: [TaskDragView.markerType], isTargeted: $targeted) { _ in
                guard let id = store.draggedTaskID else { return false }
                withAnimation(PadMotion.selection.animation(reduced: NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)) {
                    store.placeTask(id, inToday: toToday, relativeTo: targetID)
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
    var completed = false
    @State private var expanded = false
    @State private var confirmingClear = false
    private var heading: some View {
        HStack(alignment: .firstTextBaseline, spacing: 7) {
            Text(title).font(PadStyle.heading).accessibilityAddTraits(.isHeader)
            Text("\(tasks.count)").font(PadStyle.secondary).monospacedDigit().foregroundStyle(.secondary)
        }
    }
    private var highlighted: Bool {
        store.draggedTaskID != nil && (targeted || (dropToToday != nil && store.hoveredTaskSection == dropToToday))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: TaskLayout.rowSpacing) {
            if showHeader {
                HStack(alignment: .firstTextBaseline) {
                    if completed {
                        Button { expanded.toggle() } label: {
                            HStack {
                                heading
                                Image(systemName: expanded ? "chevron.down" : "chevron.right")
                                    .font(PadStyle.metadata).foregroundStyle(.secondary)
                            }.contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityValue(expanded ? tr("Expanded") : tr("Collapsed"))
                    } else { heading }
                    Spacer()
                    if completed, !tasks.isEmpty {
                        Button(tr("Clear…")) { confirmingClear = true }
                            .controlSize(.small).buttonStyle(.borderless)
                            .confirmationDialog(tr("Clear {0} completed tasks?", tasks.count), isPresented: $confirmingClear,
                                                titleVisibility: .visible) {
                                Button(tr("Clear Completed Tasks"), role: .destructive) { store.clearCompleted() }
                                Button(tr("Cancel"), role: .cancel) {}
                            } message: {
                                Text(tr("This removes completed tasks and their local task history across all projects. Saved project checkpoints remain. This cannot be undone."))
                            }
                    }
                }
                .frame(minHeight: 24)
                .padding(.bottom, 3)
            }
            if !completed || expanded {
                ForEach(tasks) { task in
                    TaskRow(task: task, store: store,
                            openHistory: openTaskHistory.map { action in { action(task.id) } })
                        .modifier(TaskDragAndDrop(store: store, task: task, toToday: dropToToday))
                }
            }
            if tasks.isEmpty && !showHeader && dropToToday == true {
                Text(tr("No tasks for today"))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .padding(.vertical, 4)
            }
            if let dropToToday {
                TaskEntryView(title: dropToToday ? tr("Add to Today") : tr("Add to Inbox"),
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
        .padding(.vertical, showHeader ? 8 : 3)
        .background(highlighted ? PadStyle.selection : Color.clear, in: PadStyle.shape)
        .contentShape(Rectangle())
        .onDrop(of: [TaskDragView.markerType], isTargeted: $targeted) { _ in
            guard let dropToToday, let id = store.draggedTaskID else { return false }
            withAnimation(PadMotion.selection.animation(reduced: NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)) {
                store.placeTask(id, inToday: dropToToday)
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
    @ViewBuilder let content: Content
    var body: some View {
        GeometryReader { proxy in
            ScrollView {
                content
                    .frame(maxWidth: TaskLayout.readable, alignment: .leading)
                    .padding(.horizontal, TaskLayout.inset(proxy.size.width))
                    .padding(.vertical, 10)
                    .frame(maxWidth: .infinity)
            }
        }
    }
}

struct TodayView: View {
    @ObservedObject var store: WorkspaceStore
    let preferredHeight: (CGFloat) -> Void
    var openTaskHistory: ((UUID) -> Void)? = nil
    @Environment(\.workspaceMode) private var mode
    @State private var taskHeight: CGFloat = 0

    var body: some View {
        let day = store.displayedDay
        let library = store.documents
        let doc = library.document(.day(day))
        let current = day == store.today
        GeometryReader { viewport in
            let gutter = TaskLayout.inset(viewport.size.width)
            let split = DesktopLayout.split(mode, contentWidth: viewport.size.width)
            let layout = split ? AnyLayout(HStackLayout(alignment: .top, spacing: 26))
                               : AnyLayout(VStackLayout(alignment: .leading, spacing: PadStyle.rowInset))
            let width = viewport.size.width - gutter * 2
            ScrollView {
                layout {
                    VStack(alignment: .leading, spacing: 3) {
                        if split { Text(tr("Tasks")).font(PadStyle.heading).frame(height: 32) }
                        TaskSection(title: tr("Today"), tasks: store.todayPageTasks, store: store,
                                    showHeader: false, dropToToday: current ? true : nil, openTaskHistory: openTaskHistory)
                        if !current {
                            TaskEntryView(title: tr("Add to this day"), toToday: true, store: store, day: day)
                        }
                        PlanMoves(entries: store.tasks.flatMap { $0.moves ?? [] }.filter { $0.from == day })
                        if split { allTasks }
                    }
                    .frame(width: split ? min(450, max(268, width * 0.42)) : nil, alignment: .leading)
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { measure($0) }
                    NotebookPane(library: library, doc: doc, title: tr("Notes")) { focused in
                        if focused { store.editingDay = day }
                        else if store.editingDay == day { store.editingDay = nil }
                    }.id(day)
                    .frame(height: max(212, viewport.size.height - (split ? 24 : taskHeight + 76)))
                    if !split { allTasks }
                }
                .frame(maxWidth: split ? 1240 : TaskLayout.readable, alignment: .leading)
                .padding(.horizontal, gutter).padding(.vertical, 10)
                .frame(maxWidth: .infinity)
            }
        }
    }

    private var allTasks: some View {
        Button { store.navigate(to: .tasks, composing: NSApp.keyWindow?.hasMarkedInput == true) } label: {
            HStack {
                Text(tr("All Tasks"))
                Spacer()
                Image(systemName: "chevron.right")
            }
            .padding(.horizontal, 6).frame(minHeight: 34)
        }.buttonStyle(PadRowStyle()).foregroundStyle(.secondary)
    }

    private func measure(_ height: CGFloat) {
        taskHeight = height
        preferredHeight(min(680, height + 324))
    }
}

struct TasksView: View {
    @ObservedObject var store: WorkspaceStore
    var openTaskHistory: ((UUID) -> Void)? = nil
    var body: some View {
        NativePage {
            VStack(alignment: .leading, spacing: TaskLayout.sectionSpacing) {
                TaskSection(title: tr("Today"), tasks: store.todayTasks, store: store, dropToToday: true,
                            openTaskHistory: openTaskHistory)
                Divider()
                TaskSection(title: tr("Inbox"), tasks: store.inboxTasks, store: store, dropToToday: false,
                            openTaskHistory: openTaskHistory)
                Divider()
                if !store.otherPlans.isEmpty {
                    TaskSection(title: tr("Other dates"), tasks: store.otherPlans, store: store, openTaskHistory: openTaskHistory)
                    Divider()
                }
                if !store.retainedNotes.isEmpty {
                    TaskSection(title: tr("Notes"), tasks: store.retainedNotes, store: store, openTaskHistory: openTaskHistory)
                    Divider()
                }
                TaskSection(title: tr("Completed"), tasks: store.completedTasks, store: store,
                            openTaskHistory: openTaskHistory, completed: true)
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
                                .accessibilityLabel(tr("Loading website"))
                        }
                    }
                    .overlay {
                        if let message = webContent.loadError {
                            VStack(spacing: 12) {
                                Image(systemName: "network.slash").font(.title2).foregroundStyle(.secondary)
                                Text(tr("Couldn’t load {0}", item.name)).font(PadStyle.heading).lineLimit(2)
                                Text(displayMessage(message)).font(PadStyle.secondary).foregroundStyle(.secondary).lineLimit(4).help(displayMessage(message))
                                Button(tr("Try Again")) { webContent.retry(item) }
                            }.multilineTextAlignment(.center).padding(PadStyle.gutter)
                                .frame(maxWidth: .infinity, maxHeight: .infinity).background(PadStyle.surface)
                        }
                    }
            } else {
                VStack(spacing: 10) {
                    Image(systemName: "moon.zzz").font(.system(size: 24)).foregroundStyle(.secondary)
                    Text(tr("Website sleeping")).font(PadStyle.heading)
                    Button(tr("Wake Website")) { webContent.wake(item.id, url: item.url) }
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
                control("chevron.left", tr("Back"), enabled: webContent.canGoBack) { webContent.goBack() }
                control("chevron.right", tr("Forward"), enabled: webContent.canGoForward) { webContent.goForward() }
                control("house", tr("Home"), enabled: webContent.webView != nil) { webContent.load(item.url) }
                control("arrow.clockwise", tr("Reload"), enabled: webContent.webView != nil) { webContent.reload() }
                control("arrow.up.right", tr("Open in Default Browser")) {
                    NSWorkspace.shared.open(webContent.lastURL(for: item))
                }
            }
            let awake = webContent.isActive(item.id)
            Button(awake ? tr("Sleep Now") : tr("Wake Website")) {
                if awake { webContent.sleep(item.id) }
                else { webContent.wake(item.id, url: item.url) }
            }
            Divider()
            Button(action: showSettings) {
                HStack { Text(tr("Website Settings")); Spacer(); Image(systemName: "chevron.right") }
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
                Button(action: onBack) { Label(tr("Website Settings"), systemImage: "chevron.left") }
                    .buttonStyle(.plain).font(.headline)
            } else { Text(tr("Website Settings")).font(.headline) }
            Text(tr("Name")).font(.caption).foregroundStyle(.secondary)
            TextField(tr("Name"), text: $name).disabled(item.id == WebItem.chatGPTID)
            Text(tr("URL")).font(.caption).foregroundStyle(.secondary)
            TextField(tr("URL"), text: $url)
                .textContentType(.URL)
                .disabled(item.id == WebItem.chatGPTID)
            Toggle(tr("Auto Sleep When Inactive"), isOn: Binding(
                get: { store.webItem(id: item.id)?.autoSleepWhenInactive ?? false },
                set: { store.setAutoSleep(item.id, enabled: $0) }))
            .toggleStyle(.switch)
            .controlSize(.small)
            if let error { Text(displayMessage(error)).font(.caption).foregroundStyle(PadStyle.error) }
            if item.id != WebItem.chatGPTID {
                HStack {
                    Button(tr("Remove Website"), role: .destructive, action: onDelete)
                    Spacer()
                    Button(tr("Save")) {
                        if let message = store.updateWebsite(item.id, name: name, urlText: url) { error = message }
                        else {
                            if let updated = store.webItem(id: item.id), updated.url != item.url {
                                webContent.updateSite(updated, selected: store.selection == .web(item.id))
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
        return WebItem(name: name.isEmpty ? (value.host ?? tr("Website")) : name, url: value)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(tr("Add Website")).font(PadStyle.title)
            TextField(tr("Name"), text: $name)
            TextField(tr("URL"), text: $url)
                .textContentType(.URL)
            HStack(spacing: 10) {
                if let preview { FaviconView(item: preview) }
                Text(preview?.url.host ?? tr("Icon preview"))
                    .foregroundStyle(.secondary)
            }
            if let error { Text(displayMessage(error)).font(.caption).foregroundStyle(PadStyle.error) }
            HStack {
                Spacer()
                Button(tr("Cancel")) { dismiss() }.keyboardShortcut(.cancelAction)
                Button(tr("Add")) {
                    if let message = store.addWebsite(name: name, urlText: url) { error = message }
                    else { dismiss() }
                }
                .keyboardShortcut(.defaultAction)
            }
        }
        .padDialog()
    }
}
