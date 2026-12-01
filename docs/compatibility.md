# Compatibility

| Area | Current support |
| --- | --- |
| App target | iPhone, iOS 26.0 or later |
| Development | Shared Xcode scheme, Xcode 27.1 or later |
| Codex app-server | WebSocket handshake, paginated thread listing, create, resume, persisted history, text input, and interrupt. Verified with CLI 0.172.0 |
| Home and Settings | Multiple saved targets, recent and archived sessions, connection testing, and sanitized diagnostics |
| Shared local history | Dexy lists, resumes, and pages through a real TUI-created session. The TUI opens a Dexy-created session. The integration suite also opens a history reply larger than 1 MiB |
| Transcript | Completed user and assistant messages, reasoning summaries, command activity, recorded approvals, and readable fallback |
| Networking | WSS or HTTPS endpoint, loopback WS for development, system proxy, HTTP CONNECT and SOCKS5 configuration, composable Access and Bearer credentials in Keychain |
| Preview | Bundled text. Compact sheet and expanded conversation with a preview column |
| Planned | Streaming deltas, interactive approvals and structured input, command completion, remote files and attachments |

Verified with Xcode 27.2 on the iOS 27.1 iPhone Duo outer display in light appearance at the standard text size and dark appearance at Accessibility Large. The inner display, fold transitions, and other iPhone models await smoke testing.

For layout changes, check the conversation with and without an open preview in compact and expanded size classes, including the Duo fold transition. Check light and dark appearance and an accessibility Dynamic Type size.
