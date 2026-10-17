import AppKit
import Testing
@testable import SidePad

// Share the serialized suite because these checks also construct AppKit panels.
extension SidePadTests {
    @Test func passiveInteractionCannotBeginEditing() {
        let interaction = PanelInteraction()
        let editor = UUID()
        #expect(interaction.mode == .passive)
        #expect(!interaction.preventsAutoHide)

        interaction.beginEditing(editor)
        #expect(interaction.mode == .passive)
        #expect(!interaction.preventsAutoHide)

        interaction.setKeyboardFocus(true)
        #expect(interaction.mode == .active)
        #expect(!interaction.preventsAutoHide)
        interaction.beginEditing(editor)
        interaction.beginEditing(editor)
        interaction.setKeyboardFocus(true)
        #expect(interaction.mode == .editing)
        #expect(interaction.preventsAutoHide)
        interaction.endEditing(editor)
        #expect(interaction.mode == .active)
        #expect(!interaction.preventsAutoHide)
    }

    @Test func staleEditorBlurCannotEndTheNewEditor() {
        let interaction = PanelInteraction()
        let first = UUID()
        let second = UUID()
        interaction.setKeyboardFocus(true)
        interaction.beginEditing(first)
        interaction.beginEditing(second)

        interaction.endEditing(first)
        #expect(interaction.mode == .editing)
        #expect(interaction.preventsAutoHide)
        interaction.endEditing(second)
        #expect(interaction.mode == .active)
        #expect(!interaction.preventsAutoHide)
    }

    @Test func losingKeyboardFocusClearsEditorsWithoutReactivation() {
        let interaction = PanelInteraction()
        let oldEditor = UUID()
        interaction.setKeyboardFocus(true)
        interaction.beginEditing(oldEditor)
        interaction.setKeyboardFocus(false)
        #expect(interaction.mode == .passive)
        #expect(!interaction.preventsAutoHide)

        interaction.endEditing(oldEditor)
        interaction.beginEditing(oldEditor)
        #expect(interaction.mode == .passive)
        interaction.setKeyboardFocus(true)
        #expect(interaction.mode == .active)
        #expect(!interaction.preventsAutoHide)

        let newEditor = UUID()
        interaction.beginEditing(newEditor)
        interaction.endEditing(oldEditor)
        #expect(interaction.mode == .editing)
        interaction.endEditing(newEditor)
        #expect(interaction.mode == .active)
    }

    @Test func overlappingPresentationHoldsReleaseIndependently() {
        let interaction = PanelInteraction()
        interaction.setHold(.menu, true)
        interaction.setHold(.menu, true)
        interaction.setHold(.popover, true)
        interaction.setHold(.sheet, true)
        #expect(interaction.mode == .passive)
        #expect(interaction.preventsAutoHide)

        interaction.setHold(.menu, false)
        #expect(interaction.preventsAutoHide)
        interaction.setHold(.popover, false)
        #expect(interaction.preventsAutoHide)
        interaction.setHold(.sheet, false)
        #expect(!interaction.preventsAutoHide)
        interaction.setHold(.menu, false)
        #expect(!interaction.preventsAutoHide)
    }

    @Test func editingAndPresentationHoldsDoNotReleaseEachOther() {
        let interaction = PanelInteraction()
        let editor = UUID()
        interaction.setKeyboardFocus(true)
        interaction.beginEditing(editor)
        interaction.setHold(.popover, true)
        interaction.setHold(.popover, false)
        #expect(interaction.mode == .editing)
        #expect(interaction.preventsAutoHide)

        interaction.setHold(.sheet, true)
        interaction.setKeyboardFocus(false)
        #expect(interaction.mode == .passive)
        #expect(interaction.preventsAutoHide)
        interaction.endEditing(editor)
        #expect(interaction.preventsAutoHide)
        interaction.setHold(.sheet, false)
        #expect(!interaction.preventsAutoHide)
    }

    @Test func nativeAndSwiftUIEditorsReleaseTheirOwnOwnership() {
        let interaction = PanelInteraction()
        interaction.setNativeEditing(true)
        #expect(interaction.mode == .passive)
        interaction.setKeyboardFocus(true)
        #expect(interaction.mode == .active)

        interaction.setNativeEditing(true)
        #expect(interaction.mode == .editing)
        let editor = UUID()
        interaction.beginEditing(editor)
        interaction.setNativeEditing(false)
        #expect(interaction.mode == .editing)
        interaction.endEditing(editor)
        #expect(interaction.mode == .active)

        interaction.setNativeEditing(true)
        interaction.setKeyboardFocus(false)
        interaction.setKeyboardFocus(true)
        #expect(interaction.mode == .active)
        #expect(!interaction.preventsAutoHide)
    }

    @Test func taskClickRequiresACompletePointerSequence() {
        var gesture = TaskClickGesture()
        let strayUp = gesture.mouseUp()
        let strayDrag = gesture.mouseDragged(to: CGPoint(x: 20, y: 20))
        #expect(!strayUp)
        #expect(!strayDrag)

        gesture.mouseDown(at: CGPoint(x: 10, y: 20))
        let smallMotion = gesture.mouseDragged(to: CGPoint(x: 12, y: 22))
        let click = gesture.mouseUp()
        let duplicateUp = gesture.mouseUp()
        #expect(!smallMotion)
        #expect(click)
        #expect(!duplicateUp)
    }

    @Test func taskDragStartsOnceAtFourPointsAndNeverBecomesAClick() {
        let directions = [CGPoint(x: 4, y: 0), CGPoint(x: -4, y: 0),
                          CGPoint(x: 0, y: 4), CGPoint(x: 0, y: -4),
                          CGPoint(x: 3, y: 3)]
        for end in directions {
            var gesture = TaskClickGesture()
            gesture.mouseDown(at: .zero)
            let belowThreshold = gesture.mouseDragged(to: CGPoint(x: 3.99, y: 0))
            let dragBegan = gesture.mouseDragged(to: end)
            let continued = gesture.mouseDragged(to: CGPoint(x: 10, y: 10))
            let returnedToStart = gesture.mouseDragged(to: .zero)
            let click = gesture.mouseUp()
            #expect(!belowThreshold)
            #expect(dragBegan)
            #expect(!continued)
            #expect(!returnedToStart)
            #expect(!click)
        }
    }

    @Test func cancellingTaskGestureDiscardsPendingClickAndDrag() {
        var gesture = TaskClickGesture()
        gesture.mouseDown(at: .zero)
        gesture.cancel()
        let cancelledClick = gesture.mouseUp()
        #expect(!cancelledClick)

        gesture.mouseDown(at: .zero)
        let dragBegan = gesture.mouseDragged(to: CGPoint(x: 4, y: 0))
        #expect(dragBegan)
        gesture.cancel()
        let cancelledDrag = gesture.mouseDragged(to: CGPoint(x: 30, y: 0))
        let cancelledUp = gesture.mouseUp()
        #expect(!cancelledDrag)
        #expect(!cancelledUp)

        gesture.mouseDown(at: CGPoint(x: 20, y: 30))
        let newClick = gesture.mouseUp()
        #expect(newClick)
    }

    @Test func edgeRevealRequiresContinuousDwellAndResetsOnExit() {
        var delay = EdgeRevealDelay()
        #expect(EdgeRevealDelay.dwell == 0.30)
        let outside = delay.shouldReveal(hovering: false, now: 0)
        let entered = delay.shouldReveal(hovering: true, now: 0)
        let tooEarly = delay.shouldReveal(hovering: true, now: 0.299)
        let ready = delay.shouldReveal(hovering: true, now: 0.30)
        #expect(!outside)
        #expect(!entered)
        #expect(!tooEarly)
        #expect(ready)

        let exited = delay.shouldReveal(hovering: false, now: 0.31)
        let reentered = delay.shouldReveal(hovering: true, now: 10)
        let interrupted = delay.shouldReveal(hovering: false, now: 10.2)
        let enteredAgain = delay.shouldReveal(hovering: true, now: 100)
        let restartedTooEarly = delay.shouldReveal(hovering: true, now: 100.2)
        let restartedReady = delay.shouldReveal(hovering: true, now: 100.31)
        #expect(!exited)
        #expect(!reentered)
        #expect(!interrupted)
        #expect(!enteredAgain)
        #expect(!restartedTooEarly)
        #expect(restartedReady)
    }

    @Test func edgeHandleStaysAnchoredAndClampedAtBothEdges() {
        let usable = NSRect(x: -1440, y: 40, width: 1380, height: 800)
        for edge in DockEdge.allCases {
            for peek in [false, true] {
                let centered = WindowGeometry.edgeHandleFrame(usable: usable, edge: edge,
                                                              anchorY: nil, peek: peek)
                #expect(centered.width == (peek ? 24 : 20))
                #expect(centered.height == (peek ? 72 : 64))
                #expect(abs(centered.midY - usable.midY) < 1)
                for anchor: CGFloat in [-10000, usable.minY, usable.midY, usable.maxY, 10000] {
                    let frame = WindowGeometry.edgeHandleFrame(usable: usable, edge: edge,
                                                               anchorY: anchor, peek: peek)
                    #expect(usable.contains(frame))
                    #expect(frame.size == centered.size)
                    #expect(edge == .left ? frame.minX == usable.minX : frame.maxX == usable.maxX)
                    if anchor == usable.midY { #expect(abs(frame.midY - anchor) < 1) }
                }
            }
        }
    }

    @Test func edgeHandleFitsAUsableAreaSmallerThanItsPreferredSize() {
        let usable = NSRect(x: 100, y: -40, width: 12, height: 40)
        for edge in DockEdge.allCases {
            for peek in [false, true] {
                let frame = WindowGeometry.edgeHandleFrame(usable: usable, edge: edge,
                                                           anchorY: 1000, peek: peek)
                #expect(frame == usable)
            }
        }
    }

    @Test func completionButtonSupportsFirstMouseAndDispatchesOnce() {
        _ = NSApplication.shared
        let button = CompletionButton(frame: .zero)
        let recorder = CompletionActionRecorder()
        button.toggle = { recorder.record(nil) }
        #expect(button.acceptsFirstMouse(for: nil))
        #expect(!button.needsPanelToBecomeKey)

        // Checks native eligibility and action dispatch, not physical first-click focus delivery.
        button.performClick(nil)
        #expect(recorder.count == 1)
        button.performClick(nil)
        #expect(recorder.count == 2)
    }

    @Test func controllerHoldsAutoHideForTaskDragEditingAndMenus() {
        _ = NSApplication.shared
        let name = UUID().uuidString
        let defaults = UserDefaults(suiteName: name)!
        defer { defaults.removePersistentDomain(forName: name) }
        let store = WorkspaceStore(defaults: defaults)
        let controller = PanelController(loadPage: false, store: store)
        defer { controller.panel.orderOut(nil) }
        #expect(controller.panel.styleMask.contains(.nonactivatingPanel))
        #expect(controller.panel.becomesKeyOnlyIfNeeded)
        #expect(!controller.panel.canBecomeMain)
        #expect(!controller.panelInteractionActive)

        store.draggedTaskID = UUID()
        #expect(controller.panelInteractionActive)
        controller.setActionMenuPresented(true)
        store.draggedTaskID = nil
        #expect(controller.panelInteractionActive)
        controller.setActionMenuPresented(false)
        #expect(!controller.panelInteractionActive)

        controller.interaction.setKeyboardFocus(true)
        let editor = UUID()
        controller.interaction.beginEditing(editor)
        #expect(controller.panelInteractionActive)
        controller.interaction.setHold(.popover, true)
        controller.interaction.endEditing(editor)
        #expect(controller.panelInteractionActive)
        controller.interaction.setHold(.popover, false)
        #expect(!controller.panelInteractionActive)
        #expect(store.autoHide)
        #expect(store.placement == .docked(edge: .right))
    }

    @Test func interactionAndHoverDoNotWriteWorkspaceSnapshot() throws {
        _ = NSApplication.shared
        let name = UUID().uuidString
        let defaults = UserDefaults(suiteName: name)!
        defer { defaults.removePersistentDomain(forName: name) }
        let store = WorkspaceStore(defaults: defaults)
        store.addTask("Preserved task", toToday: false)
        store.setSize(CGSize(width: 420, height: 510), for: .tasks)
        store.setSize(CGSize(width: 530, height: 710), for: .web)
        store.setSize(CGSize(width: 350, height: 280), for: .today)
        let controller = PanelController(loadPage: false, store: store)
        defer { controller.panel.orderOut(nil) }
        let before = try #require(defaults.data(forKey: "SidePad.workspace.v4"))

        controller.interaction.setKeyboardFocus(true)
        let editor = UUID()
        controller.interaction.beginEditing(editor)
        controller.interaction.setHold(.sheet, true)
        controller.interaction.setKeyboardFocus(false)
        controller.interaction.endEditing(editor)
        controller.interaction.setHold(.sheet, false)
        store.draggedTaskID = store.tasks[0].id
        store.hoveredTaskSection = true
        store.hoveredTaskID = store.tasks[0].id
        store.draggedTaskID = nil
        store.hoveredTaskSection = nil
        store.hoveredTaskID = nil

        #expect(defaults.data(forKey: "SidePad.workspace.v4") == before)
        let restored = WorkspaceStore(defaults: defaults)
        #expect(restored.tasks == store.tasks)
        #expect(restored.todayWidth == 350)
        #expect(restored.tasksSize == CGSize(width: 420, height: 510))
        #expect(restored.webSize == CGSize(width: 530, height: 710))
        #expect(restored.draggedTaskID == nil)
        #expect(restored.hoveredTaskSection == nil)
        #expect(restored.hoveredTaskID == nil)
        #expect(PanelInteraction().mode == .passive)
    }

    @Test func taskEntryDraftsSurviveWorkspaceSwitchesIndependently() {
        let name = UUID().uuidString
        let defaults = UserDefaults(suiteName: name)!
        defer { defaults.removePersistentDomain(forName: name) }
        let store = WorkspaceStore(defaults: defaults)
        store.todayEntryDraft = "Continue today's unfinished draft"
        store.inboxEntryDraft = "Inbox capture in progress"

        for selection: WorkspaceSelection in [.tasks, .web(UUID()), .today, .tasks, .today] {
            store.selection = selection
            #expect(store.todayEntryDraft == "Continue today's unfinished draft")
            #expect(store.inboxEntryDraft == "Inbox capture in progress")
            #expect(store.tasks.isEmpty)
        }

        store.todayEntryDraft = ""
        store.selection = .tasks
        #expect(store.todayEntryDraft.isEmpty)
        #expect(store.inboxEntryDraft == "Inbox capture in progress")
        #expect(store.tasks.isEmpty)
    }
}

@MainActor
private final class CompletionActionRecorder: NSObject {
    private(set) var count = 0
    @objc func record(_ sender: Any?) { count += 1 }
}

// Keep live animation tests in the existing serialized window suite.
extension SidePadTests {
    @Test func testAnimatedHideThenFloatingRevealRestoresHost() async throws {
        _ = NSApplication.shared
        guard let screen = NSScreen.main else {
            print("WindowServer unavailable; hide-to-floating animation assertions skipped")
            return
        }
        let name = UUID().uuidString
        let defaults = UserDefaults(suiteName: name)!
        defer { defaults.removePersistentDomain(forName: name) }
        let store = WorkspaceStore(defaults: defaults)
        store.selection = .tasks
        let size = NSSize(width: min(420, screen.visibleFrame.width),
                          height: min(510, screen.visibleFrame.height))
        store.setSize(size, for: .tasks)
        let controller = PanelController(loadPage: false, store: store)
        defer { controller.panel.orderOut(nil) }
        let surface = try #require(controller.panel.contentView as? PanelSurface)
        let host = try #require(surface.workspace)
        let minimum = WindowGeometry.minimumSize(floating: true, usable: screen.visibleFrame,
                                                  presentation: .tasks)

        for finishHide in [false, true] {
            if controller.isFloating { controller.dock(to: .right, on: screen, animated: false) }
            controller.show(on: screen, animated: false)
            controller.hide(animated: true)
            #expect(controller.isAnimating || NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
            if finishHide {
                try await waitForSidePad("Animated hide reaches the collapsed handle") {
                    !controller.isAnimating && controller.edgePresentation == .collapsed
                }
            }
            controller.floatWindow(animated: false)
            try await waitForSidePad("Floating reveal restores the host after animated hide", stableFor: 0.25) {
                controller.isFloating && controller.isShown && !controller.isAnimating
                    && controller.panel.isVisible && controller.panel.frame.size == size
                    && surface.expanded && !host.isHidden && abs(host.alphaValue - 1) < 0.001
                    && surface.fixedWorkspaceSize == nil && controller.panel.contentMinSize == minimum
            }
            #expect(surface.workspace === host)
            #expect(store.tasksSize == size)
        }
        controller.hide(animated: false)
        #expect(!controller.panel.isVisible)
        controller.show(animated: false)
        #expect(host.alphaValue == 1)
        #expect(controller.panel.contentMinSize == minimum)
    }

    @Test func testRapidShowHideShowKeepsLatestFullWorkspace() async throws {
        _ = NSApplication.shared
        guard let screen = NSScreen.main else {
            print("WindowServer unavailable; latest-intent animation assertions skipped")
            return
        }
        let name = UUID().uuidString
        let defaults = UserDefaults(suiteName: name)!
        defer { defaults.removePersistentDomain(forName: name) }
        let store = WorkspaceStore(defaults: defaults)
        store.selection = .web(WebItem.chatGPTID)
        let size = NSSize(width: min(520, screen.visibleFrame.width),
                          height: min(620, screen.visibleFrame.height))
        store.setSize(size, for: .web)
        let controller = PanelController(loadPage: false, store: store)
        defer { controller.panel.orderOut(nil) }
        controller.webContent.wake(WebItem.chatGPTID, url: URL(string: "about:blank")!)
        let webView = try #require(controller.webContent.webView)
        let panel = controller.panel
        let surface = try #require(panel.contentView as? PanelSurface)
        let host = try #require(surface.workspace)

        for _ in 0..<3 {
            controller.show(on: screen, animated: true)
            controller.hide(animated: true)
            #expect(!controller.isShown)
            controller.show(on: screen, animated: true)
        }
        try await waitForSidePad("The last reveal wins over all earlier hide completions", stableFor: 0.25) {
            controller.isShown && !controller.isAnimating && panel.isVisible
                && controller.edgePresentation == .expanded && panel.frame == controller.visibleFrame
                && panel.frame.size == size && surface.fixedWorkspaceSize == nil
                && surface.expanded && !host.isHidden && abs(host.alphaValue - 1) < 0.001
        }
        surface.layoutSubtreeIfNeeded()
        #expect(controller.panel === panel)
        #expect(panel.contentView === surface)
        #expect(surface.workspace === host)
        #expect(controller.webContent.webView === webView)
        #expect(host.frame.size == surface.bounds.size)
        #expect(store.webSize == size)
    }

    @Test func testResizeAndMoveDuringRevealSettleBeforeGesture() async throws {
        _ = NSApplication.shared
        guard let screen = NSScreen.main else {
            print("WindowServer unavailable; gesture-during-animation assertions skipped")
            return
        }
        let name = UUID().uuidString
        let defaults = UserDefaults(suiteName: name)!
        defer { defaults.removePersistentDomain(forName: name) }
        let store = WorkspaceStore(defaults: defaults)
        store.selection = .tasks
        store.setSize(NSSize(width: min(420, screen.visibleFrame.width),
                             height: min(510, screen.visibleFrame.height)), for: .tasks)
        let controller = PanelController(loadPage: false, store: store)
        defer { controller.panel.orderOut(nil) }
        let surface = try #require(controller.panel.contentView as? PanelSurface)
        let host = try #require(surface.workspace)

        controller.show(on: screen, animated: true)
        #expect(controller.isAnimating || NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
        let fullFrame = controller.visibleFrame
        let resizeStart = NSPoint(x: fullFrame.minX + 4, y: fullFrame.minY + 4)
        controller.beginResize(at: resizeStart)
        #expect(!controller.isAnimating)
        #expect(controller.panel.frame == fullFrame)
        #expect(surface.fixedWorkspaceSize == nil)
        #expect(host.alphaValue == 1)
        #expect(controller.panelInteractionActive)
        controller.hide(animated: false)
        #expect(controller.isShown)
        let resizeEnd = NSPoint(x: resizeStart.x - 20, y: resizeStart.y - 20)
        controller.endResize(at: resizeEnd)
        let resized = controller.panel.frame
        try await waitForSidePad("A canceled reveal cannot overwrite the completed resize", stableFor: 0.25) {
            !controller.isAnimating && !controller.panelInteractionActive
                && controller.panel.frame == resized && controller.panel.frame == controller.visibleFrame
        }
        #expect(store.tasksSize == resized.size)

        controller.hide(animated: false)
        controller.show(on: screen, animated: true)
        let moveFrame = controller.visibleFrame
        let moveStart = NSPoint(x: moveFrame.midX, y: moveFrame.maxY - 10)
        controller.beginMove(at: moveStart)
        #expect(!controller.isAnimating)
        #expect(controller.panel.frame == moveFrame)
        #expect(surface.fixedWorkspaceSize == nil)
        #expect(host.alphaValue == 1)
        #expect(controller.isMovingWindow)
        let moveEnd = NSPoint(x: moveStart.x - 10, y: moveStart.y - 10)
        controller.move(to: moveEnd)
        #expect(controller.panel.frame.origin != moveFrame.origin)
        controller.endMove(at: moveEnd)
        try await waitForSidePad("A below-threshold move safely returns to the full docked frame", stableFor: 0.25) {
            !controller.isAnimating && !controller.isMovingWindow && controller.isShown
                && controller.panel.frame == controller.visibleFrame && controller.panel.frame.size == resized.size
                && surface.fixedWorkspaceSize == nil && abs(host.alphaValue - 1) < 0.001
        }
        #expect(store.placement == .docked(edge: .right))
        #expect(store.tasksSize == resized.size)
    }
}
