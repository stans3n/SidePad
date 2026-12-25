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
    // Projects and one site, the separator, and the three footer actions.
    static let footerThreshold = 5 * (itemHeight + itemSpacing) + 2 * dividerPadding + 1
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
    static let rowPadding: CGFloat = 2
    static let sectionSpacing: CGFloat = 8
    static let readable: CGFloat = 700
    static func inset(_ width: CGFloat) -> CGFloat { width < 380 ? 10 : 22 }
    // Preserve the native Inbox popup's 36-point target and center its glyph
    // on the same axis as the checkboxes and disclosure control.
    static let iconColumnWidth = PadStyle.controlHeight
    static let columnSpacing: CGFloat = 4
    static let titleInset = iconColumnWidth + columnSpacing
    static let actionColumnWidth = PadStyle.iconTarget

    @ViewBuilder static func focusRing(_ focused: Bool) -> some View {
        if focused {
            PadStyle.shape.strokeBorder(Color.accentColor, lineWidth: 1.5).allowsHitTesting(false)
        }
    }
}

enum HeaderMetrics {
    static let regularHeight: CGFloat = 44
    static let todayHeight: CGFloat = 58
    static let taskHeader = PadStyle.iconTarget + TaskLayout.rowSpacing
    static let listTop: CGFloat = 10
    static let edgeTasksHeight = todayHeight + listTop - taskHeader
    static let resizeGrip: CGFloat = 8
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
    let webView: ClickableWebView
    func makeNSView(context: Context) -> ClickableWebView { webView }
    func updateNSView(_ nsView: ClickableWebView, context: Context) {
        nsView.workspaceCovered = context.environment.workspaceCovered
    }
}

struct WebsiteIconTarget: NSViewRepresentable {
    let label: String
    let selected: Bool
    let tooltip: String
    let leftClick: () -> Void
    let rightClick: () -> Void
    let pressed: (Bool) -> Void
    func makeNSView(context: Context) -> WebsiteIconView { WebsiteIconView() }
    func updateNSView(_ view: WebsiteIconView, context: Context) {
        view.leftClick = leftClick
        view.rightClick = rightClick
        view.pressed = pressed
        view.isEnabled = context.environment.isEnabled
        view.setAccessibilityLabel(label)
        view.setAccessibilitySelected(selected)
        view.toolTip = tooltip
    }
}

final class WebsiteIconView: NavigationHitButton {
    var leftClick: (() -> Void)?
    var rightClick: (() -> Void)?
    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        isBordered = false
        (cell as? NSButtonCell)?.highlightsBy = []
        title = ""
        target = self
        action = #selector(open)
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    @objc private func open() { leftClick?() }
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
    let pressed: (Bool) -> Void
    let captureFocus: (WorkspaceFocus?) -> Void
    let addTask: () -> Void
    let addWebsite: () -> Void

    func makeNSView(context: Context) -> RailActionButton { RailActionButton() }
    func updateNSView(_ view: RailActionButton, context: Context) {
        view.toolTip = tr("Add Task or Website")
        view.setAccessibilityLabel(tr("Add Task or Website"))
        view.isEnabled = context.environment.isEnabled
        view.leadingRail = leadingRail
        view.interaction = interaction
        view.pressed = pressed
        view.captureFocus = captureFocus
        view.addTask = addTask
        view.addWebsite = addWebsite
    }
}

final class RailActionButton: NavigationHitButton {
    var leadingRail = true
    var interaction: ((Bool) -> Void)?
    var captureFocus: ((WorkspaceFocus?) -> Void)?
    var addTask: (() -> Void)?
    var addWebsite: (() -> Void)?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        isBordered = false
        (cell as? NSButtonCell)?.highlightsBy = []
        title = ""
        target = self
        action = #selector(openMenu)
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    @objc private func openMenu() {
        guard isEnabled, let window, !window.hasMarkedInput else { return }
        let rect = window.convertToScreen(convert(bounds, to: nil))
        let center = NSPoint(x: rect.midX, y: rect.midY)
        guard let screen = WindowGeometry.screen(containing: center) ?? window.screen else { return }
        let menu = NSMenu()
        for (kind, action) in [(CreationKind.task, #selector(selectTask)), (.website, #selector(selectWebsite))] {
            let item = menu.addItem(withTitle: kind.title, action: action, keyEquivalent: "")
            item.target = self
            item.image = kind.symbol
        }
        menu.update()
        let frame = AddMenuPlacement.frame(button: rect, menu: menu.size,
            screen: screen.visibleFrame, leadingRail: leadingRail)
        let focus = WorkspaceFocus(window)
        captureFocus?(focus)
        interaction?(true)
        defer { interaction?(false); captureFocus?(nil) }
        let chosen = menu.popUp(positioning: nil, at: NSPoint(x: frame.minX, y: frame.maxY), in: nil)
        if !chosen && window.isKeyWindow && !window.hasMarkedInput { focus.restore(in: window) }
    }
    @objc private func selectTask() { addTask?() }
    @objc private func selectWebsite() { addWebsite?() }
}

enum WebsitePopoverLevel { case controls, settings, directSettings }

enum WebsiteRailAction: Equatable {
    case controls, settings, switchAndWake
    static func resolve(current: Bool, active: Bool, rightClick: Bool) -> Self {
        if current && active { return .controls }
        return rightClick ? .settings : .switchAndWake
    }
}

struct WorkspaceView: View {
    @Environment(\.workspaceComposing) private var composing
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
    let beginResize: (NSPoint, Bool) -> Void
    let resize: (NSPoint) -> Void
    let endResize: (NSPoint) -> Void
    @State private var inboxRequest = 0
    @State private var reading = TaskReadingPosition()
    let actionMenuInteraction: (Bool) -> Void
    let dismissSidebar: () -> Void
    @State private var addTracking = false
    @State private var addPressed = false
    @State private var pressedSite: UUID?
    @State private var menuFocus: WorkspaceFocus?
    @State private var creation: CreationRequest?
    @State private var closing: CreationRequest?
    @State private var popoverWebID: UUID?
    @State private var popoverLevel: WebsitePopoverLevel = .controls
    @State private var popoverFromMenu = false
    @State private var progressTarget: ProgressMemoryTarget?
    private var isEdge: Bool { presentation.mode == .edge }
    private var docked: Bool { isEdge && store.placement != .floating }
    // The rail faces the workspace, opposite the attached screen edge.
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
        .onReceive(presentation.createItem, perform: create)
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
        .sheet(item: $creation, onDismiss: {
            closing?.restoreAfterDismissal(store, settings: settingsPresenter)
            closing = nil
        }) { request in
            switch request.kind {
            case .task: AddTaskView(store: store, request: request)
            case .website: AddWebsiteView(store: store, request: request)
            }
        }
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
        let scope = store.selection == .tasks ? store.overview.scope
            : (store.selection == .today ? store.dayPlan.scope : TaskScope([]))
        let rail = RailMetrics.width(store.railWidthPreference)
        let target = docked ? presentation.edgeTarget : nil
        let web = docked ? presentation.webTarget : nil
        let alignment: Alignment = docked && store.side == .right ? .topTrailing : .topLeading
        let browsing = store.selection.presentation == .web
        return GeometryReader { viewport in
            ZStack(alignment: alignment) {
                // Keep a loaded page mounted across native tabs. Its size
                // changes only for a new Web target or a user resize.
                if let item = browserItem {
                    WebWorkspaceView(item: item, webContent: webContent)
                        .frame(width: web.map { max(0, $0.width - rail) },
                               height: web.map { max(0, $0.height - HeaderMetrics.resizeGrip) })
                        .opacity(browsing ? 1 : 0)
                        .allowsHitTesting(browsing)
                        .accessibilityHidden(!browsing)
                        .disabled(!browsing || store.isReadOnly)
                }
                VStack(spacing: 0) {
                    if store.selection == .today || store.selection == .tasks { header(scope) }
                    if let error = store.persistenceError ?? store.taskError {
                        let drafts = store.isReadOnly ? entries.unsavedText(in: store) : ""
                        ScrollView {
                            VStack(alignment: .leading, spacing: PadStyle.rowInset) {
                                PadNotice(message: error, dismiss: store.persistenceError == nil ? { store.taskError = nil } : nil)
                                if !drafts.isEmpty {
                                    Text(tr("Copy unsaved text before reopening.")).font(PadStyle.secondary.weight(.semibold))
                                    Text(verbatim: drafts).font(PadStyle.body).textSelection(.enabled)
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                            }
                            .padding(.horizontal, PadStyle.gutter).padding(.vertical, PadStyle.rowInset)
                        }
                        .frame(maxHeight: drafts.isEmpty ? 80 : 116)
                        .background(PadStyle.surface)
                    }
                    if !browsing { content(scope).disabled(store.isReadOnly) }
                }
                .frame(width: target.map { max(0, $0.width - rail) },
                       height: target.map { max(0, $0.height - HeaderMetrics.resizeGrip) }, alignment: .top)
            }
            .frame(width: viewport.size.width, height: viewport.size.height, alignment: alignment)
            .clipped()
            .contentShape(Rectangle())
        }
        .padding(.bottom, docked ? HeaderMetrics.resizeGrip : 0)
        .overlay(alignment: .bottom) {
            if docked {
                InteractionRegion(kind: .resize, began: { beginResize($0, false) }, changed: resize, ended: endResize)
                    .frame(height: HeaderMetrics.resizeGrip)
                    .help(tr("Drag to resize the workspace"))
            }
        }
        .overlay(alignment: .bottomTrailing) {
            if isEdge && !docked { floatingResizeHandle }
        }
        .overlay(alignment: store.side == .right ? .bottomLeading : .bottomTrailing) {
            if docked && store.selection.presentation == .today { todayWidthResizeHandle }
        }
    }

    private var browserItem: WebItem? {
        if case let .web(id) = store.selection { return store.webItem(id: id) }
        return webContent.activeID.flatMap { store.webItem(id: $0) }
    }

    private var moveRegion: InteractionRegion {
        InteractionRegion(kind: .move, began: beginMove, changed: move, ended: endMove)
    }

    private func header(_ scope: TaskScope) -> some View {
        moveRegion
            .accessibilityLabel(tr("Drag SidePad window"))
            .overlay {
                if store.selection == .today {
                    PlanHeader(store: store, scope: scope).padding(.horizontal, isEdge ? 10 : PadStyle.groupGap)
                } else {
                    HStack(spacing: PadStyle.rowInset) {
                        Text(tr("Tasks")).font(PadStyle.title)
                            .accessibilityAddTraits(.isHeader).allowsHitTesting(false)
                        Spacer(minLength: 0)
                        if let status = scope.status {
                            Text(status).font(PadStyle.secondary).monospacedDigit().foregroundStyle(.secondary)
                                .lineLimit(1).allowsHitTesting(false).layoutPriority(-1)
                        }
                        if isEdge {
                            Button { inboxRequest += 1 } label: {
                                Label(tr("Inbox"), systemImage: "tray")
                                    .font(PadStyle.secondary).fixedSize()
                                    .padding(.horizontal, 6).frame(minHeight: PadStyle.iconTarget)
                            }
                            .buttonStyle(PadRowStyle()).foregroundStyle(.tint)
                        }
                    }
                    .frame(maxWidth: TaskLayout.readable)
                    .padding(.horizontal, isEdge ? 10 : PadStyle.gutter)
                }
            }
            .frame(height: store.selection == .today ? HeaderMetrics.todayHeight : (isEdge ? HeaderMetrics.edgeTasksHeight : HeaderMetrics.regularHeight))
    }

    private var todayWidthResizeHandle: some View {
        InteractionRegion(kind: .resizeWidth, began: { beginResize($0, true) }, changed: resize, ended: endResize)
            .frame(width: 9, height: 42)
            .padding(.bottom, 8)
            .help(tr("Drag to resize Today width"))
    }

    private var floatingResizeHandle: some View {
        InteractionRegion(kind: .resize, began: { beginResize($0, false) }, changed: resize, ended: endResize)
        .frame(width: 20, height: 20)
        .padding(3)
    }

    private func content(_ scope: TaskScope) -> some View {
        Group {
            switch store.selection {
            case .today:
                TodayView(scope: scope, store: store, reading: reading,
                          openTaskHistory: { progressTarget = .task($0) })
            case .tasks:
                TasksView(scope: scope, store: store, reading: reading, inboxRequest: inboxRequest, openTaskHistory: { progressTarget = .task($0) })
            case .threads:
                ThreadsView(workspace: store, threads: threads, settings: aiSettings, attachments: attachments,
                            coordinator: threadsCoordinator, viewState: threadsViewState, moveRegion: moveRegion)
            case .web: EmptyView()
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var sidebar: some View {
        VStack(spacing: 3) {
            moveRegion.frame(height: max(44, presentation.titleInset))
                .accessibilityLabel(tr("Drag SidePad window"))
            navigation()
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

    @ViewBuilder private var taskNavigation: some View {
        navigationButton("calendar", tr("Today"), selected: !covered && store.selection == .today) {
            select(.today)
        }
        navigationButton("checklist", tr("Tasks"), selected: !covered && store.selection == .tasks) {
            select(.tasks)
        }
    }

    private func navigation(scrollActions: Bool = false) -> some View {
        ScrollView {
            VStack(spacing: isEdge ? RailMetrics.itemSpacing : 3) {
                if !isEdge { taskNavigation }
                navigationButton("folder", tr("Projects"),
                                 selected: !covered && store.selection == .threads) { select(.threads) }
                if isEdge {
                    Divider().opacity(0.55).padding(.vertical, RailMetrics.dividerPadding)
                } else {
                    Text(tr("Websites")).font(PadStyle.secondary.weight(.semibold)).foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.leading, 12).padding(.top, 17).padding(.bottom, 3)
                        .accessibilityAddTraits(.isHeader)
                }
                ForEach(store.webItems) { item in websiteButton(item, width: actionWidth, named: !isEdge) }
                if scrollActions {
                    Divider().opacity(0.55).padding(.vertical, RailMetrics.dividerPadding)
                    bottomActions
                }
            }
        }
        .scrollIndicators(isEdge ? .never : .automatic, axes: .vertical)
        .frame(maxHeight: .infinity)
    }

    private var selectionEdge: HorizontalEdge? {
        guard isEdge else { return nil }
        return leadingRail ? .leading : .trailing
    }

    @ViewBuilder private var bottomActions: some View {
        let left = store.side == .left
        let symbol = left ? "rectangle.lefthalf.inset.filled" : "rectangle.righthalf.inset.filled"
        let attach = left ? tr("Dock to Left") : tr("Dock to Right")
        navigationButton(isEdge ? "arrow.up.left.and.arrow.down.right" : symbol,
                         isEdge ? tr("Expand into Window") : attach, action: changeMode)
        actionLabel("plus", tr("Add"))
            .accessibilityHidden(true)
            .overlay {
                RailActionMenu(leadingRail: leadingRail, interaction: { active in
                    addTracking = active
                    actionMenuInteraction(active)
                }, pressed: { addPressed = $0 },
                    captureFocus: { menuFocus = $0 },
                    addTask: { create(.task) }, addWebsite: { create(.website) })
                    .frame(width: actionWidth, height: actionHeight)
            }
            .modifier(NavigationSurface(pressed: addTracking || addPressed))
            .disabled(store.isReadOnly)
        navigationButton("gearshape", tr("Settings"), selected: covered, action: settings)
    }

    private func actionLabel(_ symbol: String, _ title: String) -> some View {
        HStack(spacing: 10) {
            Image(systemName: symbol).font(PadStyle.icon).frame(width: PadStyle.symbolColumn)
            if !isEdge {
                Text(title).lineLimit(1)
                Spacer(minLength: 0)
                if symbol == "plus" {
                    Image(systemName: "chevron.right").font(PadStyle.metadata.weight(.semibold)).foregroundStyle(.secondary)
                }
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
                .foregroundStyle(.primary)
        }
        .buttonStyle(NavigationStyle(selected: selected, marker: selectionEdge))
        .help(title).accessibilityLabel(title)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityRemoveTraits(selected ? [] : .isSelected)
    }

    private func create(_ kind: CreationKind) {
        guard creation == nil, closing == nil, !store.isReadOnly, popoverWebID == nil,
              let window = settingsPresenter.owner?.activeWindow, window.isVisible,
              !window.hasMarkedInput, window.attachedSheet == nil, NSApp.modalWindow == nil,
              settingsPresenter.dismiss() else { return }
        let request = CreationRequest(kind, store: store, window: window, focus: menuFocus)
        dismissSidebar()
        closing = request
        creation = request
    }

    private func settings() {
        NSApp.sendAction(#selector(SidePadApp.showSettings), to: NSApp.delegate, from: nil)
    }

    private func websiteButton(_ item: WebItem, width: CGFloat, named: Bool) -> some View {
        let selected = !covered && store.selection == .web(item.id)
        let sleeping = !webContent.isActive(item.id)
        let height = isEdge ? RailMetrics.itemHeight : PadStyle.controlHeight
        let tooltip = item.name + (sleeping ? tr(" — Sleeping; click to wake")
            : selected ? tr(" — Click again for website controls") + "  ⌃⌘W" : "")
        return ZStack {
            HStack(spacing: 10) {
                FaviconView(item: item)
                    .frame(width: PadStyle.symbolColumn)
                    .overlay(alignment: .bottomTrailing) {
                        if sleeping && !named {
                            Image(systemName: "moon.fill").font(.system(size: 9))
                                .padding(2).background(PadStyle.surface, in: Circle()).offset(x: 3, y: 3)
                        }
                    }
                if named {
                    Text(verbatim: item.name).font(PadStyle.body.weight(selected ? .semibold : .regular))
                        .lineLimit(1).truncationMode(.middle)
                    Spacer(minLength: 0)
                    if selected && !sleeping { Image(systemName: "ellipsis").foregroundStyle(.secondary) }
                    if sleeping { Image(systemName: "moon.fill").font(PadStyle.metadata).foregroundStyle(.secondary) }
                }
            }
            .padding(.horizontal, named ? 10 : 0)
            .frame(width: width, height: height)
            .accessibilityHidden(true)
            WebsiteIconTarget(label: tooltip, selected: selected, tooltip: tooltip,
                leftClick: { handleWebsiteRail(item, rightClick: false) },
                rightClick: { handleWebsiteRail(item, rightClick: true) },
                pressed: { pressedSite = $0 ? item.id : nil })
                .frame(width: width, height: height)
        }
        .modifier(NavigationSurface(selected: selected, pressed: pressedSite == item.id, marker: selectionEdge))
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
            .buttonStyle(NavigationStyle()).help(tr("Hide panel")).accessibilityLabel(tr("Hide panel"))
            if store.placement != .floating {
                navigationButton(store.autoHide ? "pin.slash" : "pin.fill",
                                 store.autoHide ? tr("Keep panel open") : tr("Resume auto-hide")) { store.autoHide.toggle() }
                    .accessibilityValue(store.autoHide ? tr("Auto Hide") : tr("Pinned"))
            }
            moveRegion.frame(width: hit, height: RailMetrics.gripHeight)
                .overlay { Capsule().fill(Color.secondary.opacity(0.55)).frame(width: 18, height: 3).allowsHitTesting(false) }
                .help(tr("Drag SidePad window")).accessibilityLabel(tr("Drag SidePad window"))
            taskNavigation
            // Keep both task buttons at the same coordinates even when the
            // user scrolls to a site at the end of a long list.
            GeometryReader { space in
                let compact = space.size.height < RailMetrics.footerThreshold
                VStack(spacing: RailMetrics.itemSpacing) {
                    navigation(scrollActions: compact)
                    if !compact { bottomActions }
                }
            }
        }
        .padding(.vertical, RailMetrics.verticalPadding)
        .frame(width: RailMetrics.width(store.railWidthPreference))
        .frame(maxHeight: .infinity)
        .background(Color.primary.opacity(0.035))
        .overlay(alignment: leadingRail ? .trailing : .leading) {
            Rectangle().fill(PadStyle.separator).frame(width: PadStyle.outline)
        }
        .zIndex(1)
    }

    private func select(_ selection: WorkspaceSelection) {
        if covered && !settingsPresenter.dismiss() { return }
        if store.navigate(to: selection, composing: composing()) { dismissSidebar() }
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
            popoverLevel = .directSettings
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
                showBack: popoverLevel == .settings,
                onBack: { popoverLevel = .controls },
                onClose: { popoverWebID = nil },
                onDelete: {
                    if store.deleteWebsite(item.id) {
                        popoverWebID = nil
                    }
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

    func unsavedText(in store: WorkspaceStore) -> String {
        let titles = store.tasks.compactMap { store.titleDrafts[$0.id] }
        let additions = planned.keys.sorted().compactMap { planned[$0] } + [inbox]
        return (titles + additions).filter { !$0.isEmpty }.joined(separator: "\n")
    }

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
        guard fieldEditor()?.hasMarkedText() != true else { return }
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
        HStack(spacing: TaskLayout.columnSpacing) {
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
                .frame(maxWidth: .infinity, alignment: .leading)
            if !input.wrappedValue.isEmpty {
                Button(action: submit) { Image(systemName: "arrow.up.circle.fill").padIcon(tr("Save item")) }
                    .buttonStyle(PadRowStyle()).foregroundStyle(Color.accentColor)
            } else {
                Color.clear.frame(width: TaskLayout.actionColumnWidth, height: PadStyle.iconTarget)
            }
        }
        .font(PadStyle.body)
        .background(hovered ? PadStyle.hover : Color.clear, in: PadStyle.shape)
        .overlay { TaskLayout.focusRing(focused) }
        .contentShape(Rectangle()).onTapGesture { focused = true }.onHover { hovered = $0 }
        .padding(.vertical, TaskLayout.rowPadding)
    }
}

struct TaskRow: View {
    let task: TaskItem
    // The containing list observes changes and supplies a new task value.
    // A row should not rebuild its menus for each panel resize or slider tick.
    let store: WorkspaceStore
    var addSubtask: (() -> Void)? = nil
    var editDetails: (() -> Void)? = nil
    var openHistory: (() -> Void)? = nil
    @EnvironmentObject private var coordinator: ThreadsCoordinator
    @State private var scheduling = false
    @State private var filing = false
    @Environment(\.workspaceComposing) private var composing
    @State private var editPage: WorkspaceSelection?
    @State private var title: String?
    @FocusState private var titleFocused: Bool

    private var editing: Bool { title != nil || store.titleDrafts[task.id] != nil }

    private var titleInput: Binding<String> {
        Binding(get: { title ?? store.titleDrafts[task.id] ?? task.title }, set: { newValue in
            title = newValue
            store.titleDrafts[task.id] = newValue
        })
    }

    var body: some View {
        HStack(spacing: TaskLayout.columnSpacing) {
            if task.isAction {
                Button { store.toggleCompleted(task.id) } label: {
                    Image(systemName: task.isCompleted ? "checkmark.circle.fill" : "circle")
                        .font(.system(size: 16))
                        .foregroundStyle(task.isCompleted ? Color.secondary : Color.accentColor)
                        .frame(width: TaskLayout.iconColumnWidth, height: PadStyle.controlHeight)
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
                titleContent
            } else if task.isCompleted {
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
            Menu {
                taskActions
            } label: {
                Image(systemName: "ellipsis")
                    .frame(width: TaskLayout.actionColumnWidth, height: PadStyle.iconTarget)
                    .contentShape(Rectangle())
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .frame(width: TaskLayout.actionColumnWidth, height: PadStyle.iconTarget)
            .help(task.isAction ? tr("Task actions") : tr("Item actions"))
            .accessibilityLabel(tr("Actions for {0}", task.title))
        }
        .overlay { TaskLayout.focusRing(titleFocused) }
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
        Button(task.scheduled == store.today ? tr("Remove from Today") : tr("Move to Today")) {
            store.setToday(task.id, task.scheduled != store.today)
        }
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
    private func beginEditing() {
        if editing { titleFocused = true; return }
        title = task.title
        editPage = store.selection
    }
    private func activateTitle() {
        if let openHistory { openHistory() }
        else { beginEditing() }
    }
    // Only the title changes control when editing. Keep the same proposed
    // width, minimum hit height and secondary lines in both states.
    private var titleContent: some View {
        VStack(alignment: .leading, spacing: 2) {
            if editing {
                TextField(task.isAction ? tr("Task title") : tr("Text"), text: titleInput, axis: .vertical)
                    .lineLimit(1...8).textFieldStyle(.plain)
                    .focused($titleFocused)
                    .onSubmit { finishEditing() }
                    .onExitCommand { endEditing() }
                    .onChange(of: titleFocused) { _, focused in if !focused { finishEditing() } }
                    .onAppear {
                        // Only an explicit Edit action requests the keyboard.
                        if editPage != nil { titleFocused = true }
                        editPage = store.selection
                    }
            } else {
                Text(verbatim: task.title)
                    .strikethrough(task.isCompleted)
                    .foregroundStyle(task.isCompleted ? .secondary : .primary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if store.selection != .today, let date = task.scheduled, date != store.today {
                Text(tr("Planned {0}", date.localNoon.display(time: .omitted)))
                    .font(PadStyle.secondary).monospacedDigit().foregroundStyle(.secondary)
            }
            if task.isAction, let due = task.dueDate {
                Text(tr("Due {0}", due.display(time: .omitted)))
                    .font(PadStyle.secondary).monospacedDigit().foregroundStyle(.secondary)
            }
        }
        .font(PadStyle.body)
        .frame(maxWidth: .infinity, minHeight: PadStyle.controlHeight, alignment: .leading)
    }
    private var titleView: some View {
        Button(action: activateTitle) {
            titleContent.contentShape(Rectangle())
        }
        .buttonStyle(PadRowStyle())
        .accessibilityLabel(openHistory == nil ? tr("Edit {0}", task.title) : tr("Progress for {0}", task.title))
        .help(openHistory == nil ? tr("Edit task") : tr("View progress history; use Edit in the task menu to rename"))
    }
    private func finishEditing() {
        guard editing, editPage == store.selection, !composing() else { return }
        let value = titleInput.wrappedValue
        guard value == task.title || store.updateTask(task.id, title: value) else { return }
        endEditing()
    }

    private func endEditing() {
        store.titleDrafts[task.id] = nil
        title = nil
        editPage = nil
        titleFocused = false
    }
}

/// One destination owns the highlight, insertion line and move result.
/// Exiting an old row must not clear the next row's feedback.
private struct TaskDrop: DropDelegate {
    let store: WorkspaceStore
    let toToday: Bool
    let targetID: UUID?

    func validateDrop(info: DropInfo) -> Bool {
        guard let id = store.draggedTaskID else { return false }
        return store.canPlaceTask(id, inToday: toToday, relativeTo: targetID)
    }

    func dropEntered(info: DropInfo) {
        guard validateDrop(info: info) else { return }
        store.hoveredTaskSection = toToday
        store.hoveredTaskID = targetID
    }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        DropProposal(operation: validateDrop(info: info) ? .move : .forbidden)
    }

    func dropExited(info: DropInfo) {
        guard store.hoveredTaskSection == toToday, store.hoveredTaskID == targetID else { return }
        store.hoveredTaskSection = nil
        store.hoveredTaskID = nil
    }

    func performDrop(info: DropInfo) -> Bool {
        guard let id = store.draggedTaskID else { return false }
        return withAnimation(PadMotion.selection.animation(reduced: NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)) {
            store.placeTask(id, inToday: toToday, relativeTo: targetID)
        }
    }
}

private struct TaskDropTarget: ViewModifier {
    @ObservedObject var store: WorkspaceStore
    let toToday: Bool
    let targetID: UUID
    private var targeted: Bool {
        store.draggedTaskID != nil && store.hoveredTaskSection == toToday && store.hoveredTaskID == targetID
    }

    func body(content: Content) -> some View {
        content
            .background(targeted ? Color.accentColor.opacity(0.09) : Color.clear, in: RoundedRectangle(cornerRadius: 8))
            .overlay(alignment: insertionAfterTarget ? .bottom : .top) {
                if targeted {
                    RoundedRectangle(cornerRadius: 2).fill(Color.accentColor)
                        .frame(height: 3).padding(.horizontal, 8).allowsHitTesting(false)
                }
            }
            .onDrop(of: [TaskDragView.markerType], delegate: TaskDrop(store: store, toToday: toToday, targetID: targetID))
    }

    private var insertionAfterTarget: Bool {
        guard targeted, let dragged = store.draggedTaskID else { return false }
        let section = toToday ? store.todayTasks : store.inboxTasks
        guard let from = section.firstIndex(where: { $0.id == dragged }),
              let to = section.firstIndex(where: { $0.id == targetID }) else { return false }
        return from < to
    }
}

/// Both task lists route history to the owning workspace's sheet. Compare
/// the row's inputs, including the clock and language, not that closure's
/// identity. Project detail uses TaskRow directly with its own editor actions.
private struct ListedTask: View, Equatable {
    let task: TaskItem
    let today: PlanDay
    let page: WorkspaceSelection
    let language: AppLanguage
    let store: WorkspaceStore
    let openHistory: (UUID) -> Void

    nonisolated static func == (a: Self, b: Self) -> Bool {
        a.store === b.store && a.today == b.today && a.page == b.page && a.language == b.language
            && a.task == b.task
    }

    var body: some View {
        TaskRow(task: task, store: store, openHistory: { openHistory(task.id) })
    }
}

private struct TaskSection: View {
    let title: String
    let tasks: [TaskItem]
    @ObservedObject var store: WorkspaceStore
    var showHeader = true
    var dropToToday: Bool? = nil
    let openTaskHistory: (UUID) -> Void
    var completed = false
    var reading: TaskReadingPosition?
    private var expanded: Bool { reading?.completedExpanded == true }
    @State private var confirmingClear = false
    private var heading: some View {
        Text(title)
            .font(PadStyle.heading)
            .accessibilityAddTraits(.isHeader)
            .padding(.leading, TaskLayout.titleInset)
            .overlay(alignment: .leading) {
                if completed {
                    Image(systemName: expanded ? "chevron.down" : "chevron.right")
                        .font(PadStyle.metadata.weight(.semibold)).foregroundStyle(.secondary)
                        .frame(width: TaskLayout.iconColumnWidth).accessibilityHidden(true)
                }
            }
    }
    private var rows: some View {
        ForEach(tasks) { task in
            ListedTask(task: task, today: store.today, page: store.selection,
                       language: Localization.shared.resolved, store: store, openHistory: openTaskHistory)
                .equatable()
                // The two-point gap belongs to the following destination only.
                // Keep text fields and the title drag surface at their original sizes.
                .padding(.top, task.id == tasks.first?.id ? 0 : TaskLayout.rowSpacing)
                .modifier(TaskDragAndDrop(store: store, task: task, toToday: dropToToday))
        }
    }

    private var highlighted: Bool {
        store.draggedTaskID != nil && dropToToday != nil && store.hoveredTaskSection == dropToToday
    }

    @ViewBuilder var body: some View {
        if let dropToToday {
            section.onDrop(of: [TaskDragView.markerType],
                           delegate: TaskDrop(store: store, toToday: dropToToday, targetID: nil))
        } else { section }
    }

    private var section: some View {
        VStack(alignment: .leading, spacing: TaskLayout.rowSpacing) {
            if showHeader {
                HStack(alignment: .firstTextBaseline, spacing: TaskLayout.columnSpacing) {
                    if completed {
                        Button { reading?.completedExpanded.toggle() } label: {
                            heading.frame(minHeight: PadStyle.iconTarget).contentShape(Rectangle())
                        }
                        .buttonStyle(PadRowStyle())
                        .accessibilityValue(expanded ? tr("Expanded") : tr("Collapsed"))
                    } else { heading }
                    Spacer(minLength: 0)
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
                    Text(tasks.count, format: .number)
                        .font(PadStyle.secondary).monospacedDigit().foregroundStyle(.secondary)
                        .fixedSize()
                        .padding(.trailing, PadStyle.rowInset)
                        .frame(minWidth: TaskLayout.actionColumnWidth, alignment: .trailing)
                }
                .frame(minHeight: PadStyle.iconTarget)
            }
            if !completed || expanded {
                if tasks.count > 40 {
                    LazyVStack(alignment: .leading, spacing: 0) { rows }
                } else if !tasks.isEmpty { VStack(alignment: .leading, spacing: 0) { rows } }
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
        .padding(.vertical, 3)
        .background(highlighted ? PadStyle.selection : Color.clear, in: PadStyle.shape)
        .contentShape(Rectangle())
    }
}

private struct TaskDragAndDrop: ViewModifier {
    let store: WorkspaceStore
    let task: TaskItem
    let toToday: Bool?

    @ViewBuilder func body(content: Content) -> some View {
        if let toToday, !task.isCompleted {
            content
                .modifier(TaskDropTarget(store: store, toToday: toToday, targetID: task.id))
        } else { content }
    }
}

@MainActor @Observable
final class TaskReadingPosition {
    @ObservationIgnored var offsets: [WorkspaceSelection: CGFloat] = [:]
    var completedExpanded = false
    var expandedDay: PlanDay?
}

private struct RememberScroll: ViewModifier {
    let reading: TaskReadingPosition
    let page: WorkspaceSelection
    @State private var position: ScrollPosition

    init(reading: TaskReadingPosition, page: WorkspaceSelection) {
        self.reading = reading
        self.page = page
        _position = State(initialValue: ScrollPosition(y: reading.offsets[page] ?? 0))
    }

    func body(content: Content) -> some View {
        content
            .scrollPosition($position)
            .onScrollGeometryChange(for: CGFloat.self) { geometry in
                max(0, min(geometry.contentOffset.y, geometry.contentSize.height - geometry.containerSize.height))
            } action: { _, y in reading.offsets[page] = y }
    }
}

struct TodayView: View {
    @Environment(\.workspaceComposing) private var composing
    let scope: TaskScope
    private var revealCompleted: Bool { reading.expandedDay == store.displayedDay }
    @ObservedObject var store: WorkspaceStore
    let reading: TaskReadingPosition
    let openTaskHistory: (UUID) -> Void
    @Environment(\.workspaceMode) private var mode
    @State private var taskHeight: CGFloat = 0

    var body: some View {
        let day = store.displayedDay
        let library = store.documents
        let doc = library.document(.day(day))
        let current = day == store.today
        let minimumNotesHeight: CGFloat = mode == .edge && doc.saveError == nil && !doc.needsReview ? 156 : 212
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
                        TaskSection(title: tr("Today"), tasks: scope.visible(showCompleted: store.showCompletedToday || revealCompleted), store: store,
                                    showHeader: false, dropToToday: current ? true : nil, openTaskHistory: openTaskHistory)
                        if !current {
                            TaskEntryView(title: tr("Add to this day"), toToday: true, store: store, day: day)
                        }
                        if !store.showCompletedToday && scope.completed > 0 {
                            Button(revealCompleted ? tr("Hide completed") : tr("View completed ({0})", scope.completed)) {
                                reading.expandedDay = revealCompleted ? nil : day
                            }.buttonStyle(.link).font(PadStyle.secondary).padding(.horizontal, PadStyle.rowInset)
                        }
                        PlanMoves(entries: store.dayPlan.moves)
                        if split { allTasks }
                    }
                    .frame(width: split ? min(450, max(268, width * 0.42)) : nil, alignment: .leading)
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { taskHeight = $0 }
                    NotebookPane(library: library, doc: doc, title: tr("Notes")) { focused in
                        if focused { store.editingDay = day }
                        else if store.editingDay == day { store.editingDay = nil }
                    }.id(day)
                    .frame(height: max(minimumNotesHeight, viewport.size.height - (split ? 24 : taskHeight + 76)))
                    if !split { allTasks }
                }
                .frame(maxWidth: split ? 1240 : TaskLayout.readable, alignment: .leading)
                .padding(.horizontal, gutter).padding(.vertical, HeaderMetrics.listTop)
                .frame(maxWidth: .infinity)
            }
            .modifier(RememberScroll(reading: reading, page: .today))
        }
        .onChange(of: day) { reading.expandedDay = nil }
        .onChange(of: store.showCompletedToday) { reading.expandedDay = nil }
    }

    private var allTasks: some View {
        Button { store.navigate(to: .tasks, composing: composing()) } label: {
            HStack {
                Text(tr("All Tasks"))
                Spacer()
                Image(systemName: "chevron.right")
            }
            .padding(.horizontal, 6).frame(minHeight: 34)
        }.buttonStyle(PadRowStyle()).foregroundStyle(.secondary)
    }

}

struct TasksView: View {
    let scope: TaskScope
    @ObservedObject var store: WorkspaceStore
    let reading: TaskReadingPosition
    let inboxRequest: Int
    let openTaskHistory: (UUID) -> Void
    @Environment(\.workspaceMode) private var mode

    var body: some View {
        GeometryReader { proxy in
            ScrollViewReader { reader in
                ScrollView {
                    VStack(alignment: .leading, spacing: TaskLayout.sectionSpacing) {
                        TaskSection(title: tr("Today"), tasks: store.todayTasks, store: store,
                                    dropToToday: true, openTaskHistory: openTaskHistory)
                        TaskSection(title: tr("Inbox"), tasks: store.inboxTasks, store: store, dropToToday: false,
                                    openTaskHistory: openTaskHistory)
                            .id("inbox")
                        if !store.otherPlans.isEmpty {
                            TaskSection(title: tr("Other dates"), tasks: store.otherPlans, store: store,
                                        openTaskHistory: openTaskHistory)
                        }
                        if !store.retainedNotes.isEmpty {
                            TaskSection(title: tr("Notes"), tasks: store.retainedNotes, store: store,
                                        openTaskHistory: openTaskHistory)
                        }
                        if scope.completed > 0 {
                            TaskSection(title: tr("Completed"), tasks: store.completedTasks, store: store,
                                        openTaskHistory: openTaskHistory, completed: true, reading: reading)
                        }
                    }
                    .frame(maxWidth: TaskLayout.readable, alignment: .leading)
                    .padding(.horizontal, TaskLayout.inset(proxy.size.width))
                    .padding(.top, mode == .edge ? 0 : HeaderMetrics.listTop)
                    .padding(.bottom, HeaderMetrics.listTop)
                    .frame(maxWidth: .infinity)
                }
                .modifier(RememberScroll(reading: reading, page: .tasks))
                .onChange(of: inboxRequest) { reader.scrollTo("inbox", anchor: .top) }
            }
        }
    }
}

private struct WebsiteProgressLine: View {
    @ObservedObject var progress: WebLoadProgress
    @State private var visible = false

    var body: some View {
        GeometryReader { proxy in
            Rectangle().fill(Color.accentColor)
                .frame(width: proxy.size.width * min(1, max(0, progress.fraction)))
                .opacity(visible ? 1 : 0)
        }
        .frame(height: 2)
        .allowsHitTesting(false)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(tr("Loading website"))
        .accessibilityValue(Text(progress.fraction, format: .percent.precision(.fractionLength(0))))
        .task(id: progress.generation) {
            visible = false
            do { try await Task.sleep(for: .milliseconds(130)) } catch { return }
            visible = true
        }
    }
}

struct WebWorkspaceView: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let item: WebItem
    @ObservedObject var webContent: WebContent

    var body: some View {
        VStack(spacing: 0) {
            if let webView = webContent.webView, webContent.activeID == item.id {
                WebContainer(webView: webView)
                    .id(ObjectIdentifier(webView))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .overlay {
                        ZStack {
                            if webContent.isAwaitingFirstCommit {
                                PadStyle.surface.overlay {
                                    HStack(spacing: PadStyle.rowInset) {
                                        ProgressView().controlSize(.small)
                                        Text(tr("Opening {0}…", item.name))
                                            .font(PadStyle.secondary).foregroundStyle(.secondary).lineLimit(1)
                                    }
                                    .padding(.horizontal, PadStyle.gutter)
                                }
                                .transition(.asymmetric(insertion: .identity, removal: .opacity))
                            }
                        }
                        .animation(reduceMotion ? nil : .easeOut(duration: 0.09), value: webContent.isAwaitingFirstCommit)
                        .allowsHitTesting(webContent.isAwaitingFirstCommit)
                    }
                    .overlay(alignment: .top) {
                        if webContent.isLoading {
                            WebsiteProgressLine(progress: webContent.progress)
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
                    Text(item.url.host ?? item.url.absoluteString).font(PadStyle.secondary).foregroundStyle(.secondary)
                }
                Spacer()
            }
            HStack(spacing: 10) {
                control("chevron.left", tr("Back"), enabled: webContent.canGoBack) { webContent.goBack() }
                control("chevron.right", tr("Forward"), enabled: webContent.canGoForward) { webContent.goForward() }
                control("house", tr("Home"), enabled: webContent.webView != nil) { webContent.load(item.url) }
                if webContent.isLoading {
                    control("xmark", tr("Stop Loading")) { webContent.stop() }
                } else {
                    control("arrow.clockwise", tr("Reload"), enabled: webContent.webView != nil) { webContent.reload() }
                }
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
        Button {
            guard webContent.controls(item) else { return }
            action()
        } label: { Image(systemName: symbol).padIcon(label) }
            .buttonStyle(PadRowStyle()).disabled(!enabled || !webContent.controls(item))
            .help(label).accessibilityLabel(label)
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
    @State private var draft = WebsiteDraft()
    @State private var error: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if showBack {
                Button(action: onBack) { Label(tr("Website Settings"), systemImage: "chevron.left") }
                    .buttonStyle(.plain).font(.headline)
            } else { Text(tr("Website Settings")).font(.headline) }
            WebsiteFields(draft: $draft, error: $error, editable: item.id != WebItem.chatGPTID)
                .onSubmit(save)
            Toggle(tr("Auto Sleep When Inactive"), isOn: Binding(
                get: { store.webItem(id: item.id)?.autoSleepWhenInactive ?? false },
                set: { store.setAutoSleep(item.id, enabled: $0) }))
            .toggleStyle(.switch)
            .controlSize(.small)
            if item.id != WebItem.chatGPTID {
                HStack {
                    Button(tr("Remove Website"), role: .destructive, action: onDelete)
                    Spacer()
                    Button(tr("Save"), action: save)
                        .disabled(draft.item == nil || store.isReadOnly)
                        .keyboardShortcut(.defaultAction)
                }
            }
        }
        .padding(PadStyle.gutter)
        .frame(width: 290)
        .onExitCommand {
            guard NSApp.keyWindow?.hasMarkedInput != true else { return }
            if showBack { onBack() } else { onClose() }
        }
        .onAppear { draft = WebsiteDraft(name: item.name, address: item.url.absoluteString) }
    }

    private func save() {
        guard item.id != WebItem.chatGPTID, !store.isReadOnly, draft.item != nil,
              NSApp.keyWindow?.hasMarkedInput != true else { return }
        if let message = store.updateWebsite(item.id, name: draft.name, urlText: draft.address) { error = message }
        else { onClose() }
    }
}
