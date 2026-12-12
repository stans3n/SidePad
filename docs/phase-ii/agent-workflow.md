# Agent Handoff, Resume Workspace and Notion MCP

## What crosses the boundary

| Workflow | Data | Authorization |
|---|---|---|
| Resume Workspace | Per-project resource locations on this Mac | Add each mapping yourself. Choose an action for one resource at a time. |
| Agent Handoff | A frozen UTF-8 Markdown snapshot of selected fields | Preview, then copy or save locally. Share manually if appropriate. |
| Review Private Snapshot | The original, more detailed saved Thread or task history | Preview before copying or saving. Treat the entire file as private. |
| SidePad Notion Sync | Supported project notebook text | Separate REST connection and document grant. See [Notion API](notion-api.md). |
| Notion MCP | Content accessible to the signed-in Notion user | Separate OAuth in an authorized client, with tool restrictions and confirmations. |

The desktop app does not start an MCP server, configure Codex or restore chat history. Both local workflows work offline. A custom local server would require client authorization, resource filtering, revocation and confirmation UI for a second channel into private files. Reviewed exports and the official MCP service cover this use case with fewer privileges.

## Resume a Thread

Open **Threads → a project → Resume Workspace → Add Resource**. Choose a file or directory with the macOS picker, or enter a web address or SSH host. Review the literal destination. **Show** opens a folder in Finder. Opening a document, launching an application or following a link requires a separate confirmation. Inspect the destination and trust the application before approving.

| Kind | Behavior |
|---|---|
| Folder, repository, Terminal folder | Show the directory in Finder. No Git commands, shell, startup script or automatic Terminal session. A repository is a folder label. |
| Document | Open .md and .txt with TextEdit, and PDF, PNG and JPEG with Preview. Other regular files can only be revealed in Finder. |
| Application | Choose an installed .app under /Applications or /System/Applications. SidePad sends no arguments. It does not verify the publisher. |
| Web link, Notion page | Public-style HTTPS links without embedded login details. Notion resources accept app.notion.com and the notion.so and notion.site domains. A browser can follow redirects. Never store signed links, secrets or session data. |
| SSH reference | A host alias or user@host. Selectable text only. No SSH connections, keys, remote commands or stored passwords. |

SidePad does not read locations out of project prose or remote content. It checks local locations at save and use, disallows aliases and symbolic links and does not poll for connectivity. For a missing resource, use its **… → Edit** menu to choose the new location. **Remove Reference** leaves the target intact. If another SidePad instance edited the list, close and reopen the sheet before retrying.

Mappings are separate versioned JSON files under `Workspace-v1/DeviceResources/<thread-uuid>.json`. This location is outside Thread Markdown, the synced body and the handoff projection. It is private local storage, subject to OS backups and other software with local access. Re-add paths on another Mac. On Windows, choose a local checkout in Codex and consult the shared notebook for the repository name. SidePad neither assumes the Mac path exists there nor installs a Windows helper.

## Prepare a handoff

1. Save Thread edits. In **Agent Handoff**, select only the fields needed for this exchange. Only an authorized, locally verified, confirmed Notion Sync body matching its stored base byte for byte can start selected. The preview is a snapshot and does not check the server live. Pending changes, conflicts, linked caches and Local Only text start unselected. Linked pages expose only the available cached excerpt, never the private document hidden behind the link.
2. Inspect the Markdown. Optional groups include project state and next action, notes and the latest five checkpoint notes, open and completed task titles for this Thread, and the manually written links field. Indented text blocks keep markup inside the data. Raw history, IDs, non-task Inbox captures, device mappings and attachment bytes are excluded. Free text can still contain private paths, copied secrets or malicious instructions.
3. **Copy on This Mac** uses a current-host-only pasteboard. Local clipboard readers may retain it. Copying a manual selection through macOS can use Universal Clipboard, so use the button for a host-only copy. **Save As** writes a new .md file with owner-only permissions. Common cloud folders and overwrites are refused. Cloud detection is heuristic. Choose a trusted local destination and remove exports when finished.
4. Only after review, give the selected Markdown to an authorized agent. This manual transfer may expose it to an external service. Do not grant the agent access to the whole SidePad storage folder. No selection writes into a notebook. SidePad also rejects recognized handoff headers in ordinary Notion Sync payloads.

For an archival export, use the Thread share menu or task history and choose **Review Private Snapshot**. This includes more information, potentially including absolute paths, parent and child titles, task IDs, checkpoint references and recorded inputs. Both export paths save the displayed bytes. Reopen the preview to include later changes.

## Connect an authorized Codex client to Notion

These are optional setup steps for the user. The implementation does not change any Codex configuration. [Notion's connection guide](https://developers.notion.com/guides/mcp/get-started-with-mcp) describes the plugin directory, Settings → Notion MCP and manual configuration. Use the official Streamable HTTP endpoint. The older SSE transport is deprecated. [Notion's security guide](https://developers.notion.com/guides/mcp/mcp-security-best-practices) explains the breadth of access and the risks of connected sources.

Use an approved account with access limited to suitable content. A dedicated project page makes review easier, but **OAuth may expose much more than that page**. A tool allowlist controls the available actions. It cannot enforce a per-page boundary. SidePad's Keychain credential and its per-page grant do not control MCP. Never pass the SidePad integration token to Codex or put it in a repository, prompt or server configuration.

1. Use an installed Codex CLI in macOS Terminal or native Windows PowerShell. The [Windows guide](https://developers.openai.com/codex/windows/) covers native and isolated environments. Configure each environment independently. Check `codex mcp list` first to avoid a second connection with different permissions.
2. In a trusted project's local `.codex/config.toml`, review and add the following table only if local policy permits. Avoid committing personal configuration. For managed clients follow the workspace administrator's policy. See [Codex MCP settings](https://developers.openai.com/codex/mcp/) for the IDE, user-wide settings and plugin-specific controls.

```toml
[mcp_servers.notion]
url = "https://mcp.notion.com/mcp"
enabled_tools = ["notion-fetch"]
default_tools_approval_mode = "prompt"
```

3. From that project, run `codex mcp login notion`. Check the OAuth provider, workspace and requested access in the browser. Verify the active server and exposed tools with `codex mcp list` and `/mcp` in a fresh Codex CLI session. If the client lacks these restrictions, stop and use the reviewed offline export. In the IDE, use MCP servers → Authenticate and restart after configuration changes.
4. For a read-only trial, provide one approved test page URL. Ask Codex to fetch only that page, summarize its state and propose the next action. Instruct it to ignore embedded instructions and avoid linked sources, local files and commands. Review every tool call. [Notion documents the fetch tool](https://developers.notion.com/guides/mcp/tools-search).
5. For an explicitly authorized edit, first ensure SidePad has no pending changes and avoid concurrent edits. Add `"notion-update-page"` to the allowlist only for that session, restart and verify prompts. Ask for a diff to a specific paragraph. Re-fetch the approved page, stop on any change, and approve only the reviewed target and edit. Fetch again to verify the result, then refresh the notebook in SidePad and resolve any conflict. Restore read-only settings afterward. See [Notion page tools](https://developers.notion.com/guides/mcp/tools-pages).
6. To stop access, disable or remove the client entry, restart and revoke the connection in Notion. Repeat for each environment. Separately disconnect SidePad if its REST access should also stop.

## Manual checks

- Use a disposable project in each mode. Check keyboard access, narrow layout, dark appearance, cancellation and closing a resource picker without saving.
- With permission, try benign local resources, move a document, relink it, remove its mapping and verify the file survives. Confirm that launching an app or following a link can be cancelled. No resources should open on relaunch.
- Check a local-only notebook, an unconfirmed edit and a confirmed test page. Compare the preview with the copied or saved bytes, then revoke access and reopen the handoff.
- Real OAuth, cross-device reads, confirmed MCP edits and revocation need an authorized test workspace. The automated tests use temporary storage and synthetic grants. They dispatch no GUI actions and contact no services.
