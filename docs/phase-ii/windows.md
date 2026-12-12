# Window and Edge modes

## Everyday controls

On a new installation SidePad opens a regular, resizable window. A prior SidePad workspace keeps its existing panel on the first upgrade. In **Settings → General → Window on launch**, choose **Remember last mode**, **Window** or **Edge panel**. The startup page is a separate choice.

| Action | How |
| --- | --- |
| Show or hide the sidebar | Click the sidebar button near the traffic lights or use **⌃⌘S**. When hidden, pause just inside the left edge to see it temporarily. Choose a destination, press Escape or move away to close it. The button keeps it visible. |
| Attach the workspace | Choose **Dock to Left** or **Dock to Right** near the bottom of the sidebar. The status menu offers both edges. |
| Open Settings | Press **⌘,** or choose the gear. In a window use **Back** or **⌘[**. In a panel close the separate Settings window. The same category follows mode changes. |
| Choose a language | In Settings use the language menu at the upper right. The translation mark and current value stay visible even in a narrow window. |
| Expand the panel | Click the diagonal arrows above Add and Settings. The status menu also offers Expand into Window. |
| Switch by keyboard | Use **Window → Switch Window / Edge Mode** or **⌥⌘E** when SidePad is receiving keyboard input. |
| Hide or show | Click the status item. The panel’s chevron hides it. **⌘W** closes the active window or hides the panel. **⌘0** shows the workspace. Closing the normal window keeps the session alive. |
| Reveal a hidden docked panel | Move to the selected side within the outer four screen points and the visible height. A manually hidden pinned panel comes back pinned. |
| Keep the panel open | Use the pin in the panel rail. **Keep panel above other windows** controls stacking independently. |
| Detach the compact panel | Drag the grip below the pin inward, or choose Float Panel from the status menu. The floating panel stays compact. Restore a hidden floating panel with the status item. Attach again by dragging toward either side or using Dock to Left / Right. |
| Website controls | Click the active site again, right-click it, or choose **View → Website controls** with **⌃⌘W**. Right-click a sleeping site for settings. The page begins at the top of the content area. A hidden sidebar leaves only the system control strip, which can be dragged or double-clicked. |
| Control automatic hiding | Choose After pointer leaves with a delay, or On outside click. Editing, dragging, menus, tracked website controls, attached sheets and modal dialogs suspend automatic hiding. |

The native editor, input method, menus and active dialogs handle Escape first. If an unhandled cancellation reaches the panel, it first releases a text responder or otherwise dismisses the panel. Standard Undo, Redo, Cut, Copy, Paste and Select All go through the AppKit responder chain. The baseline exposed the status item and edge activation. Neither version registers a system-wide keyboard shortcut.

## Adaptive workspace on macOS 26.0 and later

The desktop uses a 192 pt labelled sidebar or a fully hidden sidebar at every supported width. Both choices are independent of the Edge rail width. The existing desktop preference maps a previously collapsed sidebar to hidden. The temporary overlay leaves the current content width unchanged. Today puts daily tasks beside the notebook with 680 pt of usable content, then stacks them as the window narrows. Threads uses the same threshold for its project browser next to a selected project. The Tasks list and separators share a 700 pt maximum. The WebKit view can use the whole content width.

[SettingsCategoryPicker](../../Sources/SidePad/SettingsCategoryPicker.swift) uses a native single-selection control with static rounded choices. Hover changes only the background. Press and release on the same category to select it. Use Left, Right and Space with the focus ring. The same control style is used for Dock edge and Rail width. The language and other choice menus show the current value and a single chevron.

[SettingsPresenter](../../Sources/SidePad/SettingsPresenter.swift) owns one transient settings host. Opening it in a window preserves the underlying workspace selection. The covered page releases focus and stops taking input. Back restores the prior responder, including its selection when available. The same host transfers to a reusable standalone window on Edge. Closing the presentation releases its draft credentials.

## How the workspace stays intact

[PanelController](../../Sources/SidePad/PanelController.swift) owns one workspace store, Threads coordinator, view state, web container and hosted SwiftUI tree. It coordinates a reusable nonactivating NSPanel and [WorkspaceWindow](../../Sources/SidePad/WorkspaceWindow.swift), a titled NSWindow with ordinary macOS controls. Only the active container holds the hosted tree. This keeps SwiftUI state, drafts and mounted native views together. The environment value workspaceMode lets individual views adjust their layout without replacing the workspace.

The app switches between regular and accessory activation policies. Hovering at the edge orders the panel forward without activating the application. A deliberate click can give it keyboard focus. AppKit handles key-window transfer. A prior foreground application is restored only when SidePad itself still owns activation and panel focus after an interaction.

When switching, the coordinator checks the first responder for marked text. During composition it keeps the original editor in place, displays a short notice and retries after text, selection or editing notifications. A second toggle cancels the pending request. It also waits for the full-screen exit callback. While a sheet, drag, modal dialog or active resize owns the interaction, finish that interaction before switching.

The transfer cancels any panel animation and moves the native subtree on the main thread. It restores the first responder, valid text selection and the editor scroll origin within the new viewport. A field editor belongs to its window, so the target is the original control. Both containers consult the same undo manager. Editors with private histories keep their own instance while mounted. Reflow at a different width can change visible lines, and AppKit controls ephemeral field-editor history.

[WindowPresentation](../../Sources/SidePad/WindowPresentation.swift) stores the startup rule, last mode, stacking preference and normal-window frame in separate device preferences. A normal window initially requests a 900 × 720 pt frame, with a 540 × 440 pt minimum bounded by the display. After a display change, restore by display identifier, then intersection and the primary display. Frames are clamped to usable bounds. Normal resizing leaves Today’s fitted panel height, per-module panel sizes and the legacy floating frame independent.

## Motion and idle work

The panel retains the previous phase’s display-link animation, reversal logic and PadMotion timing. Attaching from a window uses a 16 pt settling movement. Expansion reuses the same content immediately. Reduce Motion bypasses custom motion. The panel still joins all Spaces as a full-screen auxiliary. The standard window can enter its own full-screen Space.

[EdgeTriggerMonitor](../../Sources/SidePad/EdgeTriggerMonitor.swift) uses local and global mouse events. Only a pending pointer-leave deadline arms a one-shot timer. A hidden docked panel has no repeating edge timer. Window mode, visible pinned panels and floating panels remove these monitors. Read-only pointer observation does not register a keyboard listener. A previously loaded website may continue to run its own WebKit work while the panel is hidden.

## Verification

[DesktopSidebar](../../Sources/SidePad/DesktopSidebar.swift) handles only the regular window. It waits 160 ms in the 6 pt band starting 4 pt inside the left edge. It waits 280 ms outside the overlay. Menus, marked text, dragging and resizing suspend these one-shot timers. The desktop preference changes only on a manual toggle.

See the [0.8 interaction report](../interaction-0.8/README.md) for current builds, fixtures and captures, and the [0.7 comparison](../adaptive-layout/README.md) for historical results.

### Earlier Phase II results

On 12 December 2026, an isolated SwiftPM Debug build on macOS ran five [WindowPresentationTests](../../Tests/SidePadTests/WindowPresentationTests.swift) and three existing tests with WindowServer available. All eight passed. The sandbox-only run lacked a screen and returned early for live assertions, so only the run with WindowServer counts here. Test fixtures used temporary preferences and synthetic projects.

- Exercised interrupted panel motion, eight rapid Window → Edge → Window round trips, identity of the root and project coordinator, restored geometry, project selection and search state, normal close and reopen, stacking changes, edge reveal, pinning, menu suspension and absence of a pending hide timer when hidden.
- Tested NSTextView.setMarkedText with a pinyin candidate, deferred the transfer, committed Chinese text alongside English, checked the exact selection in both containers and checked undo availability. This simulates the AppKit composition protocol. A real input-source candidate window still requires hands-on verification.
- Repeated the baseline tests liveReversalResizeAndReducedMotion, testSideAndPinChangesApplyImmediately and testLiveTodayWidthSurvivesHideRevealAndWorkspaceSwitch.
- One instrumented run measured 80.0–88.8 ms per synchronous round trip, median 83.7 ms over eight pairs including assertions. The fixture omitted changes to the application activation policy. These timings exclude waiting for animation completion or the next rendered frame.

To repeat this narrow check in an Xcode developer environment, run the following command from the repository with a logged-in macOS desktop. Check for any WindowServer skip messages in the output.

~~~sh
swift test --disable-sandbox --disable-xctest --enable-swift-testing \
  --filter 'WindowPresentationTests|liveReversalResizeAndReducedMotion|testSideAndPinChangesApplyImmediately|testLiveTodayWidthSurvivesHideRevealAndWorkspaceSwitch'
~~~

For hardware acceptance, use two displays with different scaling, unplug one while moving the panel, move between Spaces and test attachment from a full-screen window. With a real Chinese input source, switch modes before committing a candidate, then check the caret, Undo and Redo. Check Escape and focus return while another app is foreground, repeat with VoiceOver, and verify that system Reduce Motion suppresses custom movement. The isolated tests covered synthetic display geometry and an injected motion preference. They did not exercise these hardware and system settings.
