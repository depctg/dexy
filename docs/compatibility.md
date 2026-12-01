# Compatibility

| Area | Current support |
| --- | --- |
| App target | iPhone, iOS 26.0 or later |
| Development | Shared Xcode scheme, Xcode 27.1 or later |
| Codex app-server | WebSocket initialize handshake, verified with CLI 0.172.0. Bundled v2 examples for completed items, approval display, and unknown messages |
| Home and Settings | Example sessions, multiple saved targets, connection testing, and sanitized diagnostics |
| Networking | WSS or HTTPS endpoint, loopback WS for development, system proxy, HTTP CONNECT and SOCKS5 configuration, composable Access and Bearer credentials in Keychain |
| Preview | Bundled text. Compact sheet and expanded conversation with a preview column |
| Planned | Live session operations including shared TUI history, streaming, composer, approval replies, remote files and attachments |

Verified with Xcode 27.2 on the iOS 27.1 iPhone Duo outer display in light appearance at the standard text size and dark appearance at Accessibility Large. The inner display, fold transitions, and other iPhone models await smoke testing.

For layout changes, check the conversation with and without an open preview in compact and expanded size classes, including the Duo fold transition. Check light and dark appearance and an accessibility Dynamic Type size.
