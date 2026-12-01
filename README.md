# Dexy

Dexy is a native SwiftUI iPhone client for coding-agent backends. The initial project opens bundled Codex app-server example sessions, including a conversation, an approval request, and a text artifact preview. Settings shows example targets and connection status. Live connections and sending input are planned.

## Develop

Use Xcode 27.1 or later and an iPhone simulator. Open `Dexy.xcodeproj`, select the shared Dexy scheme, and run on iPhone Duo to try the compact session and the expanded preview. The deployment target is iOS 26.0.

```sh
./scripts/check
# Or choose a specific simulator
./scripts/check 'platform=iOS Simulator,name=iPhone Duo,OS=latest'
```

The checks cover Codex message decoding, UI interpretation, preview link handling, and navigation through the example app. Read the [design](docs/design.md), [Codex protocol notes](docs/backends/codex.md), and [compatibility matrix](docs/compatibility.md) before changing those areas.

## Operator setup for a compatible endpoint

A future live connection will require a reachable, authenticated WSS endpoint. The following example uses an existing Cloudflare Tunnel and Access application. Operators own the backend and tunnel configuration. Dexy does not install or manage `cloudflared`, and the topology requires no project-specific Linux proxy.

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

Protect `codex.example.com` with an Access Service Auth policy for a service token. The planned server settings will take `wss://codex.example.com`, the Access client ID and secret, and the backend bearer token. The Access client credentials and backend token are distinct. [Cloudflare Access service tokens](https://developers.cloudflare.com/cloudflare-one/access-controls/service-credentials/service-tokens/)
