# Roxy web app

The DexyWeb executable serves Roxy, a React application, and a WebSocket at `/ws` from the same origin. It runs the native app’s Swift session controller, transcript plugins and DexyCore connector on the host. The browser receives session state and changes to display rows. Each open browser window gets its own session.

## Run on macOS

Use macOS 15 or later, a Swift 6.2 or later toolchain, and Node 24. From the project root, with a Codex app-server already listening on `ws://127.0.0.1:4500`, run

```sh
npm --prefix Web ci
npm --prefix Web run build
swift build --scratch-path .build/web -c release
"$(swift build --scratch-path .build/web -c release --show-bin-path)/DexyWeb" serve --hostname 127.0.0.1 --port 8080
```

Open [localhost](http://127.0.0.1:8080). To run the binary from another directory, set `DEXY_PUBLIC` to the absolute path of the generated `Web/dist` directory. Serve the app at the root of a dedicated origin.

## Assign servers

Roxy connects to the first assigned server on first launch. Use the profile button in the sidebar to switch. On phones, look for the briefcase beside Search. Its dot shows connection status. The browser or installed app saves the chosen server ID locally. Existing windows keep their own connections. If the assignment disappears, Roxy clears the preference and connects to the first server. An assigned server that is temporarily offline stays selected.

Turn on **Settings → Hide other servers** to use only the server named under the switch. This keeps the current chat and draft open, removes other servers from the menus and Home, and stops their list connections and retries. The setting applies to this window and future launches in the same browser or installed app. Other open windows keep their own connections. If the selected server is removed, turn the setting off to allow another server.

Select **Home** in the server list to combine chats from all reachable servers, newest first. On desktop, the **Roxy** logo also takes you Home. On phones, tapping **Home** closes the sidebar automatically. Roxy remembers Home across launches. Each row names its server. Search, Projects and Archives include every connected server, and pins stay with their original project and server. Roxy retries unavailable servers automatically.

**Projects** groups chats by server and current working directory. Changing the working directory in Session settings or with `/cd` moves the chat to its new group. Reopen Projects to pick up directory changes made outside Roxy.

Switching to Home keeps your open chat and draft on their current server. The chat header shows that server. Choose **New chat** to pick a destination, or start a chat from a project to use its server and directory. On desktop, hover over a pinned project or tab to its pencil icon to start a chat there.

For one server, set `DEXY_NAME` and `DEXY_ENDPOINT` if the defaults of `Local` and `ws://127.0.0.1:4500` do not apply. Optional upstream credentials come from `DEXY_BEARER`, `DEXY_ACCESS_ID` and `DEXY_ACCESS_SECRET`.

For multiple servers, set `DEXY_SERVERS` to the path of a private JSON file. This replaces the single-server settings. Give each target a unique stable name.

```json
[
  { "name": "Workspace", "endpoint": "ws://127.0.0.1:4500", "bearerTokenFile": "/run/secrets/workspace", "defaultModel": "gpt-6.3-astra", "defaultEffort": "medium" },
  { "name": "Studio", "endpoint": "wss://codex.example.com", "defaultModel": "" }
]
```

New chats start with Astra 6.3 at medium effort when the server offers it. Each entry can override `defaultModel` and `defaultEffort`. Omitted fields inherit `DEXY_DEFAULT_MODEL` and `DEXY_DEFAULT_EFFORT`, which can be set at image build time or overridden at runtime. An empty model or an unavailable model keeps the server’s selection. Resumed chats retain their existing settings.

For bearer authentication use either `bearerToken` or `bearerTokenFile`. The wrapper reads token files at startup, trims surrounding whitespace and rejects empty files. The path must be readable by the wrapper and outside its public directory. Each server ID comes from its name, so renaming a server resets the saved choice. The client receives only names and IDs in the server list.

Server entries also accept `accessClientID`, `accessClientSecret` and a `proxy` object with `kind`, `host` and `port`. Linux supports HTTP CONNECT. Explicit SOCKS5 is available on Apple hosts. Keep configuration outside the checkout and the public directory. `DEXY_DATA` holds recoverable interrupted replies and defaults to `.dexy-web` on macOS. Treat this directory as private chat history.

## Linux Docker

Use Docker with BuildKit. SwiftPM and npm reuse downloaded dependencies on the builder. The Swift build caches Vapor and DexyCore separately, so a server edit rebuilds only the web host. The browser bundle builds independently.

```sh
docker build --build-arg DEXY_DEFAULT_MODEL=gpt-6.3-astra --build-arg DEXY_DEFAULT_EFFORT=medium -t dexy-web .
docker run --rm -p 127.0.0.1:8080:8080 \
  -e DEXY_SERVERS=/config/servers.json \
  --mount type=bind,src="$HOME/.config/dexy/servers.json",dst=/config/servers.json,readonly \
  --mount type=volume,src=dexy-data,dst=/data dexy-web
```

The container runs as UID 10001. Grant that user read access to the configuration file. Use a reachable WSS endpoint in bridge mode. Loopback in a container points to the container itself. For an app-server listening on the Linux host’s loopback address, use host networking with a loopback-only listener.

```sh
docker run --rm --network host --entrypoint dexy-web \
  --mount type=volume,src=dexy-data,dst=/data dexy-web \
  serve --hostname 127.0.0.1 --port 8080
```

The runtime image starts from scratch and contains the stripped Swift host, its linked libraries, trust roots, time zone data and built UI. It has no shell or package manager. Use `docker logs` and check the HTTP and WebSocket endpoints from outside the container. Run the Codex app-server separately.

### Compose with local Codex servers

The [Compose file](../compose.yaml) uses Linux host networking and binds Roxy to loopback. Build the image above, copy the Compose file to a private deployment directory and set `ROXY_SERVERS_FILE` and `ROXY_DATA_DIR` in its local `.env`. Use absolute paths to the server list and a writable data directory. Override `ROXY_IMAGE`, `ROXY_PORT` or `ROXY_USER` (UID:GID) as needed.

For a server using `"bearerTokenFile": "/run/secrets/workspace"`, set `WORKSPACE_TOKEN_FILE` to the host token file path. Add a local `compose.override.yaml` alongside the Compose file and run `docker compose up -d`.

```yaml
services:
  roxy:
    secrets: [workspace]
secrets:
  workspace:
    file: "${WORKSPACE_TOKEN_FILE:?}"
```

Each additional Codex process can use its own home, working directory, loopback port and token. For example, run the following from the desired workspace in a separate terminal or tmux session.

```sh
CODEX_HOME="$PWD/.codex" codex app-server --listen ws://127.0.0.1:4500 \
  --ws-auth capability-token --ws-token-file "$WORKSPACE_TOKEN_FILE"
```

### Remote Codex sockets over SSH

For a remote daemon that accepts WebSockets on a Unix socket, copy [ssh-tunnel/compose.yaml](../ssh-tunnel/compose.yaml) into the same relative location in the private deployment directory. It runs only the SSH client from a pinned [LinuxServer.io image](https://hub.docker.com/r/linuxserver/openssh-server). Each tunnel has its own service and restart policy.

The tunnel defaults to Roxy's UID:GID. If a different account owns the SSH key, override `user` on just `codex-ssh-gpu` with that account's numeric UID:GID. Leave `ROXY_USER` unchanged. As the key owner, create the user entry OpenSSH needs in the container. For multiple owners, include one line per UID in this file.

```sh
printf 'tunnel:x:%s:%s:SSH client:/nonexistent:/sbin/nologin\n' "$(id -u)" "$(id -g)" > ssh-tunnel/passwd
```

In the deployment `.env`, set `GPU_SSH_IDENTITY` and `GPU_KNOWN_HOSTS` to absolute paths outside the checkout. Use a key that works in batch mode and verify the host key independently. Set `GPU_SSH_TARGET` to `user@host` and `GPU_CODEX_SOCKET` to the absolute remote socket path. Merge the following entries into `compose.override.yaml`.

```yaml
services:
  codex-ssh-gpu:
    extends:
      file: ./ssh-tunnel/compose.yaml
      service: codex-ssh
    secrets:
      - source: gpu_identity
        target: identity
      - source: gpu_known_hosts
        target: known_hosts
    command:
      - -p
      - "${GPU_SSH_PORT:-22}"
      - -L
      - "127.0.0.1:4510:${GPU_CODEX_SOCKET:?}"
      - "${GPU_SSH_TARGET:?}"
secrets:
  gpu_identity:
    file: "${GPU_SSH_IDENTITY:?}"
  gpu_known_hosts:
    file: "${GPU_KNOWN_HOSTS:?}"
```

Append `{"name":"GPU","endpoint":"ws://127.0.0.1:4510"}` to the server list. Run `docker compose config -q`, then `docker compose up -d codex-ssh-gpu` and `docker compose up -d --force-recreate --no-deps roxy`. Select GPU in the profile menu and verify that its session list loads. A listening SSH port alone does not establish that the remote socket is available.

Both services use Linux host networking. Every process able to connect to that loopback port gets the socket's access, so use a trusted host. Give each additional tunnel a distinct service name, loopback port and matching server entry.

## Access and installation

**Protect the entire origin at your access layer.** DexyWeb has no login or user isolation. Anyone who can reach it can use every assigned backend, including reading files and approving work. For remote use, terminate HTTPS and enforce access on pages, assets and WebSocket upgrades. Preserve the original Host including any non-default port and forward the WebSocket upgrade at `/ws`. Keep the wrapper’s port private. Backend credentials stay on the Swift host.

On iPhone, a browser tab shows setup instructions without connecting to a server. Open Roxy from its Home Screen icon if already installed. [Safari does not pass these links to installed web apps on iOS](https://web.dev/learn/pwa/os-integration?hl=en). Desktop browsers open chat directly.

For [first-time installation](https://support.apple.com/en-ie/guide/iphone/iphea86e5236/27/ios/27), open the HTTPS site in Safari, choose Share → Add to Home Screen, leave **Open as Web App** enabled and tap Add. Launch Roxy from the icon while online. Settings shows **Standalone app** and **Ready for offline launch** when the service worker controls the page. See [Apple’s web app guidance](https://developer.apple.com/videos/play/wwdc2023/10120/) and [WebKit’s installation notes](https://webkit.org/blog/17333/).

The standalone manifest, icons and safe-area layout support a separate app window. The [service worker](https://webkit.org/blog/8090/workers-at-your-service/) caches versioned public build files. Close and reopen all Roxy windows to pick up a waiting update. The browser may evict cached assets. Chat history and file responses stay out of the service worker cache. Preferences, pinned project paths and alert settings are local to the browser.

**Private history on this device.** Roxy uses [IndexedDB](https://developer.mozilla.org/en-US/docs/Web/API/IndexedDB_API) to keep chat previews across restarts, including messages, inline attachments, action counts and timing. Action details stay out of previews even after you open them. The first launch with this cache format discards older previews and preserves your reading bookmarks. Tabs sharing browser storage share one 32 MiB limit across all chats and servers. Roxy discards the least recently used previews first. A copy may remain on the device after sign-out. Use a trusted browser profile and clear this site’s data to remove local copies. [WebKit may evict stored data](https://webkit.org/blog/14403/updates-to-storage-policy/) under storage pressure. Roxy can still load history from the server if device storage is unavailable.

On an HTTP LAN address, the Home Screen window needs a connection at launch. If the clipboard or share sheet is unavailable, Copy and Share offer selectable text.

When the service worker is active, an offline launch after installation lets you write a draft. Keep the window open until it reconnects. Each saved chat keeps its own unsent text and attachments in this window when you switch chats or servers. Drafts stay in memory until sent, cleared or the window is reloaded or closed. In a read-only chat, copy any text you need before choosing **Discard draft** and confirming. Sending requires a connection and a user action. Per-session alerts are off by default and can fire while the hidden window is still running. Delivery after the OS suspends or closes the page would require [Web Push](https://developer.apple.com/documentation/usernotifications/sending-web-push-notifications-in-web-apps-and-browsers).

### Signing in again with Cloudflare Access

Protect `/sign-in.html` with the same Access application as `/` and `/ws`. Keep this page out of proxy caches. After a failed WebSocket handshake, both browser tabs and the installed app check this page while online using same-origin cookies and [Cloudflare's AJAX header](https://developers.cloudflare.com/cloudflare-one/access-controls/access-settings/session-management/#ajax). A 401 or login redirect pauses retries. Network errors and server outages still use automatic reconnect.

Choose **Sign in** and complete the provider's prompts in the window that opens. [WebKit requires user activation for popups](https://webkit.org/blog/13862/the-user-activation-api/). In the installed app, Roxy uses [Apple's recommended web app sign-in flow](https://developer.apple.com/videos/play/wwdc2023/10120/?time=521). If offered an email code, enter it there. A link opened separately in Safari may use a different cookie store.

The return page sends a same-origin broadcast without credentials. Roxy automatically reconnects in the original window, keeping the current chat and unsent draft. If the sign-in window stays open, close it and tap **Retry** in Roxy.

## Updating an installed app

Deploy the built UI with the server. When Roxy connects or returns to the foreground, it checks for updated assets without a polling timer. HTTPS sites use [Vite PWA and Workbox](https://vite-pwa-org.netlify.app/guide/auto-update.html) to install and activate a new service worker. On plain HTTP, Roxy uses a [HEAD request](https://www.rfc-editor.org/rfc/rfc9110.html#name-head) and compares the ETag for the entry page. Preserve ETag and Last-Modified through a reverse proxy.

An update waits for an idle chat and for drafts in this window to be sent or cleared. Unsaved changes to model, permissions or workspace delay the reload until you use them in a turn or switch chats. Roxy reloads and resumes the same server and saved chat. Only the identifiers and archive flag pass through browser history for that reload. If upgrading from a release without update checks, finish any draft and close and reopen the Home Screen app once.

The [web app manifest](https://www.w3.org/TR/appmanifest/#updating-the-manifest) describes installation metadata such as the icon and name. The browser decides whether to apply changes to that metadata on existing installations.

## Chat and work

- The browser tab shows **Roxy** for a new chat and **Roxy - chat name** when a conversation is open. The title follows chat switches and renames.
- The desktop toolbar shows **New chat with current settings**, **Fork**, **Find in chat**, **BTW**, **Outputs and sources**, turn alerts, sharing and **Session settings** when space allows. On phones and in narrow chat panes, **New chat with current settings**, **Fork** and **Find in chat** stay visible and the other actions move into the **Chat menu** (…).
- Choose **New chat with current settings** in a connected, writable main chat to start an empty conversation on its server with the same working directory, model, reasoning effort and access permissions. Your saved chat keeps its draft and attachments. Use **New chat** in the sidebar for the server defaults.
- Choose **Fork** to continue a saved conversation in a separate chat. The fork opens with the original history and appears in Recents. Any unsent text and attachments stay with the original chat in this window. Open the original to pick up that draft.
- Choose **BTW** to ask a side question while the original chat keeps working. The new chat starts with an empty transcript, uses the original conversation as context and shows a **Temporary chat** note. Ask follow-ups there, then choose **← Original chat** to return to your draft. Leaving BTW ends the temporary conversation. It stays out of the sidebar and cannot reconnect after a disconnection. Uploaded files can still remain on the server.
- Fork and BTW require a connected, writable main conversation with a saved turn. Both controls are disabled when reading a subagent or a temporary chat.
- For app-wide settings, open the sidebar and choose **Profile and servers → Settings**. On phones, the profile button is the briefcase beside Search. Appearance follows the system by default.
- On phones, swipe right in the conversation to reveal the sidebar or left to open **Outputs and sources**. Swipe back to dismiss the open panel. Buttons offer the same actions. Where supported, the chat blurs toward the open panel. Reduce Transparency uses a solid background. The [Safari touch handlers](https://developer.apple.com/library/archive/documentation/AppleApplications/Reference/SafariWebContent/HandlingEvents/HandlingEvents.html) leave scrolling, zooming and system gestures to the browser. Reduce Motion disables the transitions.
- When you switch back to a chat you left at the bottom, Roxy immediately shows cached messages and activities from this device. If the latest page mostly contains actions, Roxy loads more history in the background so you can read the recent conversation. New replies appear as soon as they arrive, even while older pages are loading. Roxy keeps earlier cached messages read-only where the histories overlap. Only live rows show active timers. Unfinished reply fragments and cached assistant excerpts stay in the preview until the server supplies the current conversation. Use **Load earlier messages** to continue and see earlier action details. **Connecting…** appears in the composer until the conversation is ready. You can type a draft while waiting. Send and Stop become available when the live session is ready, even while older messages are loading. Sending during restoration takes you to the latest messages.
- Leave a chat partway through and reopen it to return to the same message. Roxy remembers the reading position and loaded history boundary on this device for each server and chat. Roxy shows the saved messages while refreshing history. If a chat no longer fits, Roxy uses the bookmark to fetch the saved range from the server. Scroll to the bottom or choose **Jump to latest** to forget the position and open at the latest messages next time.
- The **Web access** row groups consecutive web searches and page visits within a turn. The number counts actions, including repeat visits to the same site. Select a site name to open its first available HTTPS page in a new tab. Expand the row to see each query, page and status.
- Expand a command or tool to see its output. Previews keep action counts, short labels and status, even inside folded activities. Roxy loads full action details from history and requests saved command output and supported plain-text MCP results on demand. Expanding and searching never adds those results to saved previews. **Find in chat** also retrieves deferred output in batches to search the full text. Running commands still stream, and other tool content, including mixed text and images, can arrive with history.
- Browse session history by project, search chats or the active transcript, open archived sessions, and use **Chat options** to rename, archive or permanently delete a chat. Choose **Rename**, edit the name and select **Save**. The current chat and its draft stay open. Reading a chat keeps its position in Recents. Sending a message moves it to the top.
- To rerun a conversation from an earlier prompt, choose **Edit message** (the pencil beside its sent time). On phones, tap a text message to reveal the time. Roxy hides that prompt and everything after it while you edit in the composer. **Cancel** restores the conversation. **Send** replaces the prompt, removes all later turns and starts a new response. Existing file changes remain. Your previous draft returns after canceling or sending. Editing requires an idle, writable chat and a supported prompt at the start of a turn.
- On phones, the folded composer shows Add, the message field and Send or Stop. During a turn the field shows the working timer and the number of active subagents, if any. Tap the field to write a follow-up. The timer and count move beside the working directory picker.
- The expanded composer shows the model, reasoning effort, weekly limit and permissions. The ring shows the percentage of the weekly limit used. A dash means the server has not supplied a quota. Tap the ring to see context usage separately, or the shield to change permissions. The ring popup and `/status` show the weekly reset date and time in your local time zone when Codex supplies it. The folder opens a separate workspace sheet.
- Tap the model and effort to adjust reasoning. Tap the model name above the slider to open Session settings and switch models. Session settings also includes the working directory, permission profile, goal, plan, usage and account. Type `/` for the available commands.
- Roxy formats Markdown as the reply arrives. Tap a sent message to see its time. Use the actions under a reply to copy or share it, inspect timing, or open Sources when the reply includes web links.
- **Read aloud** beside **Copy reply** uses the browser’s [speech synthesis](https://developer.mozilla.org/en-US/docs/Web/API/SpeechSynthesis) and prefers local voices. The browser may use a network voice if a matching local voice is unavailable. Select **Stop reading** or switch chats to stop playback. Roxy checks support on the first launch of each web app version, saves the result in the browser and disables the control when speech synthesis is unavailable.
- A collapsed command keeps its status visible on one line. Expand it to read the full command, output and exit code. Tap a viewed image’s filename to open its preview.
- Choose **Add files** to open the system picker. Attach up to three files of any type, with a combined limit of 6 MiB after photo compression. Send them alone, with text or as a follow-up. You can also drop or paste files into the composer.
- Roxy sends photos as compressed JPEGs. When you send other files, Roxy stores their original bytes under `$CODEX_HOME/roxy-uploads` on the selected Codex server and includes the paths in the message. Open a sent file from the conversation or Sources to preview or download it. The agent needs permission to read this directory. Files remain there until removed, including files written before a submission failed.
- When Codex asks a structured question, tap a suggestion to send it immediately. For a custom reply, type **Your answer** where available and choose **Submit**. On cards with several questions, tapping a suggestion for the last unanswered question sends all the answers together. The card stays visible with the answers after sending. Secret answers stay masked. **Find in chat** includes visible answers. Copying, sharing or reading the assistant reply leaves your answers out. Cards marked **Sends a chat reply** send a regular message or follow-up. Other cards answer the waiting request directly. Your composer draft and attachments stay separate.
- Steer or interrupt a turn, respond to approvals, and follow a busy session in read-only mode. **Fold actions between messages** is on by default in Settings. Expand **Run 3 actions**, for example, to see each step. The summary shows progress and elapsed time for the group when available. Finished groups have a static list icon. Once the latest action has loaded, its label stays on the summary line until another action arrives. Roxy requests details when you expand a group, search inside the chat or turn off action folding. Thinking continues the group timer without adding a row or increasing the action count. Turn folding off to see separate thinking summaries. Context compression keeps its own icon, progress and elapsed time between action groups. This also works inside **Activity** when **Fold completed turn activities** is on.
- The working bar counts active subagents. To read a subagent’s conversation or saved activity, choose a name under **Agents** in **Outputs and sources**. On wide screens this panel opens by default. On phones it closes when you choose an agent. The conversation is read-only. Choose **Main agent** to return to your draft and attachments.
- Open links or the Outputs and Sources panel to inspect files. On desktop, previews open in a pane that you can expand. Use the Close button to dismiss the file list or preview. On phones, previews use the full window. PDF pages render to the available pane width when you resize or rotate. The viewers support images with pinch zoom, PDF pages, code, Markdown, CSV/TSV, XLSX, DOCX, ZIP entry lists and browser-supported audio and video. Previews and downloads support files up to 16 MiB each. The server may impose a lower limit.
- Select **Preview** beside a visualization filename to load it from the conversation’s server. HTML opens as a static preview. You can inspect the original with **Show HTML source** or download it. For a trusted, self-contained chart that needs JavaScript, select **Run interactive HTML** each time you open it. The sandbox isolates the chart from chat and blocks external assets. Only run files you trust, since a script may still disclose file contents.

### iPhone layout

Roxy uses the [default standalone status bar](https://developer.apple.com/library/archive/documentation/AppleApplications/Reference/SafariHTMLRef/Articles/MetaTags.html). The system places the web view below the status bar. The app uses [Safari’s CSS safe-area variables](https://developer.apple.com/videos/play/wwdc2021/10029/?time=919) to position controls inside that view. At rest, the composer uses the larger of its normal margin and the bottom inset. Motion follows Reduce Motion.

Roxy uses [`viewport-fit=cover`](https://webkit.org/blog/7929/designing-websites-for-iphone-x/) and centers a column of buttons in the right inset when it has room for a control. This covers Duo outer portrait and inner landscape. The chat, navigation drawer, preview and Settings use the same rule. Floating menus, sheets and their contents stay within the safe area.

In wide portrait Home Screen windows the chat and sidebar start immediately below the status bar. The menu and sidebar Close button share a trailing column. [Apple’s Duo layout guidance](https://developer.apple.com/design/human-interface-guidelines/designing-for-iphone-duo) describes how SwiftUI and UIKit can read reserved regions. Safari supplies no bounds for individual indicators. On the iOS 27.3 Duo simulator the [deprecated translucent status bar](https://bugs.webkit.org/show_bug.cgi?id=317153#c2) allowed drawing controls beside the clock but intercepted taps there, including in fullscreen mode.

On [window resize](https://www.w3.org/TR/cssom-view-1/#resizing-viewports), Roxy rechecks its layout and refreshes the visible area for the composer. This covers switches between Duo displays that stay within the same layout breakpoint. [WebKit’s Duo guide](https://webkit.org/blog/18486/webkit-features-for-safari-27-1/) reports the same device posture for fully open and fully closed displays. Roxy relies on the viewport dimensions WebKit reports.

During text entry, Roxy asks Safari to [resize the layout for the onscreen keyboard](https://developer.apple.com/documentation/safari-release-notes/safari-27_3-release-notes) with `interactive-widget=resizes-content`. The [Visual Viewport API](https://developer.apple.com/documentation/safari-release-notes/safari-13-release-notes) supplies the visible height and offset for browsers that pan the page or resize only the visible area. When the available chat area becomes wider than it is tall, the header hides during editing to leave room for the working directory. The composer uses a compact margin above the keyboard. The transcript flexes to fill the space above the composer. There are no keyboard height estimates or fold-specific offsets.

On the iOS 27.3 Duo simulator, a new Home Screen install with the default status bar eliminated the extra gap below the composer in inner portrait. An existing icon retained the previous status bar behavior after reload. If the gap persists, save any draft, add the updated page from Safari again, and check the new icon before removing the old one.

## Icons

The editable artwork lives in [icon.svg](../Web/public/icon.svg). Run `npm --prefix Web run icons` with Chrome installed to regenerate the Home Screen and manifest PNGs, including the maskable variant. Rebuild the web app to update the service worker cache.

## Test

Build the web assets as above, install Chrome and the OpenAI Codex CLI, and run

```sh
swift build --scratch-path .build/web
(cd Web && npx playwright install webkit)
npm --prefix Web test
```

The browser suite launches an isolated Codex app-server with a local model fixture. Set `DEXY_CODEX` to an absolute executable path to override CLI discovery. Set `DEXY_WEB_PORT` if port 8371 is in use. For the separate native and core checks, run `./scripts/check`.
