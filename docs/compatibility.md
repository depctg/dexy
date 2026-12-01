# Compatibility

| Area | Current support |
| --- | --- |
| App target | iPhone, iOS 26.0 or later |
| Development | Shared Xcode scheme, Xcode 27.1 or later |
| Codex app-server | WebSocket handshake, paginated thread listing, create, resume, persisted history, text input, and interrupt. Verified with CLI 0.172.0 |
| Home and Settings | Multiple saved targets, recent and archived sessions, connection testing, and sanitized diagnostics |
| Shared local history | Dexy lists, resumes, and pages through a real TUI-created session. The TUI opens a Dexy-created session. Image-heavy history is paged down to fit the 16 MiB frame limit. A single native item or legacy turn must fit that limit |
| Transcript | Streaming assistant text, reasoning summaries and command output, Markdown blocks and code, interactive approvals and structured input, and readable fallback |
| Core package | UI-free `DexyCore` with one connector and one capability-based backend contract for the app and session plugins. Independent SwiftPM tests |
| Networking | WSS or HTTPS endpoint, loopback WS for development, system proxy, HTTP CONNECT and SOCKS5 configuration, composable Access and Bearer credentials in Keychain |
| Preview | Bundled and server-backed text, images, PDF, and supported Quick Look documents. Compact sheet and expanded preview column |
| Composer | Multiline text, native photo attachments, interrupt, and `/compact` completion for Codex |

Verified with Xcode 27.2 on the iOS 27.1 iPhone Duo outer display in light appearance at the standard text size and dark appearance at Accessibility Large. The local Codex UI test saves an authenticated target, restores it after relaunch, continues a TUI-created thread, and opens a server file. A separate simulator test changes the app’s size class and available layout to verify that an open preview moves between the sheet and the conversation column without losing its content. The inner display, hardware pose controls, and other iPhone models await smoke testing.

For layout changes, check the conversation with and without an open preview in compact and expanded size classes, including the Duo fold transition. Check light and dark appearance and an accessibility Dynamic Type size.
