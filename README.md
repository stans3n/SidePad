# Side Pad — Compact Workspace

Side Pad is a native macOS edge workspace for Today, Tasks, and saved websites. It runs as a menu bar accessory without a Dock icon. One `NSPanel` stays alive while the workspace docks, floats, moves, and resizes. Web uses at most one shared `WKWebView` at a time.

## Build and run

Requires macOS 14 or later and Xcode with Swift 6.

```sh
DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer swift build --disable-sandbox
DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer sh scripts/test.sh
DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer swift run --disable-sandbox SidePad
```

In a restricted environment, set `CLANG_MODULE_CACHE_PATH` and `XDG_CACHE_HOME` to writable temporary paths. Run only one instance at a time.

## Use

- A collapsed docked workspace leaves a small edge handle. Hovering over it or within 4 pt of the selected display edge slightly expands the handle; staying for 0.30 seconds reveals the workspace. Clicking the handle reveals it immediately. Click the menu bar icon to show or hide it; right-click for workspaces, placement, Pin, Auto Hide, Settings, and Quit.
- Hover reveal is Passive. The completion circle accepts the first click without requesting activation; title editing and management controls deliberately acquire focus. Active and Editing rows show their existing action menus. The physical inactive-click/focus check remains in the manual acceptance list.
- Settings offers a delayed hover hide or an `∞` mode that keeps the unpinned docked panel open until a click in another application. Editing, task dragging, window movement/resizing, menus, popovers, and sheets protect the panel from automatic hiding.
- Drag the narrow header inward at least 64 pt to detach. Keep dragging to move the floating panel. Move the panel near a display's left or right edge to preview docking, then release to dock. The menu offers the same placement commands.
- Today fits its visible tasks and scrolls only when the list exceeds the screen. Its width and the Tasks and Web dimensions persist across workspace switches and relaunches. Drag the bottom handle to resize a docked Tasks or Web workspace, use the inner bottom edge to resize docked Today width, or use the corner grip while floating. Settings can reset the saved Web size.
- Set Rail Width to Minimal, Compact, or Standard in Settings. This preference applies to all workspaces. The rail moves to the inner edge when docked left.
- Today shows tasks selected for the current day. Add and edit inline, complete with the circle button, and drag the title or empty row area to reorder. Tasks contains Today, Inbox, and Completed; drop into either section's background to append a task, or onto a row for precise insertion. Clear Completed is in the Completed header menu.
- The Web header shows the selected website name, and its `…` opens current-site controls. Clicking the current active website icon opens the same popover; clicking another icon switches to it, and secondary-clicking another icon opens its settings without waking it. Sleeping website icons are faded, and clicking one wakes it. Navigation and the runtime Active switch are in the first popover level; Name, URL, Auto Sleep, and Remove are in Website Settings. Cookies and website data remain in WebKit's default persistent data store, while page JavaScript, scroll position, and unsaved form state are not restored.
- Website Settings has a separate per-site Auto Sleep When Inactive preference. When enabled, leaving the site sleeps it. When disabled, leaving it for Today or Tasks keeps the shared WebView alive. Opening another site reuses that one WebView, so the earlier page is replaced even though its Auto Sleep preference is off. The Active switch always acts immediately. The plus menu adds a task or website.
- Handle expansion and reveal use short native transitions; switching Today, Tasks, and Web fades the content while the window fits the selected workspace. Reduce Motion disables these transitions. Unsubmitted Today and Inbox entry drafts survive workspace switches during the app session.

## State

`WorkspacePresentation`, `WindowPlacement`, and `RailWidthPreference` are independent. `WindowGeometry` calculates docked dimensions, reveal placement, edge targets, and floating clamps. Tasks and Web sizes are stored independently; Today uses a measured content height and saved width. The floating frame retains its position for restoration, and docking uses its vertical center for the preview and final frame. Floating placement suspends edge Auto Hide while keeping the user's preference for redocking. Rail widths are 36, 40, and 44 pt for Minimal, Compact, and Standard; existing raw preference values remain valid.

The executable and SwiftPM module are `SidePad`, with bundle identifier `local.SidePad`. Current tasks, websites, preferences, dock placement, workspace sizes, legacy height ratios, and floating frame are stored under `SidePad.workspace.v4`. Existing v0.6 snapshots remain readable; legacy Tasks and Web height ratios are used until each workspace receives a saved size. Earlier application data is not migrated.

Passive / Active / Editing, compact handle geometry, interaction holds, and entry drafts are transient. They do not change the persisted schema. The edge monitor uses input events and cancellable one-shot deadlines rather than a repeating idle timer. Apple Reminders integration is a roadmap item and is not implemented in this checkout.

## Verification

`sh scripts/test.sh` checks task persistence, placement state, workspace size isolation, Today height caps, docking targets, auto-hide policy scope, rail mapping, website state, legacy data decoding, and panel lifecycle. Panel movement/resizing, pointer cursors, actual drag-and-drop feedback, popover appearance and focus, WebKit navigation/login and memory release, and external display behavior require a logged-in graphical session. Display-dependent tests skip their live assertions when WindowServer is unavailable.

See [architecture and audit](docs/InteractionArchitecture.md), [interaction behavior and manual checks](docs/InteractionBehavior.md), and [verification results](docs/Verification.md). The expanded suite also covers editing/hold ownership, click-versus-drag, dwell cancellation, first-mouse eligibility, compact frame isolation, and interrupted native transitions.

For disposable visual QA, build a preview with `DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer python3 scripts/build-preview.py`. The printed app path uses sample tasks and a fresh defaults suite, deleted on quit. It forces Aqua appearance only inside the preview for comparable screenshots. It does not replace or install the production app. Its WebKit data store and favicon cache still follow production behavior; avoid authenticated website testing with this harness.
