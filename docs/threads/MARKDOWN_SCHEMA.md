# Thread Markdown schema, version 1

Thread metadata and narrative context live in `Application Support/SidePad/Threads/`. The application resolves the current user's Application Support directory through Foundation. Tests supply a separate temporary directory. Each Thread uses a stable `<lowercase-UUID>.md` filename. Titles can change without renaming files. Existing uppercase UUID filenames also load; their original paths are retained.

Tasks do **not** live in these Markdown files. Their stable identity, Thread association, parent Task, completion, dates, and priority stay in the existing `WorkspaceStore` task persistence. Markdown is not imported as a second task checklist database.

## Document example

```markdown
---
schema_version: 1
id: "0ce22efb-0fd2-4932-a358-cc887ac42a3d"
parent_id: null
title: "SidePad Development"
status: active
created_at: "2026-10-18T00:00:00.000Z"
updated_at: "2026-10-18T00:00:00.000Z"
last_activity: "2026-10-18T00:00:00.000Z"
---

# SidePad Development

## Summary
Develop a lightweight macOS edge workspace.

## Current State
Threads prototype is in development.

## Next Action
Review nested task creation.

## Blockers

## Resume Point
Continue in the Threads prototype worktree.

## Notes
### Design decision
Project memory and task state have separate owners.

## Progress History
- 2026-10-18: Started the prototype.

## Linked Resources
- [Repository](https://example.com/sidepad)
```

## Frontmatter

Required keys are `schema_version`, `id`, `title`, `status`, `created_at`, and `updated_at`. The schema version is the unquoted integer `1`. `id` must be a UUID matching the filename. `title` must be a nonempty single line. `status` is `active`, `paused`, `completed`, or `archived`.

`parent_id` may be missing or `null` for a root Thread, or a UUID of an existing Thread in the same directory. `last_activity` may be omitted in older documents, in which case it takes `updated_at`. New documents include both fields. Timestamps must be real Gregorian calendar dates in ISO 8601 format with seconds and a timezone (`Z` or `±HH:MM`); fractional seconds are accepted. Changed timestamps are written at millisecond precision. Store publications use values parsed back from the canonical files, so consumers should capture the post-commit records for undo/stale-state comparisons.

The parser intentionally supports a safe **scalar subset of YAML**, without a YAML dependency:

- Unindented identifier keys; one scalar value per line.
- JSON-compatible double-quoted strings, single-quoted strings with `''` escapes, simple plain scalars, `null`, and `~`.
- Blank lines, comment lines beginning with `#`, and inline comments separated from a scalar by whitespace.
- Unknown scalar metadata keys are retained exactly.

Duplicate keys, unsupported schema versions, invalid required values, lists/maps, anchors/aliases, tags, block scalars, nested metadata, and multiline scalar syntax are rejected. Quote titles or values containing YAML punctuation. This is a documented subset, not a general-purpose YAML implementation. Files must be UTF-8, regular files rather than symlinks, and no larger than 5 MiB in this prototype.

IDs must be unique, parents must exist, and the graph must have no cycles. A filename mismatch, malformed document, orphan, or cycle makes the collection read-only until repaired and successfully reloaded. A failed reload keeps the last valid in-memory collection; malformed files are never silently discarded or overwritten.

## Narrative editing and preservation

The eight exact level-two headings in the example map to editable narrative fields. Sections may be omitted; editing a missing field adds its section. Duplicate known headings are rejected. Level-one and level-two headings delimit sections, while level-three and deeper headings remain part of a field. Fenced code blocks may contain heading examples.

Use `###` or deeper headings inside a field and close code fences. Before saving, the serializer parses its result again and verifies that each narrative field survives. Input that would turn part of Notes into another top-level section, or swallow following sections with an unclosed code fence, is rejected before any file changes.

Existing source text is retained in memory with metadata and section ranges. A no-op edit returns the exact original text. Changes replace only the affected known metadata scalar or narrative section, preserving unrelated prose, unknown fields and sections, comments, heading formatting, and existing line endings. The optional `# Title` heading is authored prose: renaming a Thread updates frontmatter and intentionally leaves that heading alone. The frontmatter title is canonical.

Field editors omit blank newline separators at the edges of a section. Interior whitespace, Markdown, code, and indentation are retained. Existing unrelated content is never regenerated into the application's default template.

## Structured progress events

`Progress History` remains the original free-form Markdown field. Existing text is not parsed into events, assigned guessed timestamps, or rewritten during migration. A document without structured history has no additional section and loads an empty event array. The frontmatter version remains `1`: the optional `## Progress Events` section is an additive extension that older builds preserve as an unknown section.

After a confirmed event, its owning Thread contains one JSON code fence under that exact heading:

````markdown
## Progress Events
```json
{
  "schema_version": 1,
  "events": [
    {
      "id": "6D457264-B6C7-4F93-964B-A93898449514",
      "timestamp": "2026-10-23T03:45:12.123Z",
      "summary": "V2 finished; accuracy is still unverified.",
      "source": "manual",
      "task_id": "32CB20D0-0BF4-4DFC-8693-8B2357259DF9",
      "task_title": "Compare B0 and V2",
      "task_completed": false,
      "raw_input": "V2 跑完了，明天对比 B0。",
      "snapshot": {
        "current_state": "V2 finished",
        "next_action": "Compare the saved B0 and V2 results",
        "blockers": "Accuracy not checked",
        "resume_point": "Open the saved result"
      }
    }
  ]
}
```
````

The event envelope requires exactly `schema_version: 1` and `events`. An event requires its UUID, timestamp, summary, source and snapshot. The four snapshot strings are required even when empty. `task_id`, `task_title`, `task_completed`, and `raw_input` may be absent or null. Task title/completion metadata needs a task UUID. Unknown fields, unsupported versions/sources, wrong types, invalid dates, duplicate UUIDs within one history, missing fences, and extra prose inside the structured section are rejected. A malformed event fails the collection reload while preserving the previous valid in-memory state and the original external bytes.

The supported sources describe how an event was accepted: `manual`, `ai_confirmed`, or `task_change`. Pending AI proposals are never persisted as progress events. Confirmation records the user's acceptance, not independent verification of the claim. Summaries and each snapshot field have a 10,000-character limit; raw input has a 64 KiB UTF-8 limit. NUL characters are rejected. A history supports at most 10,000 events, within the existing 5 MiB Markdown file limit. Timestamps are real ISO 8601 dates with a timezone, in years 0001–9999; new event timestamps are normalized to milliseconds and serialize without fractional drift.

The snapshot records the four context fields **at the event's time**. Later context edits do not alter earlier snapshots. Task IDs and title/completion values are historical references, not current task records: deleting, renaming, or moving a live task does not invalidate its recorded progress. Current task state remains solely in `WorkspaceStore`. A standalone task can retain its events in that existing task record; linked progress uses its Thread's Markdown. Timeline projection combines histories by task UUID and deduplicates event UUIDs. A conflict's Save Local Copy can preserve the same evidence IDs in another Thread when their full event values are identical. Repeated IDs within one history, or different event values sharing an ID across Threads, are rejected; a timeline never silently chooses between conflicting copies.

Appending an event rewrites only the structured section and the explicitly changed Thread fields. The previous `Progress History`, unrelated prose, comments and line endings survive. An unchanged document reuses its parsed record and original bytes during a batch, avoiding repeated JSON decoding of long histories; disk-byte conflict checks still run. The 5,000-event storage test exercises create, restart, append, and no-op commits and checks that no-op operations leave modification times and bytes unchanged.

## External edits and conflict resolution

Use **Open Markdown** to open the UUID file in an external editor. Manually editable fields include title, status, parent UUID, timestamps, and narrative sections. Preserve the UUID/filename identity and schema version. To add a file manually, generate a new UUID, use it both in its filename and `id`, and provide the required fields. Removing a parent requires moving/removing its children first.

Choose **Reload** after external edits. There is no filesystem watcher in the prototype. Saving compares the directory's current Markdown file names and bytes against the last successful load/commit, checks again before mutations, and checks individual target files immediately before writes. An added, removed, or changed document refuses a stale save. The detail editor retains the unsaved local draft and offers explicit reload or saving its modeled fields as a new local copy. A local copy gets a new UUID; the original file and its unknown sections remain intact. Fix a malformed external file before reloading it.

This is optimistic conflict detection, not an exclusive lock on every external editor. A noncooperating process writing in the tiny interval between the final comparison and atomic replacement cannot be made fully serializable by this prototype. Avoid simultaneous editing of the same file in two applications during a save.

## Atomic writes, rollback, and interrupted transactions

`ThreadStore.commit` validates the complete target collection and renders/parses changed documents before touching canonical files, reusing cached parses for records whose bytes and values are unchanged. Each changed file is replaced atomically. Before a batch, the store writes a hidden `.thread-transaction-<UUID>/` directory containing:

- `manifest.json`: affected filenames and whether each existed before/after.
- `before/`: exact original bytes for affected existing files.
- `after/`: proposed bytes for affected files that should exist afterward.

A normal I/O failure rolls back completed mutations, including deleted files and newly created files, then removes the journal. The model is published only after the whole batch succeeds. Undo can use a collection snapshot to remove files created by a prior batch. Tests inject a failure after a replacement and deletion to verify byte-for-byte restoration.

Rollback checks that each current file still contains this transaction's own output. It will **not** replace a newer external edit. If rollback cannot safely complete, backups remain and the store becomes read-only. The same protection applies after process termination: any pending transaction directory blocks loading/writing on restart. Per-file writes are atomic, but a multi-file batch is not crash-atomic. Thread Markdown plus `UserDefaults` task persistence is also not a crash-atomic cross-store transaction.

Recovery is manual in this prototype:

1. Quit SidePad and copy the pending transaction directory somewhere safe.
2. Review `manifest.json`, `before/`, `after/`, and the current files. Preserve any later external edits before reconciling them.
3. Restore the intended complete state. To roll back, restore affected originals from `before/`; for entries with `existed_before: false`, remove the corresponding new canonical file only after checking it has no later work. Leave unrelated files alone.
4. Check parent references and UUID filenames, then remove the resolved transaction directory and reopen/reload SidePad.

The app never guesses whether to discard post-crash or concurrent external edits.
