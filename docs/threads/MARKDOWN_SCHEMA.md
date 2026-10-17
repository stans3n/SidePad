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

## External edits and conflict resolution

Use **Open Markdown** to open the UUID file in an external editor. Manually editable fields include title, status, parent UUID, timestamps, and narrative sections. Preserve the UUID/filename identity and schema version. To add a file manually, generate a new UUID, use it both in its filename and `id`, and provide the required fields. Removing a parent requires moving/removing its children first.

Choose **Reload** after external edits. There is no filesystem watcher in the prototype. Saving compares the directory's current Markdown file names and bytes against the last successful load/commit, checks again before mutations, and checks individual target files immediately before writes. An added, removed, or changed document refuses a stale save. The detail editor retains the unsaved local draft and offers explicit reload or saving its modeled fields as a new local copy. A local copy gets a new UUID; the original file and its unknown sections remain intact. Fix a malformed external file before reloading it.

This is optimistic conflict detection, not an exclusive lock on every external editor. A noncooperating process writing in the tiny interval between the final comparison and atomic replacement cannot be made fully serializable by this prototype. Avoid simultaneous editing of the same file in two applications during a save.

## Atomic writes, rollback, and interrupted transactions

`ThreadStore.commit` validates the complete target collection and renders/parses every document before touching canonical files. Each changed file is replaced atomically. Before a batch, the store writes a hidden `.thread-transaction-<UUID>/` directory containing:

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
