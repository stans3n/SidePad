# SidePad

SidePad is a local-first macOS workspace for daily writing, tasks and long-running projects. Use a regular window for longer sessions or attach the same workspace to a screen edge. Local planning, editing and project handoffs work without an account.

<img src="docs/adaptive-layout/screenshots/after-today.png" width="720" alt="SidePad daily plan with shared task rows and bilingual Markdown notes in the regular macOS window">

[Adaptive layout and native comparisons](docs/adaptive-layout/README.md) · [Phase II guide and verification](docs/phase-ii/README.md) · [Previous interface audit](docs/ui-audit/README.md)

## Key Features

- **Window and Edge.** Switch with ⌥⌘E, the rail or the menu bar. Keep the same document, selection and editor while moving between modes. [Window guide](docs/phase-ii/windows.md)
- **Today and Inbox.** Browse dates, reschedule a task, capture a note or file an idea in a project. Write Markdown with native checklist controls and local autosave. [Daily workspace](docs/phase-ii/daily-storage.md)
- **Threads.** Resume from the latest checkpoint, inspect resources on this Mac and preview a Markdown package before sharing it. [Agent Handoff and MCP](docs/phase-ii/agent-workflow.md)
- **Optional Notion.** Approve individual daily or project notebooks for two-way text sync or a read-only link to an existing page. Scheduled task rows, project history and attachments remain separate. [Connection and format limits](docs/phase-ii/notion-api.md)
- **Saved websites and AI Capture.** Reuse one WebKit view across sites. Submitting a provider request shares your input and selected attachment information. Saved project and task lists are withheld. Review each proposed action before applying it.

## Tech Stack & Architecture

Swift Package Manager builds the app using Apple frameworks. A single SwiftUI tree moves between a titled NSWindow and a nonactivating NSPanel. NSTextView handles marked text and Markdown editing. WorkspaceStore keeps existing task IDs, saved sites and preferences in UserDefaults. ThreadStore retains local Markdown, checkpoints and recovery journals. DocumentLibrary saves individual notebook snapshots under Application Support and verifies per-page grants before any sync. Provider credentials use macOS Keychain.

[Architecture decisions](docs/phase-ii/architecture.md) · [Thread Markdown and recovery](docs/threads/MARKDOWN_SCHEMA.md) · [Security review](docs/phase-ii/security.md)

## Installation & Usage

Both SidePad and V2 Demo require macOS 26.0 or later. Build with Xcode 26 or later and a macOS 26 or newer SDK. The package uses Swift 5 language mode.

```sh
sh scripts/build-threads-app.sh
open '.build/SidePad Threads.app'
```

A fresh installation opens a regular window. An existing workspace retains its edge mode. Click the menu bar icon to show or hide the workspace. Use the window sidebar or Edge rail to switch between Today, Tasks, Threads and saved websites. **⌃⌘S** toggles the sidebar when space permits. **Dock to Left** or **Dock to Right** attaches the workspace to the selected edge. In Threads, open or create a project, set a next step, and choose **Checkpoint** when you pause. Manual tasks and checkpoints work without an account or API key.

Use **⌘,** for Settings. In Window mode, use **Back** or **⌘[** to resume your previous page. Edge and floating panels share a separate settings window. Click a category or drag the glass slider and release over the category you want. The arrow keys move the selection when the control has focus. The language menu at the upper right offers System Default, English and 简体中文. This device preference leaves notes, website content, saved names and AI prompts unchanged.

In Tasks, choose the Inbox type with the plus menu. Use **Shift-Return** for a new line and **Return** to save. Completed items expand from their count. Scheduling a task leaves its deadline unchanged.

In Threads, press **⌘F** to find a project, **Return** to open the first match and **⌘[** to go back. **⌘S** saves a project draft. **⌘Return** saves an open checkpoint or submits a focused AI Capture field for review. Drag the bottom edge of a docked workspace to resize it. Today fits its content and has a separate width control.

To explore an isolated offline project library with Notion connections disabled, run the demo build.

```sh
sh scripts/build-threads-app.sh --demo-v2
open '.build/SidePad Threads V2 Demo.app'
```

Run `sh scripts/test.sh` for the Swift Testing suite. The default suite uses fixtures for external services. Live provider probes are opt-in.

## Verification status

The [macOS 26 layout report](docs/adaptive-layout/README.md) compares the new workspace with Phase II and documents the package and language checks. The [earlier acceptance report](docs/phase-ii/verification.md) includes native window screenshots, startup and memory samples, offline restart checks and a manual checklist. Notion behavior has been tested with mocks and HTTP fixtures. Live account access, desktop handoff, Windows edits, physical input methods and multi-display scenarios require separate verification.

## License

[MIT](LICENSE)
