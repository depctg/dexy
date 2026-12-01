# Working on Dexy

- Read [the design](docs/design.md) and the relevant backend notes before implementation.
- Preserve the networking, backend protocol, session plugin, and presentation boundaries. Keep JSON-RPC and server-specific fields out of SwiftUI.
- Run `./scripts/check` before merging. For layout changes, smoke-test the iPhone Duo outer and inner displays and the transition between them.
- Develop on `feat/<feature-name>` with small commits. After tests pass, request a subagent review, fix meaningful findings, rerun checks, and merge into `main`.
- Update the [compatibility matrix](docs/compatibility.md) and [Codex notes](docs/backends/codex.md) when supported behavior or durable protocol knowledge changes. Reserve `docs/decisions/` for architectural decisions.
