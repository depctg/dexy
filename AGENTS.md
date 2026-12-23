# Working on Dexy

- Read [the design](docs/design.md) and the relevant backend notes before implementation.
- Track reusable deployment files and instructions, including the Dockerfile and Compose templates. Use fictional host details in examples. Keep real host names, addresses, paths, credentials, configuration, logs and deployment history in a private directory outside the checkout. Reserve the ignored `built/` directory for disposable build output.
- Preserve the networking, backend protocol, session plugin, and presentation boundaries. Keep JSON-RPC and server-specific fields out of SwiftUI.
- Keep backend code in the UI-free Swift package. Use the shared backend contract from the app and session plugins, and keep package tests independent of the iOS app.
- Reuse Apple frameworks or established, actively maintained third-party libraries for common problems. Prefer dependencies with demonstrated industry or community adoption and avoid duplicating proven implementations.
- Update the [compatibility matrix](docs/compatibility.md) and [Codex notes](docs/backends/codex.md) when supported behavior or durable protocol knowledge changes. Reserve `docs/decisions/` for architectural decisions.

## [Development workflow](docs/design.md#16-development-workflow)

- The user-facing session orchestrates and delegates every development request to one or more subagents. This includes single features, bug fixes and read-only investigations. Give each subagent a goal, scope, ownership of any edits and acceptance checks.
- Run independent assignments in parallel when useful. Sequence dependencies. For overlapping edits, take turns or use separate Git worktrees and reconcile the changes before testing.
- Subagents stay within their assignments, run focused checks and report changes, results and blockers. Leave delegation and shared Git operations to the orchestrator.
- The orchestrator integrates changes on `feat/<feature-name>` in small commits. Run `./scripts/check` before merging. For layout changes, smoke-test the iPhone Duo outer and inner displays and the transition between them at the standard iOS text size.
- After tests pass, have a subagent who did not implement the changes review the integrated diff. Fix meaningful findings, rerun checks and merge into `main`.
