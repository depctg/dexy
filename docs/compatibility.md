# Compatibility

| Area | Current support |
| --- | --- |
| App target | iPhone, iOS 26.0 or later |
| Development | Shared Xcode scheme, Xcode 27.1 or later |
| Codex app-server | WebSocket handshake, paginated thread listing, create, resume, persisted history, text input, and interrupt. Verified with CLI 0.172.0 |
| Home and Settings | Multiple saved targets, reachability symbols in Recents, recent and archived sessions, connection testing, and sanitized diagnostics |
| Shared local history | Dexy lists, resumes, and pages through a real TUI-created session. The TUI opens a Dexy-created session. Image-heavy history is paged down to fit the 16 MiB frame limit. A single native item or legacy turn must fit that limit |
| Transcript | All 19 v2 transcript item types for Codex 0.172.0, with live plans and activity, styled reasoning, highlighted commands and patches, and readable fallback |
| Core package | UI-free `DexyCore` with one connector and one capability-based backend contract for the app and session plugins. Independent SwiftPM tests |
| Networking | WSS or HTTPS endpoint, loopback WS for development, system proxy, HTTP CONNECT and SOCKS5 configuration, composable Access and Bearer credentials in Keychain |
| Preview | Bundled and server-backed text, images, PDF, and supported Quick Look documents in a sheet on both displays |
| Composer | Multiline text, native photo attachments, interrupt, and `/compact` completion for Codex. The status sheet selects model and reasoning effort and shows session and account details |

Verified with Xcode 27.2 and Codex CLI 0.172.0 on the iOS 27.1 iPhone Duo outer and inner simulator displays at the standard text size. The authenticated UI workflow changes model and reasoning effort from the status sheet, continues a TUI-created thread, displays live context usage, and opens server-backed text and PNG sheets. Core and plugin tests cover model settings, quota parsing, item rendering, and file approval revisions. The hinge-driven display switch and other iPhone models await smoke testing.

For layout changes, check the conversation with and without an open preview in compact and expanded size classes, including the Duo fold transition. Check light and dark appearance at the standard iOS text size.
