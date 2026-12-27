# Codex app-server

The connection test sends `initialize` with Dexy’s client identity, reads the server version from the returned user agent, and acknowledges with the `initialized` notification. App-server exchanges one JSON object per WebSocket text frame. It omits the `jsonrpc` field. Requests correlate with replies through integer or string IDs, while server notifications and requests arrive on the same connection.

Foundation supplies JSON encoding and Apple platform WebSocket framing. On Linux, WebSocketKit supplies framing for the same DexyCore transport contract. The Codex connection handles its versionless envelopes directly. The evaluated [ChimeHQ JSONRPC parser](https://github.com/ChimeHQ/JSONRPC/blob/0.9.2/Sources/JSONRPC/Protocol.swift) requires the standard `jsonrpc` field on incoming frames.

The transport creates its ephemeral system-proxy URL session on first use and shares it across independent sockets. Explicit proxies have their own URL sessions. A session closes its socket and any active history or file readers when it ends. These short-lived readers discard unsolicited events.

## Browser sessions

The Swift web executable runs the same `LiveSession` and plugin projection as the native app. A browser connects to `/ws` and requests Dexy operations such as `open`, `send`, `stop` and `preview`. Only the Swift backend speaks app-server. Each browser connection can own a session and a list connection to its selected server. Roxy’s Home view uses a separate list-only connection for each assigned server. If a Home list loses its upstream socket, the host marks that server unavailable. The browser removes its rows and retries with backoff while the other servers stay visible. History and files use short-lived readers. Disconnecting cancels the session and the list observer.

For multiple app-server processes, set each process’s `CODEX_HOME` to its own Codex configuration and login directory. The [web host](../web.md#compose-with-local-codex-servers) can read each server’s capability token from the same file supplied to `codex app-server --ws-token-file`. The browser remembers only the selected assignment ID.

Codex daemon 0.178.0 accepted a WebSocket upgrade at `/` on `$CODEX_HOME/app-server-control/app-server-control.sock`. An [SSH local forward](../web.md#remote-codex-sockets-over-ssh) can present this socket to DexyCore as a loopback WebSocket endpoint. The same `initialize` and `thread/list` requests work over the forward. SSH credentials and tunnel management stay in the deployment.

For a new web chat, Roxy checks the configured model and reasoning effort against the server’s model catalog before using the existing turn options on `turn/start`. A resumed thread keeps its saved selection. The Codex transcript plugin identifies routine Codex Apps startup and Linux configuration notices so Roxy can omit them before folding activities. Startup failures and approval prompts remain visible.

A state event carries a view identifier and a contiguous transcript replacement. Opening or retrying starts with a reset. The browser drops events for stale views and reapplies loaded history depth on reconnect. On CLI 0.178.0, a newly started thread can have an ID before a resumable history exists. Until the first turn, reconnect by opening a new session in the same directory and retaining the draft. Model selection and reasoning limits come from the backend model catalog. Browser file requests use the same resource resolution and size checks as iOS.

## Forks and temporary side chats

Roxy uses the same `thread/fork` operation for Fork and BTW. Both take the current thread ID, omit turn bodies with `excludeTurns`, and pass the source model, provider and reasoning effort. Codex can otherwise choose the server’s default model. A writable parent with a saved turn can continue working during either fork. On CLI 0.180.0, forking an empty new chat fails with `-32600` because it has no saved history.

* Fork uses `ephemeral: false`, `threadSource: "user"` and `deferGoalContinuation: true`. The browser opens the returned ID like any saved conversation. The fork can resume independently and appears in Recents.
* BTW uses `ephemeral: true` and `threadSource: "tui_side_chat"`. The server rejects deferred goal continuation for ephemeral threads. Roxy follows the [Codex side chat flow](https://github.com/openai/codex/blob/rust-v0.180.0/codex-rs/tui/src/app_server_session.rs) in temporary mode and leaves `attachToSource` unset. A separate socket on the same target owns the child. Its request includes the main view’s opaque `forkSource` handle so windows sharing a thread can keep different unsent model choices. Switching or reconnecting the parent invalidates the handle for new requests and leaves an existing BTW chat alone. Roxy verifies the ephemeral flag, adds the [side conversation policy and history boundary](https://github.com/openai/codex/blob/rust-v0.180.0/codex-rs/context-fragments/src/side_conversation.rs) through `thread/inject_items` on the child, and checks the reported workspace and permissions before accepting a question.

The model sees the parent history as reference context. The BTW transcript starts empty. Each question and follow-up goes directly to the child on its original connection. CLI 0.180.0 omits the child from `thread/list` and rejects paginated item reads. Roxy skips history hydration, reconnect and local interrupted-reply storage for this chat. Closing it leaves the parent socket and turn intact.

## Shared sessions

Home requests the five newest entries per target with `thread/list` and shows the five newest across all targets. Sessions follows server cursors and groups chats by current working directory. Dexy leaves the source filter at the app-server default for interactive sessions. A local TUI can persist a thread with source `vscode` and originator `codex-tui` on CLI 0.172.0, so the client avoids classifying TUI sessions by the source field. The same history store supplies both Dexy and the TUI.

In Codex CLI 0.180.0, the ordinary `thread/list` response can retain the creation `cwd` after a workspace change. Dexy uses the current `cwd` of a sole selected environment when available. For other threads, it requests indexed metadata with `includedThreadIds` in batches of up to 100 IDs and `useStateDbOnly: true`. The original page provides the membership, order, cursor and fallback directory for missing or unsupported index results.

The active chat connection receives `thread/settings/updated` after a directory change. A separate list connection can miss this notification. Roxy refreshes list observers on the same server when the open chat changes directory. Opening Projects also refreshes loaded pages for changes made outside Roxy.

Dexy creates sessions with `thread/start` and opens existing sessions with `thread/resume` and `excludeTurns: true`. The transcript reads `thread/items/list` in descending pages for paginated history and `thread/turns/list` with full items for legacy history. Archived sessions use `thread/read` and are displayed read-only.

Codex CLI 0.180.0 broadcasts `thread/started`, `thread/status/changed`, `thread/readState/changed`, `thread/name/updated`, `thread/archived`, `thread/unarchived` and `thread/deleted` across connections to one app-server. The start event uses `thread.id` while the other events use `threadId`. A list connection can see status changes without receiving turn details. A new thread can start before it appears in `thread/list`.

The native browser observes each visible target while foregrounded. Roxy observes the selected target independently of its open chat. Home follows each server’s own cursor, merges sessions by update time and identifies each chat by both server and thread ID. Session actions always go to the originating server. Lifecycle events, including `thread/closed` and `thread/reverted`, trigger a coalesced refresh of loaded pages from the server, preserving server order and filtering. Reconnecting reloads the list to recover missed changes. A focused session follows its own name changes and becomes read-only when another client archives or deletes it. Any unsent draft stays available to copy, with its attachments visible.

Rename in Chat options, the native swipe action and `/rename` use `thread/name/set` with `threadId` and `name`. The corresponding notification reports the new name as `threadName`. When the name is cleared, the session title falls back to its preview.

Swipe actions call `thread/archive` or `thread/delete` for the selected thread ID. Codex moves archived history into Archives and permanently deletes the selected thread when deletion succeeds. Dexy reloads the lists after the server acknowledges the action. [Codex app-server protocol](https://github.com/openai/codex/blob/main/codex-rs/app-server/README.md)

On CLI 0.172.0, `thread/resume` can return JSON-RPC error `-32600` with “already has an active writer” when another Codex process owns the same thread in the shared store. `thread/read` and the history endpoints can still return saved messages. Dexy follows the saved transcript on a read-only connection while this screen is open and offers to retry live access. Each refresh reconciles items by ID, paging back to the oldest unfinished activity if one is still visible in the transcript. Dexy reads turn timing as additional turns are saved. The adapter classifies the error before presentation and keeps raw rejection text out of diagnostics.

A separate Codex process can reconstruct an in-progress turn as `interrupted` with no completion timestamp or duration. When the writer is another client, Dexy treats that saved status as provisional and polls turn summaries alongside history. It keeps the latest provisional turn expanded and shows the elapsed work until Codex reports a terminal result. Read-only refresh runs every three seconds while a turn is active or a refresh is failing, and every ten seconds while idle. Polling stops when the session socket closes. Dexy skips rebuilding the transcript when the server returns an unchanged snapshot that fits in the history cache.

Dexy closes the session socket in the background unless the open session is watching an opted-in turn. The background socket closes when the alert is delivered or iOS ends the execution window. On return, Dexy reconnects a closed session and loads through the previous transcript boundary. Local alerts require Dexy to receive a live completion or observe a terminal saved turn before suspension. [Apple background execution](https://developer.apple.com/documentation/uikit/extending-your-app-s-background-execution-time)

History replies can exceed Foundation’s default 1 MiB WebSocket frame limit. Dexy accepts frames up to 16 MiB and bounds the unread event queue by count and bytes. History reads use a separate connection and retry oversized pages with a smaller limit.

When loading earlier history, explicit final replies and user messages are page boundaries. Phase-less assistant text can be ambiguous in a partial page, so that history uses user messages as the boundary.

`turn/start` acknowledges submission before the turn is necessarily active. Dexy waits for `turn/started` before offering Stop, then uses `turn/interrupt` with the active turn ID. A completion event that arrives before the submission reply takes precedence. Sending a follow-up during an active turn uses `turn/steer` with the expected turn ID. Failed steering preserves the draft and attachments. [Codex app-server protocol](https://github.com/openai/codex/blob/main/codex-rs/app-server/README.md)

`turn/interrupt` returns an empty acknowledgement. Dexy uses `turn/completed` with status `interrupted` to show the end-of-turn marker and attributes it to the current user when it matches a pending local Stop. Interruptions loaded solely from server history use a neutral marker because the saved turn carries no stopper identity.

Codex can omit an unfinished assistant item from saved history after Stop. Dexy saves the observed Markdown for a confirmed interrupted reply on the device. It restores the reply when its turn is loaded, uses the saved server reply when available, and displays the interruption on the final reply. Local copies belong to a server target and session. Permanent session deletion, including deletion observed on another client, or removal of a server clears the corresponding copies. Archiving preserves them.

## Transcript

`DexyCore` opens configured targets through `BackendConnector` and exposes `AgentBackend`, shared session and event types, and Codex’s original frame bytes. The app consumes the shared contract. The Codex plugin interprets native items and known interaction details and displays a readable JSON fallback for unfamiliar events.

| Backend message | App presentation |
| --- | --- |
| `item/completed` with `userMessage` | Full-width user text when all content parts are text |
| `item/agentMessage/delta` and `agentMessage` | Roxy renders the accumulated Markdown on each transcript update. Native iOS streams plain text and formats the completed item with Markdown, math, links and previews |
| `item/reasoning/summaryTextDelta`, `reasoning`, and `sleep` | Timed block for the latest adjacent summaries and waits, attached to the immediate agent reply |
| `item/started`, `item/commandExecution/outputDelta`, and completed command items | One Run row per command item, updated in place with status and output. The collapsed header shortens the command. The expanded row shows the full command, output, and exit code when available |
| `fileChange` items, `item/fileChange/patchUpdated`, and `item/fileChange/outputDelta` | One expandable File Edits row for adjacent changes in a turn, with status and changed-line counts. The expanded row shows each patch and its output |
| `collabAgentToolCall` and `subAgentActivity` | A subagent icon, the action and its status, with a single-line prompt or agent path. Expand to read the full text, model, effort and agent responses when available. Collaboration calls update by item ID. Lifecycle events such as `started` describe individual events and stay distinct from running calls |
| Plans, tools, hooks, search, and review | Labeled activity, plan checklists, and inline results |
| Image viewing and generation | Image activity with a preview when bytes or a server path are available |
| `item/commandExecution/requestApproval` and `item/fileChange/requestApproval` | Native approval controls for supported one-time decisions |
| `item/tool/requestUserInput` | Native options and free-form input where the question allows it |
| Other known server requests | Informational notices for account, client tools, permissions, and MCP operations |
| Transport, catalog, and raw response notifications | Background handling for metadata and duplicate envelopes |
| Unknown method, unknown item type, or unsupported shape | An identifiable label and readable JSON |

Codex CLI 0.180.0 can send both `item/started` and `item/completed` for a single `subAgentActivity` whose `kind` is `started`. A follow-up can produce `interacted` for the same `agentThreadId`. Roxy tracks each child by that ID and uses the event kind to update its status. For `collabAgentToolCall`, a completed spawn call can still report a child in `pendingInit`. Roxy uses `agentsStates` and receiver IDs to track the recipients. When a turn ends, any remaining running entries in that turn become idle.

On CLI 0.180.0, `thread/metadata/list` can report a running turn in `unavailableTurnIds`. When the newest item page lies entirely within the active turn, Roxy follows its history cursor in the background until it reaches another turn. It retains only the subagent updates, applies newer visible events last and leaves transcript pagination unchanged. Whole-turn history requires no extra reads.

Roxy opens a selected child's conversation with `thread/read` and follows its saved history without resuming the thread. If only an agent path is available, Roxy shows the matching activity from the parent transcript. File previews belong to the selected conversation and close if a layout change or reconnect removes it.

The plugin attaches consecutive reasoning and waits to the next agent message in the same turn, including commentary. An intervening Run, tool, or user message clears the pending reasoning from presentation. A trailing reasoning block shows elapsed time and its latest available summary.

The plugin reconciles file patch and output notifications by item ID. Added and deleted files carry their contents, while updates carry a unified diff and an optional move destination. The plugin shows `turn/diff/updated` as a fallback for turns without detailed file items. [Codex 0.172.0 item builders](https://github.com/openai/codex/blob/rust-v0.172.0/codex-rs/app-server-protocol/src/protocol/item_builders.rs#L329-L368)

Codex sends the `final_answer` phase and turn lifecycle timestamps. Dexy highlights the completed final reply and displays whole-turn timing when available. Opening an existing session loads recent turn timing on the session connection using `thread/turns/list` without item bodies. Legacy phase-less history can identify a turn-ending reply from the last item in a completed turn. Historical item timestamps come from the item-list envelope or the stored item. When turn timing is absent, Dexy uses paired server timestamps or paired local observations to estimate elapsed work. Older history may lack timestamps.

The plugin associates activity with its turn for the optional completed-turn disclosure. Live turns remain unfolded through their terminal lifecycle event, including the interval after the final assistant item arrives.

Tool startup, configuration import, and model-provider recovery update one notice per operation. Tool startup uses thread, environment, and server name to distinguish registrations. The latest notice displays readiness or the reported failure.

The plugin recognizes absolute server paths, local-form `file:` links, and paths relative to the thread’s working directory. It strips line anchors and fetches the selected file through `fs/readFile` on a separate connection so an oversized preview cannot stop live turn notifications. Remote previews are limited to 8 MiB. The app shows UTF-8 text in a selectable monospaced sheet. It writes images and supported documents to temporary files for the native Quick Look popup. On the folded iPhone Duo, Done appears in the vertical toolbar beneath the status icons. Only HTTPS links open externally.

The composer uses `turn/start` with text and image inputs. The native Photos picker accepts up to three images per draft. Dexy sends images as base64 data URLs and can render supported image items in the saved transcript.

Codex CLI 0.178.0 and 0.180.0 have no generic file variant in `UserInput`. For [web attachments](../web.md#chat-and-work) beyond images, DexyCore uses `codexHome` from `initialize` and calls `fs/createDirectory` and `fs/writeFile` on that app-server. Each file receives a unique, sanitized name under `$CODEX_HOME/roxy-uploads`. The absolute paths are sent as text in `turn/start` or `turn/steer`. The agent needs read access there. A failed write prevents submission and the browser keeps the draft.

Codex CLI 0.172.0 has no app-server RPC for enumerating TUI slash commands. The Codex adapter advertises `/compact`, `/review`, `/rename`, `/goal`, `/clean`, `/stop`, `/plan`, `/status`, `/model`, `/permissions` (and `/approvals`), `/cd`, and `/pwd`. Dexy routes these to session controls or app-server operations. `/goal` accepts an objective and `pause`, `resume`, or `clear`. The Codex TUI also has terminal and navigation commands specific to its interface.

Opening the status sheet loads options from the thread provider’s paginated `model/list` catalog. `turn/start` sends the selected `model` and `effort` on the next message. The session then follows settings reported by Codex and reloads the catalog when the provider changes while the controls are open. [Codex app-server protocol](https://github.com/openai/codex/blob/main/codex-rs/app-server/README.md)

The composer status starts with the working directory and reasoning effort from `thread/start` or `thread/resume`. It reads the current goal with `thread/goal/get`, the account with `account/read`, and the default Codex quota for a ChatGPT account with `account/rateLimits/read`. The plugin applies goal updates and clears, thread setting changes, token usage, rate limits, and `account/updated`. Both `account/rateLimits/read` and `account/rateLimits/updated` can supply the weekly reset. Dexy reads `usedPercent` and optional [`resetsAt`](https://github.com/openai/codex/blob/main/codex-rs/app-server-protocol/schema/typescript/v2/RateLimitWindow.ts) (Unix seconds) together from the 10,080-minute window in the default Codex bucket, whether primary or secondary. A sparse update without that window leaves both values intact. A weekly window with no reset time shows usage alone. Context usage divides the latest reported active token count by the model window. Live status takes precedence over a late initial reply. An account change clears the prior quota and requests the current account’s quota. [Codex rate-limit notification schema](https://github.com/openai/codex/blob/main/codex-rs/app-server-protocol/schema/typescript/v2/AccountRateLimitsUpdatedNotification.ts)

In the CLI 0.180.0 schema, `account/read` returns a nullable ChatGPT email separately from `planType`. Roxy shows the email or **No account** if it is missing. The native status summary retains the plan label. The `account/updated` notification carries no email. Dexy clears the old address and reads the new identity independently of quota updates. The `workspaceRoutingReady` reason signals discovery for the same owner and preserves the current identity.

The workspace controls show the active permission profile, with the sandbox mode as a fallback, and the reported approval policy. The profile picker reads `permissionProfile/list` for the current working directory and respects each profile’s `allowed` flag. Changing the directory validates the path via `fs/getMetadata`. Dexy sends workspace changes and Plan mode through `thread/settings/update` and refreshes the displayed values from `thread/settings/updated`.

The iOS app uses Textual for Markdown blocks, code, pipe tables, and LaTeX. Inline math accepts `$…$` and `\(…\)`. Display math accepts `$$…$$` and `\[…\]`. Dexy recognizes delimiters before Markdown processing to preserve TeX escapes, currency, and literal code. Math rendering preserves the plugin’s approved external links, file preview routing, and removal of remote image-loading attributes. [Textual documentation](https://github.com/gonzalezreal/textual)

Interactive replies preserve the server request ID’s integer or string type. Reject sends `decline`, and Cancel Request sends `cancel` when Codex offers cancellation instead. File approvals require a readable proposed patch from the associated item. Patch updates refresh pending approvals and invalidate taps on an older patch. Dexy opts into the experimental API for structured input and preserves unsupported requests for inspection.

The transcript plugins cover the 19 item variants, 89 notifications, and 10 request methods in the types generated by Codex CLI 0.172.0. Older command approval requests can omit `kind`. An absent or null `networkApprovalContext` indicates no managed network context. See [compatibility](../compatibility.md) for runtime verification. [Codex app-server documentation](https://learn.chatgpt.com/docs/app-server)
