# Compatibility

| Area | Current support |
| --- | --- |
| App target | iPhone, iOS 26.0 or later |
| Development | Shared Xcode scheme, Xcode 27.1 or later |
| Codex app-server | WebSocket handshake, paginated thread listing, create, resume, persisted history, text input, and interrupt. Verified with CLI 0.172.0 |
| Home and Settings | Multiple saved targets, reachability symbols in Recents, recent and archived sessions, connection testing, and sanitized diagnostics |
| Shared local history | Dexy lists, resumes, and pages through a real TUI-created session. The TUI opens a Dexy-created session. Image-heavy history is paged down to fit the 16 MiB frame limit. A single native item or legacy turn must fit that limit |
| Transcript | Streaming assistant text, reasoning summaries and command output, Markdown blocks and code, interactive approvals and structured input, and readable fallback |
| Core package | UI-free `DexyCore` with one connector and one capability-based backend contract for the app and session plugins. Independent SwiftPM tests |
| Networking | WSS or HTTPS endpoint, loopback WS for development, system proxy, HTTP CONNECT and SOCKS5 configuration, composable Access and Bearer credentials in Keychain |
| Preview | Bundled and server-backed text, images, PDF, and supported Quick Look documents. Compact sheet and expanded preview column |
| Composer | Multiline text, native photo attachments, interrupt, and `/compact` completion for Codex. The status row and sheet show goal, working directory, reasoning effort, account state, and reported weekly and context usage |

Verified with Xcode 27.2 on iOS 27.1 using the iPhone Duo outer and inner displays. The authenticated UI workflow checks Recents reachability, opens the status sheet, continues a TUI-created thread, displays live context usage, and opens a server file. Core tests check quota and account event parsing. A separate test changes the app’s size class and available layout to verify that an open preview moves between the sheet and the conversation column without losing its content. The hinge-driven display switch and other iPhone models await smoke testing.

For layout changes, check the conversation with and without an open preview in compact and expanded size classes, including the Duo fold transition. Check light and dark appearance at the standard iOS text size.
