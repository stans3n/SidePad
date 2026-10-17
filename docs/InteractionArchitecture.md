# SidePad interaction and window architecture

Date: 2026-10-18. Baseline: source snapshot `454c1d4`.

This document separates the inspected baseline from the implemented architecture and its verification. The baseline audit read all nine Swift source files, the complete test file, `scripts/test.sh`, `README.md`, `Info.plist`, `Package.swift`, and all thirteen documents in `dev plan/`. Historical release plans explain prior decisions; the 2026-10-15 product roadmap describes proposals and is not treated as an approved implementation specification.

**Implementation status:** the isolated worktree implements the state model, native completion control, retained panel surface, and event-driven monitoring described below. Line references in “Baseline findings” identify snapshot `454c1d4`; the later sections describe the changed implementation by type and method. Automated results, desktop checks, and their limits are recorded separately in [Verification.md](Verification.md).

## Retained ownership

| Owner | Baseline responsibility | Implemented rule |
| --- | --- | --- |
| `PanelController` | Owns one `SidePadPanel`, movement, placement transitions, visibility, and size coordination | Retains the same primary panel across collapse, reveal, docking, and floating |
| `WindowGeometry` | Calculates docked frames, hidden frames, screen clamps, detachment, docking targets, and Today height | Keeps frame policy here; SwiftUI reports measurements and intentions |
| `WorkspaceStore` | Owns tasks, task order, website definitions, settings, workspace dimensions, and placement persistence | Retains existing task operations and `SidePad.workspace.v4` compatibility |
| `WorkspaceView` | Renders rail, native workspaces, editor controls, sheets, and website popovers | Individual task rows do not own window geometry |
| `WebContent` | Holds at most one shared `WKWebView`; explicitly sleeps and wakes websites | Collapse and dock/float do not reload, replace, or sleep a live page |
| `EdgeTriggerMonitor` | Baseline edge polling and docked auto-hide | Uses events and cancellable one-shot delays instead of repeating polling |
| `SidePadApp` | Accessory activation policy, menu bar, application menus, and Settings window | Routes commands through the existing controller |

The added `PanelInteraction` owns transient keyboard/editor state and named presentation holds. It does not own geometry, task data, persistence, or WebKit navigation. `PanelSurface` remains an AppKit view inside the primary panel and manages the mounted workspace and compact handle views.

Today retains measured content height and saved width. Tasks and Web retain independent saved width and height. Floating placement suspends effective auto-hide without changing the user's saved auto-hide preference. The shared WebView survives geometry changes; an explicit website sleep is allowed to release it and recreate it on wake. Switching to another website may reuse the same WebView and replace its page, as already documented in the README.

## Baseline findings

### 1. Every mouse-down activates the application

`PanelController.swift:6–13` forwards every left, right, and other mouse-down to `onInteraction` before normal AppKit dispatch. `PanelController.swift:102–108` then activates the application and makes the panel key. The panel is created without `.nonactivatingPanel` at line 61, and `becomesKeyOnlyIfNeeded` is explicitly false at line 68.

This cannot provide a passive completion action that preserves another application's keyboard focus. `acceptsFirstMouse` alone solves delivery of the first click; it does not by itself prevent application activation or keyboard focus transfer.

The completion button at `WorkspaceView.swift:562–569` is a plain SwiftUI button with no explicit native first-mouse policy. In contrast, `RegionView`, `TaskDragView`, website rail buttons, and `ClickableWebView` already override `acceptsFirstMouse` in their AppKit implementations.

### 2. Automatic hide does not cover all interactions

`PanelController.swift:44` protects custom move, custom resize, and the rail add menu. It does not include:

- task-title or new-task editing;
- task dragging, despite `WorkspaceStore.draggedTaskID` already tracking it;
- task menus and context menus;
- website popovers and their fields;
- add-task and add-website sheets;
- native AppKit live resizing.

The repeating monitor remains active in common run-loop modes (`EdgeTriggerMonitor.swift:52–54`). Pointer movement into an owned menu or popover can therefore be interpreted as leaving the panel, and a text editor can be hidden when the pointer moves away. These are source-visible paths; this review did not reproduce them in a graphical session.

### 3. Editing and drafts have different lifetime requirements

Task titles use local `editing`, `title`, and `FocusState` state (`WorkspaceView.swift:553–637`). Return or focus loss commits; Escape clears editing before clearing focus. Active titles use the existing four-point click-versus-drag threshold; completed titles use the SwiftUI title tap.

New-task text is local to `TaskEntryView` and is submitted only on Return (`WorkspaceView.swift:496–510`). Workspace content has `.id(store.selection)` at line 377. A workspace switch reconstructs that content, so an unsubmitted entry draft has no stable owner across the switch. Merely tracking an Editing enum will not preserve it.

### 4. Presentation frames must not become saved workspace sizes

`windowDidResize` persists panel dimensions when shown unless it identifies an ongoing custom gesture or programmatic frame update (`PanelController.swift:499–507`). A capsule or peek frame would be an invalid Today/Tasks/Web size if it passed through that path.

The existing `applyingWorkspaceFrame` guard and centralized minimum-size setter are useful. They must cover all collapsed/peek frames and their temporary minimum sizes. Live expanded dimensions, saved workspace dimensions, and the compact handle frame are separate values.

### 5. Animation completion can outlive the requested state

`show` and `hide` reject requests while `isAnimating` is true (`PanelController.swift:224–249`). `transition` clears one shared Boolean from an asynchronous completion (`PanelController.swift:534–549`). Other geometry paths can request transitions independently.

Introducing hover peek and click expansion increases the number of rapid competing requests. An earlier completion must not hide a newly expanded panel, clear a newer animation's state, or apply an obsolete frame. A monotonically increasing transition generation can invalidate stale completion work without introducing another window or a complex transition queue.

### 6. Focus restoration is too broad

The monitor samples the foreground application every 50 ms (`EdgeTriggerMonitor.swift:80–83`). On hide, the controller restores the remembered app whenever `interacted && NSApp.isActive` (`PanelController.swift:241–246`). This does not prove that the main panel still owns the relevant focus. For example, the application's separate Settings window may now be key.

Capture prior application ownership when the panel deliberately acquires application focus. Restore it only when focus was acquired for that panel and no other owned foreground window would be displaced. Passive completion and handle hover must not create a focus-restoration obligation.

### 7. Idle work and write amplification

The baseline timer wakes nominally twenty times per second while effective auto-hide is enabled, including when the pointer is stationary. Each tick can query foreground application, pointer location, and screen geometry. This is directly established by the source; its actual CPU and energy cost was not profiled.

Every persisted property mutation serializes the full workspace snapshot (`WorkspaceStore.swift:132–150,210–235`). Native resize notifications can repeatedly save geometry. Equality guards and saving stable dimensions at native live-resize completion can avoid redundant work without changing the storage format.

Favicon loading is separate follow-up work: cached images are read synchronously on the main actor, and response byte limits are checked after `URLSession.data(for:)` has downloaded the response (`WorkspaceView.swift:77–100`). The current code limits candidate count and request duration, but does not bound transfer size before allocation. Do not claim that this interaction change fixes favicon memory use unless it actually changes and verifies that path.

### 8. Drop completion needs an owner

The baseline row and section drop handlers accept plain-text providers, load their contents asynchronously, and clear shared drag state when the callback completes (`WorkspaceView.swift:655–669,750–764`). The store rejects unknown or completed task IDs, so an invalid payload does not create a task. However, a delayed callback can clear the interaction state of a subsequent drag. This is an inherited weakness, not a regression caused by the interaction model.

Future hardening can validate the intended internal source and scope cleanup to the captured drag identity. Apple's [`onDrop` documentation](https://developer.apple.com/documentation/swiftui/view/ondrop(of:istargeted:perform:)) explicitly allows payload loading to finish later. The existing native source callback is the correct cancellation boundary: Apple documents that [`beginDraggingSession`](https://developer.apple.com/documentation/appkit/nsview/begindraggingsession(with:event:source:)) sends the source its completion callback when a drag finishes or is cancelled.

## Independent state dimensions

| Dimension | Values | Owner and persistence |
| --- | --- | --- |
| Placement | Docked left, docked right, floating | Existing `WorkspaceStore`; persisted |
| Workspace | Today, Tasks, website ID | Existing `WorkspaceStore`; persisted according to existing default-page policy |
| Presentation | Collapsed, peek, expanded | Controller runtime state; compact frames never overwrite workspace sizes |
| Interaction | Passive, active, editing | Runtime interaction model; never stored in the workspace snapshot |
| Temporary holds | Editors, menus, popovers, sheets, drag, move, resize | Runtime, with explicit ownership and cleanup |

Pin/auto-hide remains its existing preference. Floating remains a placement, independent of interaction mode. Hover changes compact presentation without changing task data or activating the application. Task action controls follow interaction mode.

`PanelInteraction` publishes mode and hold changes only when their values change:

- **Passive:** the panel does not own an intentional keyboard interaction. Static task text and completion remain usable; passive row hover does not expose editing chrome or an I-beam.
- **Active:** the workspace owns an intentional keyboard interaction, with no registered or native editor. Secondary task action controls are visible and usable.
- **Editing:** the owned keyboard interaction has a registered editor or a native text/WebKit responder. Return commits an existing title; Escape cancels it; leaving that editor follows the commit or draft-preservation rules below.

Editing requests and actual focus remain distinct. A title click requests activation and registers that editor while its field is mounted; `FocusState` callbacks and accepted native responder changes reconcile the session. Editor registration is ignored when the model has no owned keyboard focus. Native key-window and application-activation notifications also reconcile focus when an owned sheet becomes active again.

WebKit is deliberately conservative: a first responder within the `WKWebView` counts as Editing, even when the DOM focus is not a text field. This protects web keyboard interaction and holds auto-hide for that session. It does not claim precise DOM editing detection; no injected focus polling or private WebKit class names are used.

## Native first-click and focus policy

`SidePadPanel` is constructed with `.nonactivatingPanel` and `becomesKeyOnlyIfNeeded = true`. The style remains stable throughout its lifetime. `allowsKeyboardFocus` permits key status while expanded and prevents the compact handle from acquiring it.

When collapsing a key panel, AppKit releases key status by ordering it out at the compact animation endpoint, then immediately ordering the same panel forward as a non-key handle. The controller never invokes `resignKey()` directly: Apple identifies it as a notification method that applications [must not invoke directly](https://developer.apple.com/documentation/appkit/nswindow/resignkey%28%29). A reveal that interrupts collapse preserves any still-valid keyboard ownership.

`TaskCompletionControl` wraps a native `CompletionButton` that accepts first mouse, reports `needsPanelToBecomeKey == false`, and invokes the existing `store.toggleCompleted` action. That path does not explicitly activate the app or replace the first responder. It retains the existing control dimensions, supplies a task-specific accessibility label and completion value, and inherits native keyboard responder behavior.

Before generic mouse-down activation, `SidePadPanel.sendEvent` uses native hit testing to identify `CompletionButton` and `EdgeHandleButton` as passive exceptions. Other deliberate workspace actions request application activation and make the expanded panel key. The decision does not use screen-coordinate rectangles or private SwiftUI class names.

The APIs address different concerns:

- [`acceptsFirstMouse(for:)`](https://developer.apple.com/documentation/appkit/nsview/acceptsfirstmouse(for:)) controls whether an inactive view receives its initial mouse-down. Apple notes that many native controls already accept click-through.
- [`nonactivatingPanel`](https://developer.apple.com/documentation/appkit/nswindow/stylemask-swift.struct/nonactivatingpanel) specifies a panel that does not activate its owning application.
- [`becomesKeyOnlyIfNeeded`](https://developer.apple.com/documentation/appkit/nspanel/becomeskeyonlyifneeded) allows keyboard-focus acquisition only when needed; for a nonactivating panel, the hit view's `needsPanelToBecomeKey` participates in that decision.
- [`needsPanelToBecomeKey`](https://developer.apple.com/documentation/appkit/nsview/needspaneltobecomekey) distinguishes controls that need keyboard focus from buttons such as checkboxes. Apple's discussion specifically explains why clicking a checkbox should not take focus from an editor.

These official pages were retrieved during the audit. The web extractor could not read their Markdown responses, so the linked Apple Markdown representations were fetched directly. They explain the API choices; evidence for the resulting SidePad behavior belongs in [Verification.md](Verification.md).

## Interaction transitions and lifetime rules

| Event | Interaction result | Focus and hide behavior |
| --- | --- | --- |
| Hover collapsed handle | Passive remains passive | Peek may change; no activation |
| Hover passive task text | Passive | No I-beam or secondary editing controls |
| Complete a task while another app owns focus | Passive remains passive | First click toggles once; preserve the other app's keyboard focus |
| First ordinary task-title click | Editing after field gains focus | Preserve immediate inline editing and current drag threshold |
| Drag an incomplete task title past four points | Drag hold | Do not also begin editing; release hold on successful or cancelled drag |
| Move past that threshold on a completed title | No edit and no drag | Movement still cancels the click even though completed tasks cannot be dragged |
| Return in an existing title | Active after commit | Use `WorkspaceStore.updateTask` |
| Escape in an existing title | Active after cancel | Clear editing before focus-loss callback can commit the draft |
| Leave an existing title | Active or passive according to new owner | Commit once; do not silently discard on workspace removal |
| Leave an unsubmitted new-task field | Follow new owner | Preserve the draft; do not create a task merely because focus changed |
| Open owned menu, popover, or sheet | Preserve appropriate context | Hold auto-hide until the presentation closes |
| Another application gains focus | Passive | Finish the existing edit according to its policy; do not override floating/pinned rules |
| Begin/end native resize | Resize hold | Keep the panel expanded and save valid expanded dimensions at completion |
| Collapse explicitly | Passive | End the relevant editor before hiding its surface; preserve drafts and WebView |

Each SwiftUI editor has a stable ID in `PanelInteraction`. Focus loss and disappearance remove only that editor's ID. `TaskRow.finishEditing` clears its editing flag before changing focus, making repeated submit/blur/disappearance callbacks harmless and keeping Escape from later committing the cancelled draft. Workspace selection ends native field editing before the outgoing content fades; task rows also finish editing on selection change.

Today and Inbox new-task drafts live in transient `WorkspaceStore` properties above the selection-dependent subtree. They survive workspace switches and hide/reveal without creating tasks on blur. They are not serialized and do not survive app termination. Return still uses the existing `addTask` path.

Menu, popover, and sheet holds are independent. Native menus are tracked by object identity; the two add sheets share an aggregate hold while either is presented. The controller additionally checks task drag identity, custom movement/resizing, native live resizing, the rail menu, and an attached sheet. Native drag completion releases the source hold on cancellation as well as successful drop.

`windowDidResignKey` preserves an active owned sheet/popover interaction; external application activation clears keyboard ownership. `reconcileOwnedInputFocus` recognizes the main panel and its owned sheet/child window when key-window or application-activation notifications arrive. Focus restoration on hide requires prior deliberate panel interaction, an active app, and a key panel; completion additionally checks that no other app window has become key before restoring the previous application.

## One continuous panel for handle, peek, and workspace

The existing panel contains one `PanelSurface`, one retained workspace hosting view, and one native handle. The surface clips the full-size workspace during reveal/collapse and hides it when compact. These presentation changes do not reconstruct the hosting root or replace the shared `WKWebView`.

`WindowGeometry` computes compact and expanded target frames. `PanelController` applies them with programmatic-frame guards, temporary compact minimum sizes, and a transition generation. Expanded workspace geometry remains available while the panel displays a compact frame. Detaching a compact panel uses its expanded frame rather than saving handle dimensions.

The implemented timings are 0.12 seconds for handle peek, 0.20 seconds for native panel frame/opacity transitions, and 0.16 seconds for workspace content fading. The existing system material remains in use. The new panel and workspace transitions bypass motion when Reduce Motion is enabled; the rail's width animation also observes that preference. No repeating animation is used, and unchanged handle state does not restart a transition.

Each transition records its generation and target. Stale completions cannot apply old state. Both animated and nonanimated terminal paths call `reconcileSurface`, which restores opacity, releases temporary fixed workspace dimensions, and sets the current presentation's minimum size. Movement, custom/native resizing, and detaching to floating settle an in-flight transition before using its geometry. Presentation-size changes queue behind interaction holds and animations, then apply when those end. Native live-resize persistence waits until resize completion; compact and programmatic frames are excluded from workspace-size saves.

The selected hover policy is restrained peek followed by expansion after a 0.30-second dwell; clicking the handle expands immediately. Leaving the edge/handle cancels the pending dwell. Re-entry starts a fresh deadline, and the callback verifies the current pointer position. A compact handle relocates to another display only after edge/handle hover intent on that display.

## Event-driven monitoring and cleanup

The handle uses an `NSTrackingArea` with `.activeAlways` and `.inVisibleRect`. Apple's [tracking-area documentation](https://developer.apple.com/library/archive/documentation/Cocoa/Conceptual/EventOverview/TrackingAreaObjects/TrackingAreaObjects.html) explains these scopes and notes that enter/exit event ordering is not guaranteed. Delayed actions recheck the current pointer and geometry instead of trusting a previous enter/exit callback.

Reveal anywhere on the selected screen edge is retained through local and global mouse monitors. Both observe movement and left/right/other button down, drag, and release events. A global monitor alone cannot see the application's own events. Apple's [event-monitor documentation](https://developer.apple.com/library/archive/documentation/Cocoa/Conceptual/EventOverview/MonitoringEvents/MonitoringEvents.html) describes these scopes. Application-focus changes use notifications.

`EdgeTriggerMonitor` coalesces incoming events into one queued pointer evaluation and uses a single cancellable one-shot timer for the current dwell or hide deadline. Re-entry, interaction holds, placement/preference changes, and stop reset the applicable deadlines. Timer callbacks check their deadline identity. Transition and interaction completion request fresh pointer evaluation so an event received during animation does not leave stale state.

External-click hiding remains scoped to docked, unpinned, `untilExternalClick` policy. The global click monitor covers clicks in an already-active external application, where no new application-resignation notification is guaranteed. Keyboard app switches clear interaction ownership without being treated as an external click under that policy.

Stopping the monitor removes both event monitors and invalidates pending delays; the application invokes stop on termination. Floating and pinned states stop edge monitoring. The former repeating idle wakeup is absent from the source. This does not establish a CPU or memory measurement; measured results and their conditions are recorded in [Verification.md](Verification.md).

## Remaining limitations and tradeoffs

- Drop handlers still load plain-text payloads asynchronously and clear shared drag state without a session identity. A delayed old drop can interfere with a newer drag's hold; the baseline discussion above records the path.
- Favicon cache reads still occur on the main actor. Network-response size validation occurs after download, so it does not bound allocation or transferred bytes in advance.
- Persisted changes still serialize the whole workspace snapshot. Equality checks for workspace dimensions and floating frames, plus saving at native live-resize completion, reduce redundant geometry writes; they do not introduce transactional or incremental persistence. Draft typing does not write that snapshot.
- WebKit responder ownership conservatively holds Editing for the web keyboard session. A hidden live website can still run its own work; explicit sleep retains the existing WebView-release behavior, and WebKit may keep separate process/cache resources.

These are separate from the implemented removal of the edge polling timer. None is presented as fixed or as evidence of measured resource savings.

## Reminders scope

The inspected source does not import EventKit, instantiate `EKEventStore`, or define Reminders permission keys. `dev plan/待开发功能.md:1–4` explicitly defers Reminders to version 0.8 or later, and the subsequent roadmap still treats synchronization and its source of truth as undecided.

There is no implemented Reminders integration in this snapshot to regression-test or preserve. This change retains the local Today/Inbox task model and adds no EventKit dependency, permission prompt, import, or synchronization.

## Verification boundaries

The implementation coordinator reports that the untouched baseline passed 24 automated tests outside the sandbox with a real screen, including the display-dependent assertion blocks. An earlier sandbox run passed the same suite while skipping four tests' live assertion blocks because WindowServer was unavailable. This audit did not independently rerun those tests. No first-click, cursor, AppKit drag, live-resize, external-display, or focus-restoration behavior was verified by launching the application during this audit.

The implementation's regression contract is:

1. Passive completion intent does not request activation; title/entry interaction does. Hover never requests activation.
2. Overlapping editor/menu/sheet/drag holds cannot clear one another; cancellation and disappearance release their own hold.
3. Dwell and hide deadlines cancel on re-entry, a new hold, placement changes, and stop. A stale callback cannot change presentation.
4. The newest animation request wins; collapse followed by expand cannot finish ordered out or save a compact frame.
5. Repeated collapse/peek/expand and dock/float preserve Today width, Tasks/Web sizes, and primary panel/host/WebView identity. Explicit sleep retains its existing exception to WebView identity.
6. Existing title Return, blur, Escape, and workspace-switch behavior preserves or discards edits exactly as specified; unsubmitted new-task drafts survive a workspace round trip.
7. Native live resizing suppresses auto-hide, preserves Today automatic height, and persists only valid expanded dimensions.

Desktop acceptance covers a separate set of behaviors; [Verification.md](Verification.md) records which checks ran and which remain unverified:

- typing in another app, clicking a passive completion circle once, and continuing to type in the original app;
- immediate first-click title editing, text selection, Return, Escape, blur, and keyboard Edit-menu shortcuts;
- title click versus drag at both sides of the existing threshold;
- menus, website settings, sheets, and text input while the pointer is outside the main panel;
- both docking edges, floating, pinned, delayed hide, and infinite hide;
- rapid handle enter/exit/re-entry, repeated click expansion, interrupted transitions, and Reduce Motion;
- switching websites and sleeping/waking without geometry-induced reloads;
- multiple displays and display removal;
- idle CPU/wakeups and memory, measured separately from any active WebKit page.

Build success, automated state/geometry assertions, and desktop event delivery are distinct evidence. Use [Verification.md](Verification.md) for quantitative results and acceptance status; neither API documentation nor skipped display assertions establish a successful native interaction check.
