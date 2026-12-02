# Compatibility

| Area | Current support |
| --- | --- |
| App target | iPhone, iOS 26.0 or later |
| Development | Shared Xcode scheme, Xcode 27.1 or later |
| Codex app-server | WebSocket handshake, paginated thread listing, create, resume, persisted history, text input, active-turn follow-ups, and interrupt. Verified with CLI 0.172.0 |
| Home and Settings | Multiple saved targets, reachability symbols in Recents, recent and archived sessions, connection testing, and sanitized diagnostics |
| Shared local history | Dexy lists, resumes, and pages through a real TUI-created session. The TUI opens a Dexy-created session. Image-heavy history is paged down to fit the 16 MiB frame limit. A single native item or legacy turn must fit that limit |
| Transcript | All 19 v2 transcript item types for Codex 0.172.0. Expandable Run rows show each command and its result. Reasoning and waits combine with the later reply, which shows elapsed time when available. Includes live plans, highlighted patches, and readable fallback |
| Core package | UI-free `DexyCore` with one connector and one capability-based backend contract for the app and session plugins. Independent SwiftPM tests |
| Networking | WSS or HTTPS endpoint, loopback WS for development, system proxy, HTTP CONNECT and SOCKS5 configuration, composable Access and Bearer credentials in Keychain |
| Preview | Bundled and server-backed text, images, PDF, and supported Quick Look documents in a sheet on both displays |
| Composer | One native multiline composer with a multi-photo picker for up to three images and a round Send or Stop control. Supports active-turn follow-ups and `/compact` completion. The status sheet selects model and reasoning effort and shows session and account details |

Verified with Xcode 27.2 and Codex CLI 0.172.0 on iOS 27.1 at the standard text size. The latest iPhone Duo outer-display checks cover Run and reasoning disclosures, selection of two photos, a live follow-up and a separate interrupt, model and effort settings, shared TUI history, live context usage, and server-backed text and PNG previews. Earlier checks also covered previews on the Duo inner display. The current composer and transcript refinements still need an inner-display and hinge-transition smoke test.

For layout changes, check the conversation with and without an open preview in compact and expanded size classes, including the Duo fold transition. Check light and dark appearance at the standard iOS text size.
