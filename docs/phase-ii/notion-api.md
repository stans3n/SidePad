# Notion connections and Markdown compatibility

**Scope as of 12 December 2026.** A SidePad daily document or project notebook can map to one existing Notion page. Local Only needs no account. Connecting a bot grants no document permission in SidePad. The production client uses deterministic REST calls. The original Thread JSON adapter requires injected test dependencies and has no production transport. No real Notion credential or workspace was used for verification.

## Connect a dedicated test workspace

1. In a workspace you control, create a **new empty leaf page** for synthetic tests. Give it a title in Notion. Keep child pages, databases and real data out of the test. Use a second test page for read-only and unsupported-content cases.
2. Open the [Developer portal](https://app.notion.com/developers/connections). Create an [internal connection](https://developers.notion.com/guides/connections-and-tokens/internal-connections) for that workspace using **API token** authentication. Under **Configuration**, select **Read content** for Linked Notion Page. Add **Update content** for Notion Sync. No user details, email, comments, agents or page creation capabilities are needed. See [connection capabilities](https://developers.notion.com/reference/capabilities).
3. In **Content access → Edit access**, grant only those test pages. Alternatively use **Add connections** on each page. Access to a parent also grants access to its children. Avoid sharing an entire project tree.
4. Use the regular SidePad app. The demo disables connections. In **Settings → Notion → Internal integration secret**, paste the token from **Configuration** and choose **Test & Connect**. Use **Test Connection** to recheck the stored token. Only the bot UUID is needed from [GET /v1/users/me](https://developers.notion.com/reference/get-self). This test alone cannot verify permission to update any particular page.
5. Open a new daily document or project notebook in SidePad. Press the storage status next to the notebook heading. Choose **Notion Sync**, paste the test page ID or its Notion link and select **Review Destination…**. Inspect the destination and the full body before choosing **Allow Sync**. For a different document and the second test page, choose **Linked Notion Page → Review Destination… → Link Read-Only**. Each page needs its own mapping. Existing private tasks, history, attachments and device resources remain outside the document body.
6. Use **Refresh Now** for a manual comparison. In a conflict, use **Compare Copies…**. For ambiguous or broad edits that keep returning to review, preserve a local copy and reconcile in Notion. SidePad refuses automatic whole-page rewrites.
7. To stop, use **Switch to Local Only… → Keep Local Only** or **Settings → Notion → Disconnect…**. Remote copies remain in Notion. A write already received by the server can still take effect. Check the test page after cancelling a request. Remove the page grant in Notion or rotate/revoke the token in the portal to revoke server-side access.

Keep the token out of chat, screenshots, logs, terminal history, documents and agent prompts. SidePad uses a nonsynchronizing, device-only macOS Keychain entry. If a credential is exposed, refresh it in the Developer portal and reconnect. See [Notion credential security](https://developers.notion.com/guides/authorization/credential-security).

## API decisions

| Official interface | SidePad behavior |
| --- | --- |
| [REST versioning](https://developers.notion.com/reference/versioning) and [changes by version](https://developers.notion.com/reference/changes-by-version) | Pin `Notion-Version: 2026-12-01` with explicit `markdown_version=v2`. Older compatibility fixtures use `2026-03-11` with v2. No beta flags. |
| [Connection types](https://developers.notion.com/guides/connections-and-tokens/overview) | Select an internal bot to limit access to chosen pages in one workspace. Personal tokens inherit the creator's access. OAuth supports user-by-user grants and public distribution, but adds a confidential code exchange and token lifecycle. SidePad runs no OAuth server. |
| [Page metadata](https://developers.notion.com/reference/page) and [retrieval](https://developers.notion.com/reference/retrieve-a-page) | `GET /v1/pages/{id}` checks the page identity, trash state and `last_edited_time`. A reported lock prevents editing. Modification time is a signal. The client also compares the SHA-256 of the exact body. The title and properties stay in Notion. |
| [Block children](https://developers.notion.com/reference/get-block-children) and [pagination](https://developers.notion.com/reference/pagination) | `GET /v1/blocks/{id}/children` checks types and text runs, including nested lists. Request 100 at a time and follow `has_more` with the opaque `next_cursor` as `start_cursor`. Reject cycles, duplicate IDs and malformed results. SidePad stops granting edit access above 20 list requests or 1,000 blocks per read. No block mutations. |
| [Markdown retrieval](https://developers.notion.com/reference/retrieve-page-markdown) | `GET /v1/pages/{id}/markdown?markdown_version=v2` reads one matching `page_markdown` result. The endpoint may truncate large pages or omit inaccessible blocks. Never fill gaps using partial text. Incomplete, unsafe or nonportable text is withheld from the preview. Other unsupported blocks can yield a safe text preview. Open the original for the complete page. |
| [Markdown updates](https://developers.notion.com/reference/update-page-markdown) | `PATCH /v1/pages/{id}/markdown` uses synchronous `insert_content` on an empty page or a single unique `update_content` edit elsewhere. No `replace_content`, legacy range edits, deletion authorization, asynchronous tasks or blanket replacement of a multiline page. |
| [Page creation](https://developers.notion.com/reference/post-page) | The API permits `POST /v1/pages` with `markdown` and a page or data source parent for internal connections. SidePad never calls it. Pre-existing IDs avoid duplicate page creation when a response is lost. |
| [Data sources](https://developers.notion.com/reference/query-a-data-source) | Databases are containers and data sources own schemas and queries. A query has its own cursor, result cap and incomplete status. SidePad does not search a workspace, enumerate databases, query data sources or edit properties. |
| [Notion MCP](https://developers.notion.com/guides/mcp/get-started-with-mcp) and [editing tools](https://developers.notion.com/guides/mcp/tools-pages-reference) | Codex can connect separately to the hosted MCP endpoint using OAuth. Agent edits appear as ordinary external changes on the next refresh. No REST credential is shared. |

## Content matrix

The [Markdown guide](https://developers.notion.com/guides/data-apis/working-with-markdown-content) and [Notion-flavored Markdown syntax](https://developers.notion.com/guides/data-apis/notion-flavored-markdown) describe more formats than SidePad accepts. This table describes the client policy and mock fixtures. Notion's live parser may normalize spacing, indentation or formatting and trigger review.

| Content | Policy |
| --- | --- |
| Chinese and English paragraphs, bold, italics, headings 1–4 | Eligible for exact verification. Separate blocks with a blank line. |
| Plain bullets, numbered lists and `- [ ]` / `- [x]` | Eligible. A checkbox in prose belongs to that document. A scheduled task row remains a separate local reference. |
| Nested list items | Eligible when returned as ordinary indented Markdown and supported child blocks. XML containers or excessive traversal require native editing. |
| Fenced code | Backtick fences must close. A code caption, protected data or XML-like tags can prevent sync. |
| Web links | Ordinary HTTP(S) links are text only. Local schemes, relative Markdown destinations, credentials, literal IPs and common intranet hosts are blocked. SidePad does not fetch link targets. |
| Media, files, attachments, embeds, databases, subpages, synced blocks, mentions, colored blocks, toggles and unknown blocks | No upload or automatic import. Keep the original in Notion and use the read-only link. |
| Truncated, inaccessible or warning-bearing results | No success or editable base. An empty withheld preview must never authorize clearing a local document. |

`NotionMarkdownPolicy.validate(_:)` checks the authorized body when binding and serializing. The client repeats the check. It refuses common local paths, protected references, recognizable secret patterns, private links and unsupported syntax. It can reject harmless examples. It cannot detect private facts manually copied into otherwise ordinary prose. Review the complete body before authorizing a destination. Do not paste credentials or sensitive notes into a synchronized body.

SidePad caps a body at 200,000 UTF-8 bytes and 4,000 lines, an encoded patch at 450,000 bytes, and one HTTP response at 2,000,000 bytes. These are local safety limits. Notion separately documents a 500 KB request limit and additional per-field limits.

## Concurrent edits and failures

1. Save locally, verify the current document grant and fetch the remote page. The library compares the local body, remote body and stored shared base. Divergent edits, an unsupported page or an unexpected empty remote need review.
2. Persist the outgoing intent before sending. Re-read metadata, blocks and Markdown immediately before writing. Require the same ID, revision and available modification time. Refuse repeated anchors, empty replacements of a document and edits covering an entire multiline page. Verify that applying the candidate edit locally reconstructs the intended text.
3. Notion can return HTTP 200 with parser warnings or partially apply a multi-edit command. Send one match, keep `allow_async` false and `allow_deleting_content` false on updates. Inspect the response and then read again. Compare UTF-8 bytes after normalizing CRLF and removing at most one final newline. Other whitespace differences need review.
4. The documented PATCH contract offers no atomic conditional revision check. Another writer can edit between reads or immediately after verification. A mismatch preserves the local body and requires a fresh comparison. A lost response, cancellation after submission, unexpected 202 or a 5xx write error can mean the server already saved it. Never blindly repeat a write. If verification is throttled, retain the intent and respect the requested delay.
5. The queue owns retries. [Notion request limits](https://developers.notion.com/reference/request-limits) currently vary by plan, with 180 or 600 requests per minute per connection plus a workspace budget. HTTP 429 and 529 carry a wait in seconds that can exceed a minute. Observe `Retry-After` or `additional_data.retry_after`. A blocked connection requires intervention. Retry transient reads with backoff. Recheck permissions for 401, 403 or 404 and compare fresh content on 409. See [status codes](https://developers.notion.com/reference/status-codes).

Requests use a fixed HTTPS API origin, an ephemeral URL session, no redirect following, no cookie or credential store, no response cache and no raw server diagnostics. Store the page UUID. A pasted known HTTPS page link is only an input convenience. The app constructs a fresh link for that UUID and attempts desktop opening when preferred, then falls back to the web URL. [Notion desktop link settings](https://www.notion.com/help/notion-for-desktop) can affect the result.

## Verification boundary and live checklist

`NotionDocumentTests` uses injected HTTP responses and synthetic credentials. `DocumentLibraryTests` exercises queue and storage behavior with an in-memory remote. `MemorySyncTests` covers the older adapter. These tests do not verify Keychain prompts, live grants, desktop URL handling, server-side transformation or actual field preservation in a real workspace.

With explicit authorization for the dedicated test workspace only, complete the setup above, then run the following checks.

- [ ] Write a bilingual paragraph, heading, list, checklist, simple HTTPS link and fenced code block in the empty test document. Wait for confirmation. Verify the page in Notion and verify the title stayed intact.
- [ ] Toggle one checklist item, then change a different paragraph in Notion. Refresh SidePad after each step. Check that both changes persist after relaunch.
- [ ] Edit locally offline, restart and reconnect. Verify exactly one final edit. Then change the same paragraph on both sides while offline. Inspect both versions before resolving the conflict.
- [ ] Add a complex block on the linked test page. Confirm a read-only state and open the original. Verify no upload and no attachment transfer.
- [ ] Revoke page access and refresh. Check for a sanitized error and intact local content. Disconnect with a queued change. Reconnect and verify that the old grant does not resume.
- [ ] Test desktop handling with and without Notion installed, including browser fallback. Use mocks for rate limits and interrupted requests to avoid intentionally stressing the live service.
