# SidePad interaction contract and acceptance checks

Status: reconciled with the current implementation source, 2026-10-18. The comparison below distinguishes the audited baseline from behavior now implemented in code. Source inspection does not establish physical interaction or rendered-animation quality. All 29 manual checks remain Pending; build/test results and separate QA observations belong in [Verification.md](Verification.md).

## Scope

The change refines focus, task interaction, docked reveal/hide, and page transitions while retaining the existing interface and one primary `NSPanel`. Its workspace host remains mounted through collapsed, expanded, docked, and floating transitions. Today, Tasks/Inbox/Completed, inline editing, task ordering, independent workspace sizes, website controls, shared `WKWebView`, sleep/wake, and menu-bar controls retain their existing roles.

The current checkout implements local tasks with Reminders-like editing. Apple Reminders/EventKit synchronization is a roadmap item, not an existing feature to claim as verified.

## Audited baseline and current implementation

| Area | Audited baseline | Current implementation in source |
| --- | --- | --- |
| Hidden docked panel | Fully off-screen and ordered out; no visible handle | Same panel becomes a small native-material target containing an inner grip |
| Edge hover | The next 50 ms monitor tick reveals the full panel when the pointer is within 4 pt of the chosen edge | Event-driven edge/handle detection, slight expansion, then full reveal after a 0.30 s continuous dwell |
| Reveal focus | `show` orders the panel forward without explicitly making it key | `show` sets Passive and orders forward without activation; real external keyboard ownership remains a manual check |
| Mouse-down | `SidePadPanel.sendEvent` invokes activation and `makeKey` for every mouse-down | Completion and handle buttons are exempt; other panel mouse-downs still activate the workspace |
| Task title | Click enters inline editing; movement of at least 4 pt starts a drag | Same click/drag rule; completed titles now share the click surface with dragging disabled |
| Task actions | Ellipsis is always visible; no ordinary row-hover state | Ellipses are hidden and mouse-disabled in Passive, visible on all rows in Active/Editing; no per-row hover gating |
| Auto-hide hold | Window move, custom resize, and rail `+` menu | Also checks native resize, task drag, editing, tracked menus, popovers, and sheets |
| Edge animation | 0.20 s ease-in-out; requests during animation are ignored | 0.12 s peek and 0.20 s full morph; transition generation rejects obsolete completions; Reduce Motion uses immediate changes |
| Page transition | Content identity follows the complete selection, including website ID | 0.16 s opacity transition keyed by Today/Tasks/Web presentation; different websites share the Web identity |
| Floating | Docked auto-hide policy is suspended | Same behavior; no automatic floating collapse |

Relevant code is in `PanelController.swift` (`SidePadPanel`, `PanelSurface`, `show`, `hide`, `panelInteractionActive`, `transition`), `PanelInteraction.swift` (`PanelInteraction`, `TaskClickGesture`, `EdgeRevealDelay`), `EdgeTriggerMonitor.swift` (`evaluatePointer`, `HideDelay`), `InteractionRegion.swift` (`TaskDragView`, `CompletionButton`, `EdgeHandleButton`), and `WorkspaceView.swift` (`content`, `TaskRow`, input fields and popovers).

## Independent state dimensions

Keep these concepts independent; transient interaction changes must not change stored task data or overwrite workspace geometry.

| Dimension | Values | Meaning |
| --- | --- | --- |
| Placement | Docked left/right; Floating | Spatial relationship to the display |
| Edge presentation | Collapsed; Peek; Expanded | How much of a docked workspace is visible |
| Interaction | Passive; Active; Editing | Whether the user is viewing, managing, or entering text |
| Workspace | Today; Tasks; Web | Existing content selection and sizing policy |
| Automatic-hide protection | Editing mode; task drag; window move/resize; menu/popover/sheet holds | Combined by the controller; only menu/popover/sheet are explicit hold-set values |

Passive means the interaction model does not own keyboard focus. Active means it owns keyboard focus without a registered editor. Editing means a SwiftUI editor or a detected native input responder owns the session. WebKit keyboard ownership is conservatively treated as Editing without inspecting DOM input focus. Hover alone does not promote the state. The controller distinguishes key transfer into an owned popover/sheet from external focus loss; the separate Settings window is not part of that protected panel interaction.

## Docked handle and motion

The implementation follows the selected progressive hover reveal: a small hover expansion, then full reveal after approximately **0.30 s of continuous hover**. The dwell starts when eligible hover begins, rather than adding another 0.30 s after the peek animation. Leaving cancels the deadline, and reentering starts a fresh dwell. Both the visible handle and the existing 4 pt edge zone are eligible; held mouse buttons suppress hover reveal. Local/global mouse events and a one-shot deadline replace continuous 50 ms polling.

| Property | Implemented value |
| --- | --- |
| Collapsed target and material surface | 20 × 64 pt |
| Collapsed inner grip | 6 × 44 pt |
| Peek target and material surface | 24 × 72 pt |
| Peek inner grip | 10 × 56 pt |
| Peek animation | Approximately 0.12 s |
| Full reveal/hide animation | Approximately 0.20 s |
| Automatic hide delay | Existing saved setting; separate from reveal dwell |

The full target has a rounded native-material background; the smaller centered grip is drawn in secondary label color. The target is not an invisible margin around a lone 6 × 44 pt capsule. The existing surface uses a 10 pt corner radius when collapsed and 20 pt when expanded. Clicking the handle calls full reveal immediately without waiting for dwell. No additional label, glow, bounce, or pulse is implemented.

The same primary panel and retained host are used. During reveal/hide, the workspace keeps its expanded layout while the panel frame and workspace opacity animate. On collapse the host is hidden rather than replaced. No reveal/hide code recreates the `WKWebView` or navigates it. Handle minimum sizes are separate from restored expanded constraints, and geometry callbacks exclude hidden/programmatic transition frames from user-size persistence.

Handle geometry is calculated centrally from the usable display frame, mirrored for both edges and clamped vertically. An edge hover on another display can relocate the handle to that display. A handle reveal uses its center; a reveal through the wider edge activation path can use pointer Y. Reachability across real display rearrangements remains a manual check.

Each frame transition has a generation; completion callbacks from older generations are ignored. Pointer evaluation cancels obsolete reveal/hide deadlines, and interaction changes request reevaluation. Peek updates wait while a frame transition is in progress; rapid reentry/reversal quality still needs physical verification.

## Smooth page transitions

Switching among Today, Tasks and Web uses a **0.16 s ease-in-out opacity transition**. Content identity is `store.selection.presentation`, so switching between two website IDs does not create two independently keyed Web containers for a crossfade. The existing shared WebView still navigates or wakes according to website selection; this is not a preserved-page animation between separate website instances.

When workspace dimensions differ, the controller animates the frame toward that workspace's size using its normal **0.20 s** transition. It clears native field focus before the outgoing page fades. Layout requested during editing, dragging, a protected surface, or another frame animation is deferred until the protection/animation ends. These timings are separate layers, not a claim of frame-by-frame synchronization.

Reduce Motion disables the SwiftUI page/rail animations and makes AppKit frame changes immediate. Verify repeated Today → Tasks → Web → Today switching for smoothness, clipping, first-responder behavior and size restoration; inspect website-to-website switching separately from workspace changes.

## Interaction transitions

| Starting state and event | Result | Focus and hide rule |
| --- | --- | --- |
| Collapsed + eligible hover | Peek, still Passive | Start reveal dwell; do not activate the app |
| Peek + hover ends before dwell | Collapsed | Cancel pending full reveal |
| Peek + continuous hover reaches dwell | Expanded, still Passive | Preserve external keyboard ownership |
| Collapsed/Peek + click | Expanded | No text focus merely because content becomes visible |
| Passive + completion-circle click | Toggle once; remain Passive | First click works without taking external keyboard focus |
| Passive/Active + title click below 4 pt movement | Editing | Request editor focus; no second activation click |
| Incomplete-title movement reaches 4 pt | Task drag | Do not start editing; protect automatic hide until drag ends |
| Active editor + pointer drag | Text selection | Do not start a task drag |
| Passive + another panel mouse-down | Active, or Editing when input owns focus | Existing general activation path remains for controls/background outside completion and handle buttons |
| Editing + Return | Commit valid draft once; Active | Release editing hold |
| Editing + Escape | Cancel draft; Active | Restore original value; focus-loss callback must not commit it |
| Editing + genuine external focus change | Commit valid draft; Passive | Then evaluate the existing docked hide policy |
| Panel key transfers to its own popover/sheet | Retain relevant interaction | Keep protection; do not treat as external deactivation |
| Explicit hide during editing | Commit valid draft, then hide | Release editing hold before evaluating explicit hide |
| Drag/menu/popover/sheet ends | Return to appropriate interaction | Release only that hold and reevaluate policy |
| Any docked interaction + detach | Floating | Keep current size; suspend effective edge auto-hide |
| Floating + pointer exit/external click | Stay visible; Passive if focus leaves | Ignore delayed and until-external-click auto-hide |

The title hit region, completion column, row spacing, separators, and action-menu contents are retained. Ellipses keep their allocated width while Passive opacity and mouse hit testing are disabled. **All rows show their ellipses in Active/Editing**, not only a hovered row. A custom accessibility Edit action and existing context-menu actions remain; real keyboard/VoiceOver discoverability is still Pending.

## Editing and focus rules

- Editing starts from a copy of the title. Reentering Edit through a menu while already editing preserves the current draft and refocuses the field. Return, field-focus loss, transition to Passive, workspace change, and row disappearance call the same guarded finish method. Store validation retains the original title for a whitespace-only draft.
- Escape calls that finish method with commit disabled. It clears the editing flag before focus changes, preventing a later callback from saving the canceled draft.
- Completion first calls the guarded finish method, then toggles the task, so a valid title draft is saved before completion can move or remove its row. The completion-during-edit case remains an explicit physical acceptance check.
- New-task entry drafts live in transient store fields for Today/Inbox, survive workspace view replacement during the session, and clear on Return submission. They are not saved across relaunch. Add-sheet and website input fields register editing protection. Native text selection, clipboard shortcuts and IME behavior are delegated to the controls and require physical checks.
- An external mouse-down ends panel keyboard ownership and requests pointer-policy evaluation. The monitor retains an external-click request until blocking interaction ends, so until-external-click can collapse after editing is settled.
- Passive completion and handle clicks are excluded from automatic app activation. Their AppKit buttons accept first mouse and report that they do not need the panel to become key. This is the implemented focus path; actual foreground typing continuity remains Pending.
- Hide restores a remembered app only when SidePad took focus, was active/key when hiding began, and still has no other key window at completion. Passive show/hide does not intentionally activate the remembered app.

Apple documents first-click event delivery separately from panel keyboard focus: [`acceptsFirstMouse(for:)`](https://developer.apple.com/documentation/appkit/nsview/acceptsfirstmouse%28for%3A%29) controls click-through, while [`becomesKeyOnlyIfNeeded`](https://developer.apple.com/documentation/appkit/nspanel/becomeskeyonlyifneeded) explains how a nonactivating panel consults the hit view's `needsPanelToBecomeKey`. These APIs guide implementation; they do not establish that a particular hosted-control hierarchy has passed real focus testing.

## Auto-hide and app-owned surfaces

Keep Pin, delayed hiding, and until-external-click distinct. Pin prevents automatic collapse. Delayed mode starts its saved delay after pointer exit when no protected interaction remains. Until-external-click ignores pointer exit and hides after a genuine click in another application. Floating suspends both policies without changing the saved preference. Preserve the existing explicit rail-hide and menu-bar commands.

The controller combines window move/custom resize/native live-resize state, task drag ID, Editing mode, explicit rail-menu state, attached sheet state, and menu/popover/sheet holds. Native menu tracking keeps a set of menu identities so closing a submenu cannot release the outer menu's hold. SwiftUI sheet and popover presentation update their corresponding holds. Menu-to-sheet continuity, dismissal and unsuccessful drag cleanup remain physical acceptance cases.

## Accessibility and appearance

The handle is an AppKit button labeled `Show Side Pad`; it does not accept first-responder status. The status-menu route, task context actions, explicit accessibility Edit action, and completion labels/value remain. The implementation does not add a keyboard-focus-specific ellipsis reveal path: visibility follows overall Passive/Active/Editing mode. Keyboard and VoiceOver discovery of these routes must be checked directly.

Reduce Motion is explicitly checked by both AppKit frame transitions and SwiftUI page/rail effects. Reveal dwell and hit targets remain unchanged. Reduce Transparency currently relies on native `NSVisualEffectView` and SwiftUI materials; there is no custom opaque-background override. Its actual rendering and contrast in both appearances and over complex imagery remain Pending rather than a claimed verified fallback.

## Manual acceptance matrix

All 29 cases remain **Pending** here. Record the tested macOS version, build identifier, display arrangement, relevant preferences, observed result, and evidence in [Verification.md](Verification.md). A build, source inspection, or a pure state test does not mark these physical checks as passed.

| ID | Setup and action | Required observation | Status |
| --- | --- | --- | --- |
| H1 | Dock right, enter handle briefly, leave before 0.30 s | Small peek only; no delayed full reveal after leaving | Pending |
| H2 | Hover continuously through dwell | One smooth full reveal after about 0.30 s; no activation | Pending |
| H3 | Click collapsed handle immediately | Full workspace opens without waiting for dwell | Pending |
| H4 | Repeat H1–H3 docked left | Mirrored geometry, equivalent timing and focus behavior | Pending |
| H5 | Rapidly enter/leave/reenter during peek/reveal/hide | No flicker, stuck partial frame, stale reveal, or late order-out | Pending |
| H6 | Reveal near upper/lower usable bounds; use a secondary display | Handle/workspace remain reachable and within valid bounds | Pending |
| F1 | Type in another app; hover-reveal and click a completion circle once | Exactly one toggle; subsequent typing continues in the other app | Pending |
| F2 | Click an inactive task title once | Editor takes focus on that click; keyboard input edits the title | Pending |
| F3 | Hover Passive rows, then activate SidePad | Passive rows stay quiet; all row ellipses appear in Active/Editing without layout movement | Pending |
| E1 | Edit, press Return, then change focus | One committed update; no duplicate commit | Pending |
| E2 | Edit, press Escape, then click elsewhere/reopen editor | Original title preserved; canceled text never saves | Pending |
| E3 | Commit a whitespace-only title | Existing nonempty title remains | Pending |
| E4 | Edit, reopen Edit from a menu, click another row, complete the task, switch workspace, or hide | Menu reentry preserves the draft; completion saves it before toggling; other finish/removal paths commit once without silent loss | Pending |
| E5 | Use Chinese IME, select text, cut/copy/paste, and confirm composition | Normal composition and shortcuts; no premature submit or task drag | Pending |
| D1 | Move less than 4 pt before releasing title; repeat beyond threshold | Small jitter edits; deliberate movement drags without editing | Pending |
| D2 | Reorder and move Today ↔ Inbox, including empty sections | Existing placement semantics and insertion feedback remain correct | Pending |
| D3 | Drag outside panel, cancel, or drop unsuccessfully | Panel stays open during drag; hold and highlights clear afterward | Pending |
| A1 | Use delayed hiding with pointer exit during title/new-task input | Input remains usable; hiding resumes only after protection ends | Pending |
| A2 | Use until-external-click; edit then click another app | Commit completes, interaction becomes Passive, panel hides once | Pending |
| A3 | Open each task/context/rail/status menu and website popover | Pointer may enter the surface without hiding its parent panel | Pending |
| A4 | Open `+`, choose Add Task/Add Website, type, cancel/submit | Menu-to-sheet protection has no gap; all holds clear after dismissal | Pending |
| A5 | Pin, unpin, move, resize, detach, and redock under both policies | Existing semantics preserved; no hiding mid-gesture or floating auto-hide | Pending |
| G1 | Resize each workspace; repeatedly switch Today → Tasks → Web → Today; hide/reveal, dock/float and relaunch | Page opacity and size changes are smooth; saved dimensions remain correct; handle size never enters persistence | Pending |
| W1 | Keep a Web form/scroll position through collapse/reveal and dock/float | Same live page state and WebView; no transition-induced reload | Pending |
| W2 | Switch between website IDs; test controls, settings, sleep and wake | One shared Web container without a duplicate-page crossfade; existing navigation and sleep behavior preserved | Pending |
| X1 | Enable Reduce Motion; repeat handle, page and rail transitions | Frame changes are immediate and page/rail animations disabled; dwell, focus and actions remain usable | Pending |
| X2 | Enable Reduce Transparency; test Light/Dark over varied backgrounds | Clear handle, text, focus and selected states | Pending |
| X3 | Navigate with keyboard and VoiceOver without hovering | Handle, completion, Edit and task actions remain discoverable and usable | Pending |
| X4 | Click another app, Cmd-Tab, and transfer focus into own popover/sheet | External focus settles editing; internal surfaces retain protection | Pending |

## Automated evidence and limits

Appropriate automated coverage includes dwell cancellation/reentry, transition ordering, interaction/hold state, editing commit/cancel, both-edge frame calculations, workspace-size isolation, and preservation of existing task/website behavior. Extend existing tests where they verify these rules rather than duplicating implementation details.

Record current build/test counts and results in [Verification.md](Verification.md). Several graphical assertions depend on WindowServer and can be skipped. Passing tests alone does not verify inactive first-click delivery, real keyboard ownership, IME composition, pointer cursors, native menu tracking, VoiceOver, rendered transition smoothness, external-display behavior, or WebKit form interaction.
