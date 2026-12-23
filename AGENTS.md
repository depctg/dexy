# Working on Dexy

- Read [the design](docs/design.md) and the relevant backend notes before implementation.
- Track reusable deployment files and instructions, including the Dockerfile and Compose templates. Use fictional host details in examples. Keep real host names, addresses, paths, credentials, configuration, logs and deployment history in a private directory outside the checkout. Reserve the ignored `built/` directory for disposable build output.
- Preserve the networking, backend protocol, session plugin, and presentation boundaries. Keep JSON-RPC and server-specific fields out of SwiftUI.
- Keep backend code in the UI-free Swift package. Use the shared backend contract from the app and session plugins, and keep package tests independent of the iOS app.
- Reuse Apple frameworks or established, actively maintained third-party libraries for common problems. Prefer dependencies with demonstrated industry or community adoption and avoid duplicating proven implementations.
- Update the [compatibility matrix](docs/compatibility.md) and [Codex notes](docs/backends/codex.md) when supported behavior or durable protocol knowledge changes. Reserve `docs/decisions/` for architectural decisions.

## [Development workflow](docs/design.md#16-development-workflow)

- The user-facing session orchestrates every development request, including single features, bug fixes and read-only investigations. Delegate each outcome to a subagent with clear acceptance criteria.
- Subagents follow the evidence across files and layers. They own implementation, tests and documentation for their outcome. When dependencies emerge, flag them, pause conflicting edits and continue unaffected work. Report results and blockers.
- Run independent work in parallel. When the impact is unclear, investigate in parallel first. Give concurrent writers separate Git worktrees and branches. Allow one writer per checkout.
- The orchestrator coordinates shared behavior and interfaces, combines or sequences coupled work and controls shared Git operations. Only the orchestrator commits, merges, pushes and deploys. Make small, focused commits on `feat/<feature-name>` explaining what changed and why. Skip empty commits.
- Integrate against the latest `main`, test interactions even after a clean merge and run `./scripts/check`. For layout changes, smoke-test the iPhone Duo outer and inner displays and the transition between them at the standard iOS text size. After tests pass, have an independent subagent review the integrated diff. Fix meaningful findings and rerun checks.
- Before ending each development turn with changes, follow the [publication steps](docs/design.md#publish-each-development-turn). Merge reviewed work into `main`, push to `origin` without force, deploy the confirmed remote SHA to the configured Roxy instance and verify the release.
