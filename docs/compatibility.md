# Compatibility

| Area | Current support |
| --- | --- |
| Web host | macOS 15+ with Swift 6.2+, Linux Docker on arm64. Same Swift session implementation as iOS. Operator-assigned targets, first on launch, switchable from the profile menu. External access control required |
| Roxy web UI | Chrome desktop and mobile WebKit. Composer model, reasoning, weekly limit and permissions. Draft retention through reconnects, single-line command summaries and manual copy on HTTP. Project history, search, archive and delete, session controls, approvals, goals, text and photo input, transcript plugins, optional activity folding, rich Markdown and a file viewer with resizable PDF pages. Chat actions stay available with the sidebar and preview open. See [web support and limits](web.md) |
| Roxy PWA | Safari installation guide, Home Screen launch and draft input on iPhone 17 Pro Max (iOS 27.3) and Duo (iOS 27.1 and 27.3) simulators. On 27.3, checked the installed app on a LAN through unfolding, rotation to inner portrait and refolding at standard size. Duo simulator checks also covered a draft with the software keyboard open across both displays and orientations. WebKit coverage includes offline launch, reconnect, system appearance, safe areas and viewport changes. No physical phone verification |
| App target | iPhone, iOS 26.0 or later |
| Development | Shared Xcode scheme, Xcode 27.1 or later |
| Codex app-server | WebSocket handshake, paginated thread listing, create, resume, archive, delete, persisted history, text input, active-turn follow-ups, and interrupt. Verified with CLI 0.172.0 |
| Home and Settings | Five recent sessions across saved targets, project directories, native full-width separators, and a searchable directory grouped by project. Includes swipe actions for archive and confirmed deletion, reachability, connection testing, and sanitized diagnostics |
| Shared local history | Dexy lists, resumes, and pages through a real TUI-created session. The TUI opens a Dexy-created session. When another client owns live access, the open transcript follows saved messages read-only and offers to retry live access. Image-heavy history is paged down to fit the 16 MiB frame limit. A single native item or legacy turn must fit that limit |
| Transcript | All 19 v2 transcript item types for Codex 0.172.0. Includes plain-text streaming, history paging to conversation boundaries, final reply timing, restoring interrupted replies captured on this device, live reasoning, expandable Run and File Edits rows, search, and optional folding of ended-turn activities. Ended replies support Markdown, LaTeX, HTTPS links, and pipe tables |
| Core package | UI-free `DexyCore` with one connector and one capability-based backend contract for the app and session plugins. Independent SwiftPM tests |
| Networking | WSS or HTTPS endpoint, loopback WS for development, system proxy, HTTP CONNECT and SOCKS5 configuration, composable Access and Bearer credentials in Keychain |
| Preview | Selectable bundled and server-backed text in a sheet. Native Quick Look popup with a trailing Done button for inline and server-backed images, PDFs, and other supported documents |
| Composer | Native multiline composer with a multi-photo picker, active-turn follow-ups, and a backend-provided slash-command catalog. The status sheet shows the session workspace, permission profile, and approval policy, and changes the working directory or permission profile on supported servers |
| Session lifecycle | Foreground reconnect retains loaded messages and recovers missed history. Read-only refresh follows the session socket and slows while idle. Per-session turn alerts are off by default and keep an active session open for the available background execution window |

The web integration suite uses CLI 0.178.0 and a local model fixture. Linux container checks covered target discovery, listing and opening a session with CLI 0.178.0.

Verified with Xcode 27.2 and Codex CLI 0.172.0 on iOS 27.1 at the standard text size. The iPhone Duo outer-display checks cover project and transcript search, read-only history with a second Codex writer, Run and reasoning disclosures, follow-up and interrupt, model and effort settings, shared TUI history, and server-backed text and PNG previews. Earlier checks also covered multi-photo selection and previews on the Duo inner display. A dark-appearance smoke test opened a Quick Look image on the Duo outer display, kept it open while unfolding and refolding the simulator, and dismissed it back to the conversation. A mixed Run and File Edits transcript was scrolled across both Duo displays, with both disclosures preserved through unfolding and refolding.

A focused PNG preview test checked that Done aligns with the conversation’s Search button in the folded Duo’s vertical toolbar, remains available when unfolded, and returns to the conversation after refolding.

For layout changes, check the conversation with and without an open preview in compact and expanded size classes, including the Duo fold transition. Check light and dark appearance at the standard iOS text size.
