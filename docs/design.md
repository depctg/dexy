# Dexy agent clients
## Design & Implementation Goals

## 1. Goal

Build a native iOS client and an installable desktop and phone web client for coding-agent backends.

Initial backend: **Codex app-server**.

Core principles:

- Use native SwiftUI and Apple system controls wherever possible.
- Follow Apple HIG closely; use Apple Music as the visual/design reference.
- Treat iPhone Duo as a first-class form factor.
- Keep the codebase small and understandable.
- Support multiple target servers and future backends without building an unnecessary generic framework.
- Maintain a small living knowledge/design base inside the repository.
- Both clients share the Swift backend and session plugins. The web executable serves the browser UI. Operators run the agent backend separately.

The app should feel like a native iOS application, not a terminal or desktop UI compressed onto a phone.

### Implementation milestones

1. **Reach Codex.** Add saved targets, Keychain-backed authentication, system and explicit proxies, a WebSocket transport, and a connection test that completes the app-server handshake. Verify an authenticated connection from the simulator to a local app-server.
2. **Work with sessions.** Show recent threads grouped by target. Create and resume threads, load their full history, and send and interrupt turns. Verify each operation against the local server, including a thread persisted by the Codex TUI.
3. **Render a live turn.** Stream assistant text and tool activity into the message tree. Render reasoning, Markdown, code, approvals, and structured input. Resolve requests and keep unknown messages readable. Verify live events and replies.
4. **Handle resources and adapt.** Add app-server file previews, supported attachments, and mobile command completion. Verify the compact and expanded session layouts and state preservation across Duo poses.
5. **Verify the client as a whole.** Run the standard checks, exercise the complete session workflow against local app-server, and record verified compatibility and the operator connection setup.

---

# 2. Architecture

The main presentation pipeline is:

```text
Remote Backend
      │
      ▼
Backend Transport
      │
      ▼
Backend Message
      │
      ▼
Session Plugin
 detection / interpretation
      │
      ▼
App Message(s) Tree
      │
      ▼
Native SwiftUI or DexyWeb → React
```

Keep four responsibilities separate:

```text
Networking
    ↓
Backend Protocol
    ↓
Session Plugin
    ↓
App Message Tree / UI
```

### Networking

Determines **how the client reaches a server**.

### Backend

Determines **how protocol messages are exchanged**.

### Session Plugin

Determines **what backend messages mean to the UI**.

### App Message Tree

Describes **what native UI should be rendered**.

This separation is the main architectural invariant of the project.

Keep networking and backend implementations in a separate, UI-free Swift package. The package owns the backend contract, transports, native protocol adapters, and core tests. The SwiftUI app owns session plugins, the app message tree, and presentation.

Load saved server metadata after starting the first scene. Read credentials when a connection or server editor needs them. Defer example transcripts and model catalogs until their corresponding views open.

---

# 3. Networking

The iOS app connects directly. For the web client, the Swift executable owns the backend sockets.

Support:

- direct HTTPS/WSS endpoints;
- system proxy settings;
- optional client-side HTTP/SOCKS proxy;
- composable authentication.

Initial authentication support:

- Cloudflare Access service token;
- backend Bearer token.

A target server is conceptually:

```text
Target Server
 ├── name
 ├── endpoint
 ├── backend
 ├── authentication[]
 └── proxy?
```

The native app stores credentials in Keychain. The web executable accepts private operator configuration outside the public directory and source tree.

Backend implementations should not contain Cloudflare- or proxy-specific logic.

## Roxy web client

Compile the same UI-free session code and plugins into the native app and a macOS and Linux command-line executable. Serve the built frontend and a same-origin WebSocket. Send session state, transcript changes and user actions across this boundary. Keep provider protocols, authentication material and server configuration in Swift.

The operator controls access to the site and assigns an ordered list of servers. Connect to the first server on first launch. Allow switching through the profile menu without editing server configuration. Remember the selected server ID locally for future launches. If the assignment disappears, clear the preference and use the first available assignment. Keep the active chat on its own server during reconnects and app updates.

With **Hide other servers** enabled, remember the open chat’s server ID and restrict both chat selection and Home subscriptions to that assignment. Keep Settings available if the assignment disappears. Wait for the user to lift the restriction before falling back.

The optional Home entry in Roxy’s server list combines history from reachable assignments in order of most recent activity. It keeps a list connection for each assignment so one unavailable server cannot stall the others. The chat has a separate connection to its actual server. Identify sessions by server and session ID, and projects by server and directory.

Follow the Chat and Work layouts on desktop and phone. Keep chat visible beside desktop file previews. Keep drafts and open previews through Duo layout changes. On iPhone, show installation guidance in a browser and connect only in the standalone app. Use WebKit safe areas and the visible viewport for the composer. Support offline launch and automatic reconnection. Keep the service worker cache limited to public build assets. See [Web setup](web.md).

When the reader leaves a saved chat above the bottom, remember the visible row and its offset, open disclosures and loaded history boundary for that server and chat. Save this small bookmark in local storage. Reaching the bottom clears the bookmark.

When switching chats, show the saved transcript immediately. For chats left at the bottom, show recent user and assistant messages in the transcript with the most recent actions. A recent preview can retain up to 2,500 rows within 2 MiB. Aim for two prompts and a reply or six messages around the most recent actions. Fetch earlier pages in the background when the first page contains little conversation. Use the ordinary history cursor so Load earlier messages can continue above the recovered rows. For readers partway through a chat, restore through the previous boundary.

Keep cached rows read-only until live content arrives. Show connection progress in the composer and disable sending while connecting. Enable the live composer independently of older history restoration. An accepted message or a jump to the latest message ends restoration. Store mid-chat snapshots and recent messages in IndexedDB with a shared 32 MiB budget across all servers and chats in the same browser storage partition, measured as serialized UTF-8 JSON. Project actions to counts and timing before sizing or storing previews in memory or IndexedDB, including nested activities. Preserve stable row IDs and timing for grouping and scroll restoration. Replace previews with authoritative history and retrieve deferred results only for expansion or transcript search in the active chat. Mirror the most recently used rows in memory for immediate switches. If the browser rejects or evicts stored data, use memory and fetch missing rows from the server. Evict the least recently used transcript first. Keep only the bookmark for an oversized mid-chat snapshot. Deleting a chat clears its bookmark and saved rows.

## Deployment boundaries

Do **not** implement:

- generic network forwarding or raw app-server relaying;
- SSH tunnel management;
- `cloudflared` management;
- port forwarding;
- Codex installation or process management;
- server bootstrap.

The application only needs a reachable endpoint such as:

```text
wss://codex.example.com
```

How that endpoint is exposed is an operator/deployment concern.

---

# 4. Backend Model

Expose a single app-facing backend contract across all backends. The contract is the superset of operations and capabilities the app and session plugins use:

```text
connect
list sessions
create session
resume session
read session and page through history
send input
interrupt
receive messages
reply to session interactions
retrieve session resources
read and update session settings
list session commands
run an advertised session command
close the connection
```

Each backend declares the capabilities it supports so the UI can show available actions. A backend translates shared operations into its native protocol. Use common event types for turn lifecycle, streaming deltas, and interactive requests. Preserve the native payload alongside the common event so the session plugin can interpret provider-specific items and keep unknown events visible. The shared contract does not require servers to adopt a common wire protocol.

Initial implementation:

```text
Packages/DexyCore/
    Sources/DexyCore/Backends/Codex/
    Tests/DexyCoreTests/
```

Codex uses `app-server`.

Backend implementations should preserve native backend messages as much as practical and pass them to the corresponding session plugin.

Unknown protocol events must not crash the session.

---

# 5. Session Plugin Model

The session plugin is the main backend-specific UI extension point.

```text
Backend Message
      ↓
Plugin Detection
      ↓
App Message(s) Tree
      ↓
SwiftUI or web renderer
```

A plugin may interpret:

- a complete backend message;
- structured fields inside a message;
- meaningful control sequences embedded in textual content;
- links or resources referenced by a message.

The session plugin reduces each backend message against its current typed transcript. It can add rows, update an existing row, or combine related messages within a turn. Both renderers map each app-message node and its declared children to views. The web host serializes that tree for the browser.

Example:

```text
Codex approval request
      ↓
Codex Session Plugin
      ↓
Approval
 ├── explanation
 ├── Reject
 └── Approve
```

Another:

```text
Codex message containing image link
      ↓
Codex Session Plugin
      ↓
Group
 ├── Markdown
 └── Preview
      └── Image
```

### Unsupported messages

Show conversational events in the transcript or session status. Route known transport, catalog, and duplicate notifications through their corresponding state handlers.

If no plugin understands it, fall back to:

```text
[unsupported: <message type>]

<plain readable representation>
```

The backend message type may be shown as a subtle label.

Never silently discard an unknown message.

This is both a forward-compatibility mechanism and a debugging aid.

---

# 6. App Message Tree

Keep the shared application representation deliberately small.

Typical node types:

```text
text
markdown
code
activity
reasoning
approval
inputRequest
status
error
preview
group
custom
```

Do not force every backend concept into this model.

Backend-specific concepts may use `custom` nodes when necessary.

The goal is to share native UI where useful while preserving backend-specific semantics.

---

# 7. Product Structure

The app has three primary areas:

```text
Home
Session
Settings
```

## Home

A simple recent-work view grouped by target server. Show the five most recently updated sessions across all targets, with the project directory on each row. Use a native list with edge-to-edge row separators.

Example:

```text
Research Server

  Scheduler optimization       5 min ago
  VDCores debugging            Yesterday


Personal Server

  Website cleanup              Monday
```

Show only useful information:

- target server;
- each target’s last checked reachability, using a symbol and an accessibility label;
- recent sessions;
- lightweight running/error state where appropriate.

Avoid turning Home into an infrastructure dashboard.

All Sessions groups open sessions by project directory and provides access to archives. Search from Recents or Sessions by title or project directory, including older pages.

Swipe left on a saved session to archive or delete it when supported by the target. Deletion requires a confirmation. Archived sessions remain readable in Archives.

### Shared local Codex history

When Dexy connects to a local app-server that uses the same Codex history store as the TUI, users must be able to find, read, and resume TUI-created sessions. Sessions created in Dexy must also appear in the TUI. Use the server's persisted history and page through both the thread list and the items within a session so older threads and turns remain accessible.

If another client owns the session writer, open the saved transcript read-only and refresh it while the session is visible. Keep the reason and a way to retry live access visible. Identify failures at the stage where they occur when the session or saved messages cannot be opened.

---

# 8. Session

The session is a native, full-width rich conversation interface.

Do not use narrow chat bubbles.

Example:

```text
You
────────────────────────────
Please inspect scheduler.cc
2:04 PM


Run                  ✓ Completed
git diff scheduler.cc           ›


Approval Required
────────────────────────────
Run benchmark.py

Reject                 Approve


Reasoned for 2 sec              ›
Codex
────────────────────────────
There are two likely races...
Worked for 14m 48s   2:19 PM
```

Use native typography, spacing, materials, symbols, and separators rather than custom chrome.

## Transcript

Highlight completed end-of-turn replies. Show their elapsed work and completion time, and show the sent time on user messages when timestamps are available. Search within the loaded transcript and let readers load earlier pages from the search interface.

Roxy enables Fold actions between messages by default. Consecutive actions in the same turn share a one-line disclosure with a count and elapsed time when available. Subscribe to details in batches while the disclosure is open. Include actions added to an open disclosure and release the subscription when it closes. Request all loaded action details for an explicit transcript search or when grouping is disabled. Use the same spinning ring and moving text highlight as the composer’s Working label for active progress. Keep the icon and text static with Reduce Motion. Include adjacent thinking in the action timer without counting it as an action or showing a separate reasoning row. Keep context compression separate from action groups, with its own icon, progress indicator and elapsed time. Leave text and interaction prompts visible. Apply this grouping inside completed turn activities too.

When Fold Completed Turn Activities is enabled, show one collapsed disclosure per ended turn with activity. Keep user messages and the final reply visible, and let search open matching activity. Leave ongoing turns expanded so readers can follow progress and act on requests.

Roxy renders Markdown as the assistant reply arrives. The native iOS app shows plain text while streaming and applies Markdown, math and file previews when the item completes.

When the server confirms an interruption, format the last assistant reply as the final reply and show the interruption and turn timing with it. Keep a device-local copy of interrupted streaming text so reopening can restore it when the server omits it. Use a standalone interruption marker for turns without reply text.

Give each command a Run row with a shortened command and its current status. Expanding the row shows the full command and output. Update the same row through completion.

Combine adjacent file edits in a turn into one expandable row. Show a short list of file names with Editing, line counts, or a failure status. Expanding the row reveals full paths, diffs, and tool output.

Combine adjacent reasoning and waits as events arrive. While that block is the latest visible message, show the elapsed time and the current summary when available. Attach it to the immediately following agent message in the same turn. Drop the standalone block when any other visible action follows. With action folding off, Roxy hides reasoning blocks with a known duration under one second. Live thinking appears once the timer reaches one second. Roxy shows the completed duration as plain text with any available summaries beneath it.

Keep the transcript above the native composer and anchor the live transcript to its latest content while the reader is at the end. Preserve the reader’s position while reading or loading earlier messages. Load Earlier Messages reaches the nearest preceding user message or final turn reply, and keeps any older items from the same page for the next load.

Measure loaded transcript rows so the native scroll indicator follows the actual content height during scrolling. Format code and diffs when their disclosure is open. Retain loaded pages when reconnecting after the app returns to the foreground and fetch through the last known messages.

Offer a per-session turn alert in the toolbar, off by default. When the open session is working as the app enters the background, request limited iOS background execution and deliver a local alert if Dexy sees that turn finish. Foreground reconnection recovers the transcript after suspension. Delivery during suspension would require server-side push support.

## Composer

Support:

- multiline input;
- Send;
- Stop / Interrupt;
- multiple attachments through one picker where supported;
- command completion.

Typing `/` should show commands provided by the active backend/session plugin.

Use a single composer surface with an attachment control on the left and a round submission control on the right. Show progress while submission is pending. During an active turn, offer a follow-up when the draft has content and the backend can accept it. With an empty draft, offer Stop.

Show a plain, content-width line of session information above the composer. Keep model, reasoning effort, context usage, and weekly usage on one line. Open the full details in a native sheet, including goal state, working directory, permission profile, approval policy, and account. Offer model, reasoning, and workspace controls when the backend supports them. Apply generation choices to the next submitted message and show usage as text percentages.

Use a subtle system background and a divider to separate the composer and status from the transcript. Show elapsed work on a separate line above the session status while an active turn is known, including turns observed in read-only mode.

Each backend supplies a command catalog with argument requirements and dispatches the commands it can execute. The app renders the catalog and routes commands for opening its own session controls.

## Interactive messages

Plugins should map structured backend interactions to native controls.

For example:

```text
Approval Required

python benchmark.py

Reject                 Approve
```

or:

```text
Which implementation?

○ Existing
○ New
○ Other...

Submit
```

---

# 9. Preview

Preview is part of the **session plugin**, not a separate application subsystem.

The plugin decides:

1. whether content is previewable;
2. how that resource should be retrieved;
3. which App Message Tree node represents it;
4. which native UI should display it.

Initial useful previews:

- images;
- text;
- PDF;
- content naturally supported by Quick Look.

For Codex, the plugin should understand file links emitted by the backend and retrieve remote resources using the appropriate app-server mechanism.

A server filesystem path must never be treated as a local iOS path.

Present images and supported documents in the native Quick Look popup. Show text in a selectable monospaced sheet. Keep the conversation full width beneath the preview.

---

# 10. iPhone Duo

iPhone Duo is a first-class layout target.

Follow Apple's adaptive-layout guidance rather than building device-specific geometry. Apple recommends standard system components, size classes, safe areas, split views, and arrangement views; these adapt across the outer display, inner display, folding regions, and different poses.

Both displays use the same conversation and preview presentation. The conversation naturally uses the available space.

Opening, closing, rotating, or folding the device must preserve the current session and interaction state.

Prefer system navigation, split, arrangement, toolbar, and reserved-region behavior over manual hinge calculations.

Use Apple Music as the visual reference:

- strong content hierarchy;
- generous spacing;
- native typography;
- subtle materials;
- minimal custom chrome;
- system navigation and animation.

---

# 11. Settings

Keep Settings small. Roxy uses the same grouped sheets, rows and controls for global and session settings on the desktop and phone. Use switches for on/off settings such as Plan mode and activity folding. Let long account details wrap. Keep the sheet header visible and scroll its contents within the space above the keyboard.

### Servers

Configure:

```text
name
endpoint
backend
authentication
proxy
connection test
```

### Sessions

Fold Completed Turn Activities is off by default and applies to every session.

### Diagnostics

Expose useful sanitized information such as:

```text
connection state
backend/server version
recent protocol errors
```

Never expose credentials.

---

# 12. Initial Codex Scope

Focus on the useful app-server surface rather than full TUI parity.

Target support:

```text
multiple target servers
session list
create/resume session
streaming text
Markdown/code
reasoning
tool/command activity
interrupt
approval requests
structured input requests
command completion
image/file preview
attachments where practical
Duo adaptive layout
```

Not initial goals:

```text
full Codex TUI parity
terminal emulator
SSH client
Linux-side relay/proxy
tunnel management
full file browser/editor
full Git client
every slash command
every Codex configuration option
custom design system
```

Codex app-server should be treated as a versioned backend protocol. Unsupported or newly introduced message types fall back to identifiable plain text instead of breaking the session.

---

# 13. Code Style

Keep the implementation deliberately minimal.

Prefer:

```text
simple concrete code
```

over:

```text
framework built for hypothetical future requirements
```

Rules:

- use Apple frameworks when they already provide the needed capability;
- use established, actively maintained third-party libraries when they fit a common problem and avoid duplicating proven work;
- favor dependencies with industry or community adoption, compatible licenses, and a track record of fixing issues;
- use Swift concurrency;
- keep networking independent;
- keep protocol code inside backend modules;
- keep presentation interpretation inside session plugins;
- SwiftUI should never parse raw JSON-RPC;
- avoid giant global state;
- introduce abstractions only when they solve a real problem.

---

# 14. Knowledge / Design Base

Maintain a small living knowledge base in the repo:

```text
docs/
    design.md
    compatibility.md
    backends/
        codex.md
    decisions/

AGENTS.md
README.md
```

### `design.md`

Current architectural truth:

- module boundaries;
- message/plugin pipeline;
- UI principles;
- networking boundaries;
- security invariants.

### `backends/codex.md`

Durable knowledge discovered while implementing Codex:

- protocol messages used;
- message → UI mappings;
- preview behavior;
- protocol quirks;
- tested versions;
- unsupported messages.

### `compatibility.md`

A simple current support matrix.

### `decisions/`

Record only architectural decisions worth preserving.

Do not turn documentation into bureaucracy.

### `AGENTS.md`

Coding agents should:

1. read the relevant design/backend docs before implementation;
2. preserve architectural boundaries unless intentionally changing them;
3. update the knowledge base when discovering durable protocol or design knowledge.

The knowledge base stores **current reusable knowledge**, not development diaries or copied conversations.

---

# 15. README Deployment Guidance

Backend deployment is outside the project's scope, but README should explain the expected setup.

Example:

```text
iPhone App
     │
     │ wss://codex.example.com
     ▼
Cloudflare Access
     │
Cloudflare Tunnel
     │
     ▼
Codex app-server
```

Document a minimal operator-side example showing how a Codex app-server can listen locally and how an existing Cloudflare Tunnel can expose that endpoint.

Clearly state:

- this app does not install or manage `cloudflared`;
- no project-specific Linux proxy is required;
- deployment and tunnel configuration belong to the operator;
- remote access should use protected transport and authentication;
- Cloudflare Access service-token credentials can be configured in the iOS client.

Do not make a particular tunnel topology part of the application architecture.

Codex currently supports a WebSocket app-server transport, but its upstream documentation still labels that listener experimental/unsupported. The client should therefore depend on a **compatible reachable backend endpoint**, not on one particular deployment command remaining stable.

---

# 16. Development Workflow

The user-facing session orchestrates every request, including single bug fixes and read-only investigations. It assigns work, coordinates dependencies and reports results. It never runs tests, integrates or merges changes, resolves conflicts or fixes review findings itself.

## Assign and coordinate work

- The orchestrator assigns each subagent an outcome and acceptance criteria. Schedule work around likely dependencies in behavior or shared interfaces. Read-only investigations can proceed in parallel even when the impact is unknown.
- Subagents trace the behavior across layers and adjust which files they need as they learn. For a change, carry the outcome through implementation, focused tests and documentation. Stage only the intended changes and make small coherent commits explaining what changed and why. For an investigation, report findings and evidence.
- Give concurrent writers separate `feat/<feature-name>` branches and Git worktrees. In a shared checkout, allow only one writer at a time. Use separate build directories, ports and simulators or take turns using them.
- Subagents report new dependencies, pause conflicting edits and continue unaffected work. The orchestrator groups or sequences coupled work and assigns the affected authors to agree on shared behavior and interfaces.
- Keep communication to what the work requires. Raise blockers and decisions when they need attention. Do not poll agents or exchange status messages just to update the user. Subagents briefly summarize changes, checks and remaining issues at handoff. The orchestrator answers explicit questions and reports the final outcome.

For example, preserving a draft across reconnects and selecting a fallback server both affect which server could receive the draft. Agree on the expected behavior before integrating either change. Test that reconnecting to the same chat keeps the draft and that switching servers never transfers it.

## Integrate and verify

During testing or review, keep new work on a separate branch or queue it. If the scope changes, have subagents check the affected behavior and independently review the revised diff.

1. The orchestrator assigns a responsible subagent to integrate the commits in dependency order against the latest `main`. The affected authors resolve conflicts with that subagent.
2. The integration subagent checks affected interactions even when Git merges cleanly. Follow the [testing guidance](#17-testing), including the Duo smoke checks for layout changes.
3. After focused checks pass, the orchestrator assigns a subagent who did not implement the changes to review the combined diff. The authors fix meaningful findings and rerun only affected checks.

Update the knowledge base on the feature branch for changes to architecture, protocol knowledge, supported behavior or important UI behavior.

Review for correctness, protocol compatibility, concurrency and lifetime issues, credential handling and security, Apple HIG and Duo behavior, unnecessary complexity and consistency with the design. Avoid redesigns solely for style.

## Publish each development turn

Before ending each turn with changes, the orchestrator assigns one release subagent to complete the steps below and report the result. Never publish partial subagent work or create empty commits for read-only or unchanged turns.

1. Locate the private deployment directory with `git config --local --get roxy.deploymentDir`. Confirm the target and read its `README.md` before publishing. If either is missing, resolve the deployment target before proceeding.
2. Follow the private locking procedure so only one release subagent publishes at a time. Fetch `origin`. If `main` has advanced, release the lock and return to [integration and verification](#integrate-and-verify) before retrying.
3. Merge into `main` and record the resulting SHA. Push `main` to `origin` without force and confirm the SHA with `git ls-remote origin refs/heads/main`. If another push intervenes, release the lock and repeat integration and verification before retrying.
4. Deploy Roxy from the exact pushed SHA. Preserve the previous release for rollback. When all build inputs and configuration are unchanged, verify the existing image and record the new revision without restarting services.
5. Verify the running image, HTTP response and WebSocket connection before marking the release successful. Report the revision, results and any blockers or verification gaps.

---

# 17. Testing

Subagents batch minor edits and run the smallest checks that cover the change. For example, filter to the affected Swift test or Playwright scenario. For documentation edits, check the diff and affected links. Avoid full suites after individual edits.

Keep core transport and backend tests in the Swift package so they run without the iOS app or a simulator. Keep plugin, presentation, and simulator workflow tests in the app project, and exercise their integration with a local app-server.

Only when more coverage is absolutely necessary, ask the orchestrator to arrange the smallest additional test section. Name the section, explain the risk and say why the focused checks cannot cover it. The orchestrator delegates the run to a subagent. Reserve the full native and core command `./scripts/check` for cases where that entire scope is necessary.

Set `TEST_RUNNER_DEXY_MEASURE_LAUNCH=1` to include the XCTest launch measurement with one saved loopback server.

Prioritize tests for logic that is easy to break:

```text
authentication/header injection
backend message decoding
message → App Message Tree mapping
approval handling
preview detection
unknown-message fallback
```

Avoid excessive UI snapshot tests and mock-heavy infrastructure.

Run a small manual smoke check for UI work at the standard iOS text size (`Large` in Simulator). Cover:

```text
normal iPhone
Duo outer display
Duo inner display
fold/unfold
session + preview
dark/light
```

---

# 18. Core Invariants

The implementation should continuously preserve these boundaries:

```text
Network
    determines how the client reaches a backend.

Backend
    determines how protocol messages are exchanged.

Session Plugin
    determines how backend messages are interpreted.

App Message Tree
    describes what should be presented.

SwiftUI
    determines how it appears on the current device.
```

The central UI pipeline is:

> **Backend Message → Plugin Detection → App Message Tree → Native UI**

Unknown backend behavior degrades gracefully to identifiable plain text.

And the project boundary is:

> Dexy ships a native client and a web client with its Swift host. Operators provide the coding-agent backend, network access and authentication layer.
