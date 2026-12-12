# SidePad

**0.8.1 (build 11)** · macOS 26+ · English and 简体中文

SidePad keeps the day's tasks and Markdown notes together. Plan in a regular window, then press **⌥⌘E** to move the same workspace to the edge of the screen. Your draft, text selection and undo history travel with it. Daily planning, project checkpoints and handoffs work offline without an account.

<img src="docs/acceptance-0.8.1/screenshots/after-today.png" width="720" alt="SidePad showing today's tasks beside a Markdown notebook with English and Chinese text">

[Edge panel](docs/acceptance-0.8.1/screenshots/after-edge-left.png) · [Projects](docs/acceptance-0.8.1/screenshots/after-project-wide.png) · [Dark mode in Chinese](docs/acceptance-0.8.1/screenshots/after-today-zh-dark.png) · [Before and after](docs/acceptance-0.8.1/README.md)

## What's new in 0.8.1

- **Plan for the date on screen.** Browse to tomorrow and choose **Add Task…**. The [task sheet](docs/acceptance-0.8.1/screenshots/after-add-task.png) keeps that date even across midnight. Switch to Today, Inbox or another date before saving.
- **See what remains.** Only tasks count toward progress. A day with just notes or links shows no completion message. When the last task is done, you can [reveal completed tasks](docs/acceptance-0.8.1/screenshots/after-all-done.png) for that day without changing your preference.
- **Pick up where you were typing.** Cancel either Add sheet to return to the same task field or notebook selection. Website previews use local data while you type. Correcting the address clears the error immediately, and a blank name defaults to the domain.
- **Make room for writing.** The [narrow notebook](docs/acceptance-0.8.1/screenshots/after-today-small.png) puts storage status and **Aa** on one line. Use **Aa** for formatting and Markdown source. Wider notebooks show the toolbar. The default body text is 14 pt with 3 pt of extra line spacing.
- **Move between sites.** A thin [loading indicator](docs/acceptance-0.8.1/screenshots/after-web-progress.png) leaves the first row of the page accessible. SidePad keeps up to two web views in memory to preserve input, scroll position and navigation history when you switch back.
- **Recognize the same controls throughout the app.** The window sidebar, panel rail, [settings](docs/acceptance-0.8.1/screenshots/after-settings-inline.png) and creation sheets share typography, icons and interaction states. A new [paper-and-tab icon](docs/acceptance-0.8.1/screenshots/after-icons.png) identifies SidePad in Finder and the menu bar.

## Build and run

Use Xcode 26 or later with the macOS 26 or newer SDK. Save any temporary input and quit SidePad before replacing a running copy. Run these commands from the repository root.

```sh
sh scripts/build-threads-app.sh
open .build/SidePad.app
```

The script builds a Release app with an ad hoc signature for this Mac. It verifies the bundled language files and icons after moving the staged app, checks for a running instance and archives previous main bundles under `.build/SidePad-Archives/`. To check the build without replacing the installed copy, run `sh scripts/build-threads-app.sh --verify-only`.

To try sample projects in a separate offline library with Notion connections disabled, build the demo instead.

```sh
sh scripts/build-threads-app.sh --demo-v2
open '.build/SidePad Threads V2 Demo.app'
```

## Using SidePad

### Window and panel

A new workspace starts in a regular window. Click the control next to the traffic lights to hide the entire sidebar. Pause just inside the left edge to [peek at navigation](docs/acceptance-0.8.1/screenshots/after-peek.png) without resizing the editor. Choose a destination, move away or press Escape to dismiss it. Click the control again to keep the sidebar open.

Click the menu bar icon to show or hide SidePad. Right-click it to choose a page, a saved website or a docking side. Drag the grip below the panel controls to float the panel. **Pin** keeps a docked panel open. **Always on Top** controls window layering. The mode switch, **Add** and **Settings** stay at the bottom while the site list scrolls.

In the regular window, Settings opens over your current page. Docked and floating panels use a separate settings window. Choose **System Default**, **English** or **简体中文** in the language menu. Changing the interface language leaves your notes, site names and AI prompts intact.

### Tasks, projects and websites

- In **Tasks**, use the Inbox type picker to save a task, note, idea, link or unsorted text. Scheduling a task leaves its deadline unchanged. [Daily workspace and storage](docs/phase-ii/daily-storage.md)
- In **Projects**, choose **New Project…**, set a next step and save a **Checkpoint** when you pause. The bottom action adds a task to the selected project or to the Inbox when no project is selected. Use **Resume Workspace** to reopen mapped resources and **Agent Handoff** to preview a Markdown export. [Project workflow](docs/phase-ii/agent-workflow.md)
- Click the selected website again to open navigation, refresh, sleep and site settings. Right-click a sleeping site to edit it without waking it. Opening a third site, putting a page to sleep or running low on memory can discard unsent form input.

### Keyboard shortcuts

| Shortcut | Action |
| --- | --- |
| ⌥⌘E | Switch between the regular window and panel |
| ⌃⌘S | Show or hide the window sidebar |
| ⌘N / ⌥⌘N | Add a task or website from the File menu, even with the sidebar hidden |
| ⌥⌘← / ⌥⌘→ | Browse the previous or next daily plan |
| Return / ⇧Return | Save an inline task or insert a new line |
| ⇧⌘X | Toggle a Markdown checklist item |
| ⌃⌘W | Open controls for the current website |
| ⌘, / ⌘[ | Open Settings or go back from inline Settings or a project |
| ⌘F / Return | Find a project and open the first match |
| ⌘S / ⌘Return | Save a project draft or an open checkpoint |

## Local data and optional services

- **Local storage.** The bundle ID remains `local.SidePad`. The app reads existing `SidePad.workspace.v4` snapshots. Page selection, panel dimensions and hide delay now save separately, so adjusting them no longer re-encodes all tasks. Project files retain the internal Threads format. [Markdown format and recovery](docs/threads/MARKDOWN_SCHEMA.md)
- **Notion.** Authorize individual daily or project notebooks for two-way text sync or link an existing page for read-only access. Notebook text includes handwritten checklists. Scheduled task rows, project history and attachments stay separate. [Setup and format limits](docs/phase-ii/notion-api.md)
- **AI Capture.** Press **⌘Return** in the focused capture field to request a proposal. Online providers receive the submitted text, selected attachment information and date context. SidePad withholds the saved project and task lists. Review each proposal before applying it. [Data handling](docs/phase-ii/security.md)
- **Websites.** Saved sites use the app's standard WebKit data store. The two-view limit concerns live pages. SidePad does not copy form contents into the workspace snapshot.

## Verification

The 0.8.1 run on macOS 26.7.3 recorded **275 passing tests across 30 suites** and **2 skipped live provider checks**. Native probes exercised windows, panels, keyboard input, offline websites and restart recovery using isolated data.

Switching pages, dragging the hide-delay slider and resizing the panel triggered **zero full task snapshot encodes** at 100, 1,000 and 5,000 tasks. The table shows median times from the second Release run with 5,000 synthetic tasks, six open tasks on today's plan and the completed group collapsed.

| Operation | 0.8.0 | 0.8.1 |
| --- | ---: | ---: |
| Switch between Today and Tasks in quick succession | 189.92 ms | 91.49 ms |
| Drag the hide-delay slider through six positions | 530.53 ms | 19.39 ms |
| Resize a docked panel by 12 pt | 259.77 ms | 19.68 ms |

Each row covers 12 actions per version, including synchronous layout and display work. Rapid page switches in smaller libraries showed mixed results across the two runs. Keeping a second website alive added about 36.5 MiB of WebContent memory in the offline sample.

[Performance and methodology](docs/acceptance-0.8.1/performance.md) · [Test log](docs/acceptance-0.8.1/checks/tests.txt) · [Native checks and remaining risks](docs/acceptance-0.8.1/README.md) · [Package checks](docs/acceptance-0.8.1/checks/package.txt)

Run the Swift Testing suite and native Release checks in a logged-in macOS session. Keep the demo window in front during the UI probe.

```sh
sh scripts/test.sh
SIDEPAD_PROBE_CONFIGURATION=release sh scripts/phase-ii-probe.sh after
```

The default suite uses service fixtures. Physical input method candidate selection, VoiceOver speech, multiple displays, live Notion round trips and signed-in sites still need separate verification.

## Development

Swift Package Manager builds the app in Swift 5 language mode. A single SwiftUI workspace moves between an AppKit window and panel. The Markdown editor uses NSTextView. To regenerate the [icon assets](Brand/), run `swift scripts/render-brand.swift`.

[Architecture](docs/phase-ii/architecture.md) · [Window guide](docs/phase-ii/windows.md) · [0.8 interaction checks](docs/interaction-0.8/README.md) · [Adaptive layout](docs/adaptive-layout/README.md) · [Phase II verification](docs/phase-ii/verification.md) · [Earlier UI audit](docs/ui-audit/README.md)

## License

[MIT](LICENSE)
