# Dexy

Dexy has a native SwiftUI iPhone app and [Roxy](docs/web.md), an installable web app for desktop and iPhone. Both use the same Swift backend, session controller and plugins. The macOS CLI and Linux Docker image serve the web UI and its WebSocket connection.

In the iPhone app, add a Codex app-server in Settings, then open Recents to see the server’s sessions. Start or resume a session, load older messages, send text or images, and stop an active turn. The session displays approvals, input requests, and previews of linked server files. Bundled examples are available before you add a server. See the [design milestones](docs/design.md#implementation-milestones).

## Run the web app

Start a compatible Codex app-server on loopback port 4500, then run these commands from the checkout with Node 24 and Swift 6.2 or later.

```sh
npm --prefix Web ci
npm --prefix Web run build
swift run --scratch-path .build/web DexyWeb serve
```

Open [Roxy on localhost](http://127.0.0.1:8080). Roxy starts on the first configured server and remembers your choice when you switch. It relies on your access layer for authentication. See [Web setup](docs/web.md) for HTTPS, Docker, server assignments and offline installation.

## Develop the native app

Use Xcode 27.1 or later and an iPhone simulator. Open `Dexy.xcodeproj`, select the shared Dexy scheme, and run on iPhone Duo to try the session and preview sheet on both displays. The deployment target is iOS 26.0.

```sh
./scripts/check
# Exercise a local Codex app-server and its shared TUI history
./scripts/check --local-codex
# Or choose a specific simulator
./scripts/check 'platform=iOS Simulator,name=iPhone Duo,OS=latest'
```

The checks run SwiftPM core tests and the iOS app suite. For backend-only work, run `swift test --package-path Packages/DexyCore` without Xcode or a simulator open. Read the [design](docs/design.md), [Codex protocol notes](docs/backends/codex.md), and [compatibility matrix](docs/compatibility.md) before changing those areas.

## Operator setup for a compatible endpoint

A remote connection requires a reachable, authenticated WSS endpoint. The following example uses an existing Cloudflare Tunnel and Access application. Operators own the backend and tunnel configuration. Dexy does not install or manage `cloudflared`, and the topology requires no project-specific Linux proxy.

On the backend host, start app-server on loopback. Supply a capability-token file readable by the app-server process. Verify the available transport and flags with your installed `codex app-server --help`. The upstream WebSocket listener is experimental. [Codex app-server documentation](https://learn.chatgpt.com/docs/app-server#protocol)

```sh
codex app-server --listen ws://127.0.0.1:4500 \
  --ws-auth capability-token --ws-token-file /path/to/codex-ws-token
```

Route the public hostname to `http://127.0.0.1:4500` in the existing tunnel. For example, add a route above the catch-all in the tunnel ingress configuration. [Cloudflare Tunnel configuration](https://developers.cloudflare.com/cloudflare-one/networks/connectors/cloudflare-tunnel/do-more-with-tunnels/local-management/configuration-file/)

```yaml
ingress:
  - hostname: codex.example.com
    service: http://127.0.0.1:4500
  - service: http_status:404
```

Protect `codex.example.com` with an Access Service Auth policy for a service token. In Dexy, open **Settings → Add Server**, enter `wss://codex.example.com`, the Access client ID and secret, and the backend bearer token. Select **Test Connection** before saving. The Access credentials and backend bearer token are distinct and stored in Keychain. [Cloudflare Access service tokens](https://developers.cloudflare.com/cloudflare-one/access-controls/service-credentials/service-tokens/)

For development in the simulator, use `ws://127.0.0.1:4500` with a locally running server. To see your TUI sessions, run the server with the same Codex history store as the TUI. The `--local-codex` check runs an isolated loopback app-server and uses a real TUI to seed the shared history. A local model fixture supplies deterministic responses without an OpenAI account.
