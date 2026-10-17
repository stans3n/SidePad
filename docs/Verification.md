# Interaction change verification

Date: 2026-10-18. Environment: macOS 26.6.2 (25G83), Apple Silicon, Xcode 26.3 (17C529), Swift 6.2.4. The package still targets macOS 14; runtime acceptance on macOS 14/15 was not performed.

## Automated results

- Untouched baseline: **24 tests passed**, including the live WindowServer assertion blocks.
- Final feature suite: **43/43 tests passed**, one serialized suite, **7.203 seconds**, exit 0, with **no display-dependent skips**. Its build completed in 2.90 seconds.
- Separate `swift build --disable-sandbox`: **passed**, exit 0 (0.16-second incremental check). The sandbox reports unavailable user-level SwiftPM caches; there are no source compilation warnings in this final log.

Commands, run from this worktree:

```sh
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
export CLANG_MODULE_CACHE_PATH=/private/tmp/sidepad-interaction-clang
export XDG_CACHE_HOME=/private/tmp/sidepad-interaction-cache
swift build --disable-sandbox
sh scripts/test.sh
```

The feature suite retains the 24 existing cases and adds 19 cases for editor ownership, independent presentation holds, first-mouse eligibility/action dispatch, click/drag cancellation, continuous dwell, mirrored/clamped handle geometry, draft retention, snapshot isolation, and native animation/lifecycle behavior. All tests share one serialized suite. Existing display checks use bounded settling conditions for measured/animated geometry instead of fixed 30–50 ms sleeps.

The native transition cases exercise actual reversed show/hide requests, stable final state after earlier completions, preserved panel/hosting-view/WebView identity, collapse-to-floating opacity and minimum-size restoration, and move/resize begun during reveal. The original task placement, legacy decoding, website sleep/wake, independent dimensions, and floating restoration coverage remains.

Tests exposed a real AppKit distinction: programmatic frame animations emit live-resize callbacks too. Programmatic callbacks are guarded, actual gestures can settle an animation, and compact frames do not enter persistent workspace sizes. A separate GUI check found that directly invoking `resignKey()` left AppKit key-window bookkeeping inconsistent; collapse now releases key status through window ordering.

An attempted SwiftPM activation test could not establish its initial key-window precondition: the runner has no normal `NSApplication.run` lifecycle, and reported an inactive application/no key window despite being the frontmost PID. That attempted test was removed rather than counted as a pass or weakening its assertion. Key acquisition after collapse is checked separately in the real preview app; first-click focus in another application remains a manual acceptance item.

## GUI observations

The QA app uses sample tasks and a fresh, uniquely named defaults suite, deleted when the preview quits. It does not open the production task store. The preview forces Aqua appearance only inside its own process; system appearance is unchanged. Native material still depends on the desktop backdrop. Before and after images use the same preview driver and initial data.

Observed through native UI automation in the logged-in session:

- Passive Today retains the existing spacing, rail, count, and rows; secondary task menus are hidden.
- One title click creates a focused editor. Pasting a title and pressing Return commits it; Escape preserves the previous title.
- An unsubmitted Today entry survives Today → Tasks → Today, with no extra task added.
- One completion action changes the task's native accessibility value from 0 to 1.
- Explicit hide leaves the named **Show Side Pad** handle. Its action reveals the same content with the draft and completion retained.
- A diagnostic preview with the same production sources completed title edit → collapse → reveal → title edit → paste → Return. The trace records `NSApp.isActive`, panel key status, application key-window identity, and Editing together during the second paste; the second title was committed. Temporary tracing was removed from the shipped preview script.
- Reopening while unpinned can automatically collapse again when the automation pointer is outside the workspace. The preview was pinned for persistent screenshots; this is not evidence of hover dwell timing.

One earlier automation paste after reopening lost editor focus and left the title unchanged. The instrumented replay above succeeded; the cause of that earlier interruption was not established. It is not counted as a stable physical-focus pass. Repeated reveal/edit and external focus acceptance remain required.

Screenshots establish rendered appearance and static state, not motion smoothness or external keyboard ownership. UI automation may deliver accessibility actions differently from a physical mouse, so it does not establish that passive completion preserves typing in another app.

To reproduce with disposable sample tasks:

```sh
DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer \
  python3 scripts/build-preview.py --label After
```

Open the printed app path and quit it normally after testing. `--source ../baseline --label Before` builds the original implementation with the same driver. The harness preserves production WebKit/cache behavior; do not use it for authenticated website testing. Actual production login, navigation, sleep memory release, and web form restoration were not exercised.

## Required physical macOS acceptance

All 29 detailed physical cases remain tracked in [InteractionBehavior.md](InteractionBehavior.md#manual-acceptance-matrix). Priorities are:

1. Type in another app, hover-reveal, click one completion circle, then continue typing in the original app. Verify one toggle and no activation/focus theft.
2. Test title entry after repeated collapse/reveal, Chinese IME composition, text selection, Return/Escape/blur, and editing during fast workspace switches.
3. Test brief hover versus continuous 0.30-second dwell, rapid reversal, both screen edges, stationary right/middle-button release, and Reduce Motion.
4. Exercise physical task reordering, Today/Inbox transfers and cancelled drags; native edge/corner resize, detachment/redocking, and saved sizes after relaunch.
5. Exercise menus, sheets, website popovers, Settings, Cmd-Tab, both auto-hide policies, and owned-sheet reactivation after another app.
6. Verify multiple displays, display removal, Spaces/full-screen, VoiceOver/keyboard navigation, and Reduce Transparency in Light/Dark.
7. Use real websites to check shared-WebView navigation, form/scroll continuity through geometry changes, explicit sleep/wake, and per-site auto-sleep.

## Performance and remaining weaknesses

The repeating 50 ms edge poll was removed. The monitor now subscribes to local/global pointer events and keeps only a one-shot deadline while reveal/hide is pending; it stops when pinned or floating. Geometry equality checks and live-resize completion reduce duplicate persistence. These are source-verified changes, not measured CPU, battery, or memory improvements.

Remaining inherited weaknesses are documented in [the architecture audit](InteractionArchitecture.md): favicon file reads occur on the main actor and response limits are applied after download; saved changes still encode the whole workspace; asynchronous plain-text drop cleanup is not scoped to a unique drag session. A live WebView can continue background work, and WebKit can retain process/cache memory after sleep. WebKit keyboard ownership conservatively holds Editing without inspecting DOM input focus.

No EventKit/Reminders integration exists in this baseline. Local Today/Inbox behavior is preserved; Reminders permission and synchronization testing is outside this implementation.
