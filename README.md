# SidePad

SidePad is a local-first macOS workspace for daily writing, tasks and long-running projects. Use a regular window for longer sessions or attach the same workspace to a screen edge. Local planning, editing and project handoffs work without an account.

<img src="docs/acceptance-0.8.1/screenshots/after-today.png" width="720" alt="SidePad daily plan with shared task rows and bilingual Markdown notes in the regular macOS window">

[0.8.1 screenshots, tests and performance](docs/acceptance-0.8.1/README.md) · [0.8 interaction checks and screenshots](docs/interaction-0.8/README.md) · [0.7 adaptive layout](docs/adaptive-layout/README.md) · [Phase II guide and verification](docs/phase-ii/README.md) · [Previous interface audit](docs/ui-audit/README.md)

## Key Features

- **Window and Edge.** Switch with ⌥⌘E, the rail or the menu bar. Keep the same document, selection and editor while moving between modes. [Window guide](docs/phase-ii/windows.md)
- **Today and Inbox.** Browse dates, reschedule a task, capture a note or file an idea in a project. Write Markdown with native checklist controls and local autosave. [Daily workspace](docs/phase-ii/daily-storage.md)
- **Projects.** Resume from the latest checkpoint, inspect resources on this Mac and preview a Markdown package before sharing it. [Agent Handoff and MCP](docs/phase-ii/agent-workflow.md)
- **Optional Notion.** Approve individual daily or project notebooks for two-way text sync or a read-only link to an existing page. Scheduled task rows, project history and attachments remain separate. [Connection and format limits](docs/phase-ii/notion-api.md)
- **Saved websites and AI Capture.** Keep independent WebKit sessions for the current and most recent site. Sleep, deletion and memory pressure release inactive pages. Submitting a provider request shares your input and selected attachment information. Saved project and task lists are withheld. Review each proposed action before applying it.

## Tech Stack & Architecture

Swift Package Manager builds the app using Apple frameworks. A single SwiftUI tree moves between a titled NSWindow and a nonactivating NSPanel. NSTextView handles marked text and Markdown editing. WorkspaceStore keeps existing task IDs, saved sites and preferences in UserDefaults. ThreadStore retains local Markdown, checkpoints and recovery journals. DocumentLibrary saves individual notebook snapshots under Application Support and verifies per-page grants before any sync. Provider credentials use macOS Keychain.

[Architecture decisions](docs/phase-ii/architecture.md) · [Thread Markdown and recovery](docs/threads/MARKDOWN_SCHEMA.md) · [Security review](docs/phase-ii/security.md)

## Installation & Usage

Both SidePad and V2 Demo require macOS 26.0 or later. Build with Xcode 26 or later and a macOS 26 or newer SDK. The package uses Swift 5 language mode.

```sh
sh scripts/build-threads-app.sh
open .build/SidePad.app
```

The main build uses Release and an ad hoc signature for this Mac. Save temporary input and quit SidePad before replacing it. The script verifies the staged app, checks for a running instance and archives older main bundles under `.build/SidePad-Archives/`. Use `sh scripts/build-threads-app.sh --verify-only` to check a build without replacing an app. The product ID remains `local.SidePad`.

A fresh installation opens a regular window. An existing workspace retains its edge mode. Click the menu bar icon to show or hide the workspace. Use the window sidebar or Edge rail to switch between Today, Tasks, Projects and saved websites. Use the button next to the traffic lights or **⌃⌘S** to hide or show the whole sidebar at any width. When hidden, pause just inside the left edge for a temporary sidebar. Choose a destination, move away or press Escape to dismiss it. Click the button again to keep it visible. **Dock to Left** or **Dock to Right** attaches the workspace to the selected edge. In Projects, open or create a project, set a next step, and choose **Checkpoint** when you pause. Manual tasks and checkpoints work without an account or API key.

In the regular window, **⌘N** adds a task and **⌥⌘N** adds a website from the File menu, even with the sidebar hidden. The task sheet starts on the date you’re viewing in the daily plan. Choose Today, Inbox or a different date before saving. In a narrow notebook, **Aa** opens formatting and Markdown source controls.

Use **⌘,** for Settings. In Window mode, use **Back** or **⌘[** to resume your previous page. Edge and floating panels share a separate settings window. Click a category to select it. With the control focused, use Left, Right or Space. The language menu at the upper right offers System Default, English and 简体中文. This device preference leaves notes, website content, saved names and AI prompts unchanged.

Click a selected website again or press **⌃⌘W** for website controls. Right-clicking a sleeping site opens its settings without waking it. Use the sidebar’s top area to drag a window, or the short grip below the panel controls to detach a panel. **Expand into Window**, **Add** and **Settings** stay at the bottom.

In Tasks, choose the Inbox type with the plus menu. Use **Shift-Return** for a new line and **Return** to save. Completed items expand from their count. Scheduling a task leaves its deadline unchanged.

In Projects, press **⌘F** to find a project, **Return** to open the first match and **⌘[** to go back. **⌘S** saves a project draft. **⌘Return** saves an open checkpoint or submits a focused AI Capture field for review. Drag the bottom edge of a docked workspace to resize it. Today fits its content and has a separate width control.

To explore an isolated offline project library with Notion connections disabled, run the demo build.

```sh
sh scripts/build-threads-app.sh --demo-v2
open '.build/SidePad Threads V2 Demo.app'
```

Run `sh scripts/test.sh` for the Swift Testing suite. The default suite uses fixtures for external services. Live provider probes are opt-in.

## Verification status

The [0.8.1 report](docs/acceptance-0.8.1/README.md) includes native before-and-after screenshots, Release measurements and outstanding verification. Rebuild the artwork in `Brand/` with `swift scripts/render-brand.swift`. The [macOS 26 layout report](docs/adaptive-layout/README.md) compares the new workspace with Phase II and documents the package and language checks. The [earlier acceptance report](docs/phase-ii/verification.md) includes native window screenshots, startup and memory samples, offline restart checks and a manual checklist. Notion behavior has been tested with mocks and HTTP fixtures. Live account access, desktop handoff, Windows edits, physical input methods and multi-display scenarios require separate verification.

## License

[MIT](LICENSE)
