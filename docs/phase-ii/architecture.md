# Phase II architecture and implementation order

## Discovery

SwiftPM now builds a macOS 26.0+ SwiftUI executable using AppKit and a single reusable WKWebView. SidePadApp owns the status item and routes Settings to the shared presenter. PanelController coordinates the NSPanel, EdgeTriggerMonitor and a CADisplayLink. Legacy floating is a detached panel. Edge activation and status menu actions exist. No registered system-wide key combination was found. WorkspaceView owns the rail, task rows and Today height measurement. PadStyle, PadMotion and the existing controls define visual and interaction rules.

WorkspaceStore validates the v4 preferences snapshot including tasks and sites. Today was a filter on todayDate. ThreadStore checks the library snapshot before Markdown changes and journals multi-file transactions. ThreadsCoordinator bridges edits with task batches. Thread IDs, checkpoint IDs and task UUIDs exist. Project context, resources, progress and export already have local views. AI Capture and attachments have separate confirmation paths. A fixture-tested Notion adapter exports a JSON block and has no connected UI. Reusing that whole export would expose local references.

## Dependency order

1. Lock the verified [main baseline](baseline.md). Isolate application presentation from edge geometry, retain the same SwiftUI hierarchy and verify focus, rapid transitions and hidden behavior.
2. Build the native editor against a binding. Introduce stable local dates, schedule history and classification on the existing task owner. Use separate Markdown bodies for dated writing and optional project notebooks.
3. Store a document body, its policy, authorization, queue and snapshots together. Validate local writes and stale instances before enabling remote writes. Keep new data additive. Check local-only boundaries and AI Capture context.
4. Implement the existing-page REST transport against the official versioned API, then integrate queued reconciliation, connection settings, destination review, conflict inspection and read-only linked pages. Exercise fake remotes and HTTP fixtures.
5. Connect project notebooks to reviewed handoffs and device-specific resource actions. Document independent Notion MCP authorization. No external service is required for local actions.
6. Rebuild, run the original and new suites, exercise the native UI with isolated fixtures, measure representative workloads and run independent security and acceptance reviews. Record gaps separately.

## Decisions

- **ADR 1 · Presentation.** Retain a passive panel and a standard titled window with a single hosted workspace. Changing the nonactivating style flag on a live panel is unreliable for focus. Two independent roots would split drafts, responder state and undo. Keep mode, visibility and legacy placement distinct.
- **ADR 2 · Text.** Native NSTextView with attributed presentation of plain Markdown preserves input-method, clipboard and undo integration. A web runtime adds a JS bridge and another focus and memory boundary. Existing text fields remain suitable for quick entry. Editor evaluation accompanies the implementation.
- **ADR 3 · Identity.** Keep one TaskItem per persistent action. Scheduled rows are references outside the Markdown byte stream. A checklist typed into prose is document-local. Use Gregorian civil days in the user's time zone. Never roll unfinished actions forward implicitly.
- **ADR 4 · Local ownership.** Existing task snapshots, attachments and Thread Markdown retain ownership. Small versioned document files avoid rewriting the whole library on a keystroke and avoid a database migration. Bind remote rights to individual documents, destinations and connections. Inheritance can suggest a mode but cannot grant upload permission. A project notebook is a deliberate sharing surface separate from project history.
- **ADR 5 · Sync.** Use internal integration credentials in Keychain and explicit mappings to existing pages. This avoids ambiguous page creation and an OAuth service. Compare a shared base with local and fresh remote values and verify writes. Prefer a visible conflict over guessing a merge. Use linked previews for unsupported pages.
- **ADR 6 · Agents.** Keep structured local exports, reviewed shared notebook text, Notion OAuth and device resources separate. Do not expose a new local server or let document text launch tools. Existing local preview and the official MCP endpoint cover the required workflow with fewer privileges.
