# Working on Dexy

- Read [the design](docs/design.md) and the relevant backend notes before implementation.
- Keep real host and deployment details out of Git, including names, addresses, paths, credentials, configuration, logs and release notes. Use fictional examples in tracked files. Keep local deployment work under the ignored `built/` directory and live configuration and secrets outside the checkout.
- Preserve the networking, backend protocol, session plugin, and presentation boundaries. Keep JSON-RPC and server-specific fields out of SwiftUI.
- Keep backend code in the UI-free Swift package. Use the shared backend contract from the app and session plugins, and keep package tests independent of the iOS app.
- Reuse Apple frameworks or established, actively maintained third-party libraries for common problems. Prefer dependencies with demonstrated industry or community adoption and avoid duplicating proven implementations.
- Run `./scripts/check` before merging. For layout changes, smoke-test the iPhone Duo outer and inner displays and the transition between them at the standard iOS text size.
- Develop on `feat/<feature-name>` with small commits. After tests pass, request a subagent review, fix meaningful findings, rerun checks, and merge into `main`.
- Update the [compatibility matrix](docs/compatibility.md) and [Codex notes](docs/backends/codex.md) when supported behavior or durable protocol knowledge changes. Reserve `docs/decisions/` for architectural decisions.
