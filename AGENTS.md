# Working on Dexy

- Read [the design](docs/design.md) and the relevant backend notes before implementation.
- Track reusable deployment files and instructions, including the Dockerfile and Compose templates. Use fictional host details in examples. Keep real host names, addresses, paths, credentials, configuration, logs and deployment history in a private directory outside the checkout. Reserve the ignored `built/` directory for disposable build output.
- Preserve the networking, backend protocol, session plugin, and presentation boundaries. Keep JSON-RPC and server-specific fields out of SwiftUI.
- Keep backend code in the UI-free Swift package. Use the shared backend contract from the app and session plugins, and keep package tests independent of the iOS app.
- Reuse Apple frameworks or established, actively maintained third-party libraries for common problems. Prefer dependencies with demonstrated industry or community adoption and avoid duplicating proven implementations.
- Update the [compatibility matrix](docs/compatibility.md) and [Codex notes](docs/backends/codex.md) when supported behavior or durable protocol knowledge changes. Reserve `docs/decisions/` for architectural decisions.

## [Development workflow](docs/design.md#16-development-workflow)

- The user-facing session is the orchestrator. It delegates every request to subagents, including single fixes and read-only investigations. It sets acceptance criteria, coordinates dependencies and reports results. It never runs tests, integrates or merges changes, resolves conflicts or fixes review findings itself.
- The orchestrator and subagents communicate only as needed to do the work. Never poll or message each other just to give the user a progress update. Keep handoffs brief. The orchestrator answers user questions and summarizes the final outcome.
- Subagents follow the evidence across files and layers. They own implementation, documentation and small, focused commits on `feat/<feature-name>`. When dependencies emerge, flag them, pause conflicting edits and continue unaffected work. Report results and blockers.
- Run independent work in parallel. When the impact is unclear, investigate in parallel first. Give concurrent writers separate Git worktrees and branches. Allow one writer per checkout.
- Subagents batch minor edits and run only the smallest checks covering the change. Never run full suites after each edit. Only when broader coverage is absolutely necessary, ask the orchestrator for the specific test section and explain the remaining risk. The orchestrator delegates that run to a subagent.
- Assign integration and conflict resolution to the responsible subagents. Have an independent subagent review the integrated diff. Return findings to the authors for fixes and targeted rechecks. For layout changes, assign the iPhone Duo smoke checks in [Testing](docs/design.md#17-testing).
- Before ending each development turn with changes, assign one release subagent to [merge, push, deploy and verify the release](docs/design.md#publish-each-development-turn).
