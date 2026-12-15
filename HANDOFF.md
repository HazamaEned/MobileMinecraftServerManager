# HANDOFF.md

Current project state, architecture contract, and planning roadmap for **MobileMinecraftServerManager**.

## 1. Current State

### Completed
- **Repository & Documentation**:
  - `README.md` defines the `Frontend/` feature-first Flutter layout.
  - `.gitignore` excludes `Backend/config.json`, `node_modules/`, and `.env`.
- **Backend (`Backend/`)**:
  - Implemented as a zero-dependency Node.js (>=20, ESM) host companion for Windows 11.
  - Supports `--init` (`npm run init-config`) to generate `Backend/config.json` with a random `authToken`.
  - Manages the Minecraft `.bat` process (`start`, graceful `stop`, `force` kill, `restart`, stdin `command`, buffered logs, and auto-dismissing trailing `pause`).
  - Exposes HTTP REST API + WebSocket `/ws` on `0.0.0.0:8787` with Bearer token auth.
  - **Tests**: `npm --prefix Backend test` passes (10/10 tests across `apiServer.test.js`, `config.test.js`, `serverManager.test.js`).
- **Frontend (`Frontend/`)** — `flutter analyze` clean, `flutter test` passes (25/25):
  - Android-only Flutter project (`com.ened.mc_server_manager`) with `INTERNET`, cleartext LAN traffic, and backup disabled (preferences hold the token).
  - `core/`: connection config and storage, HTTP client for status and all `/api/server/*` calls, `LiveConnection` (auto-reconnecting WebSocket), theme, shared widgets.
  - `settings` (edit, test, save) and `dashboard` (live status, uptime, last exit, recent console) screens.
  - `server_control` card on the dashboard (start; stop, restart and force stop with confirmation) and `console` screen (live log, command input, quick commands).
  - The Dart client was run once against the real backend with a mock `.bat` (start, command, restart, stop).
  - v0.1.0 installed on the phone and connected to the laptop. v0.2.0 (controls and console) not yet tried on the phone.

### Build Environment
- `flutter build apk --release` works with JDK 25 (`flutter config --jdk-dir="<path>"`) and produces `Frontend/build/app/outputs/flutter-apk/app-release.apk`, signed with this machine's debug key.
- If Gradle fails to install the NDK ("Package ndk not found"), install it with the newer CLI: `android sdk install ndk/28.2.13676358` (in the SDK's `cmdline-tools/latest/bin`).

### Not Started Yet
- Controlling a real Minecraft `.bat` server from the phone.
- Phase 4 conveniences (QR setup, firewall helper).

---

## 2. Host & Network Model (Personal LAN Use)

1. **Windows 11 Laptop (Host)**:
   - Runs the Minecraft server via a `.bat` file (e.g., `C:\MinecraftServer\run.bat`).
   - Runs `Backend/` (`npm start` in `Backend/`), which binds to `0.0.0.0:8787` and prints the laptop's LAN IPv4 address(es).
   - Windows Defender Firewall must allow inbound TCP port `8787` on the **Private** network profile.
2. **Android Phone (Client)**:
   - Connected to the same Wi-Fi/LAN as the laptop.
   - Connects to `http://<laptop-lan-ip>:8787` (HTTP) and `ws://<laptop-lan-ip>:8787/ws?token=<authToken>` (WebSocket).

---

## 3. Backend API Contract

All endpoints except `GET /api/health` require `Authorization: Bearer <authToken>` (or `?token=<authToken>` on `/ws`).

### HTTP Endpoints
| Method & Path | Purpose | Request / Query | Response |
| :--- | :--- | :--- | :--- |
| `GET /api/health` | Reachability check (no auth) | — | `{ ok, service, version }` |
| `GET /api/status` | Server state & metadata | — | `{ status, ready, pid, uptimeMs, lastExit, ... }` (`status`: `offline` \| `starting` \| `running` \| `stopping`) |
| `GET /api/logs` | Buffered console lines | `?sinceId=0&limit=200` | Buffered log entries |
| `POST /api/server/start` | Launch `.bat` server | — | Updated status / error if already active |
| `POST /api/server/stop` | Stop server | Optional `{ "force": true }` | Stops via `stopCommand` (`stop`) or force-kills process tree after `stopTimeoutMs` |
| `POST /api/server/restart` | Graceful stop then start | — | Updated status |
| `POST /api/server/command` | Send command to stdin | `{ "command": "..." }` | Command acknowledgement |

### WebSocket (`WS /ws`)
- **Server -> Client** message `type`s:
  - `snapshot` — Initial status + recent buffered logs on connect
  - `status` — Server lifecycle state change
  - `log` — New console output line
  - `pong` — Heartbeat reply
  - `command_ack` — Confirmation of WS command
  - `error` — Error payload
- **Client -> Server** message `type`s:
  - `{ "type": "command", "command": "..." }`
  - `{ "type": "ping" }`

---

## 4. App Planning Roadmap

### Phase 1: Flutter & Android Bootstrap (done)
- Initialize Flutter inside `Frontend/` (preserving existing `assets/`, `lib/`, and `test/` layout).
- Configure Android settings:
  - App name, package ID, minSdk/targetSdk.
  - `INTERNET` permission and cleartext LAN traffic support (`usesCleartextTraffic` or `network_security_config.xml`).
- Choose core packages (e.g., `http` or `dio`, `web_socket_channel`, `shared_preferences`, state management).

### Phase 2: Core Layer (`lib/core/`) (done)
- **Config**: Model and local storage for `host`, `port` (default `8787`), and `authToken`.
- **Network**:
  - HTTP API client wrapping `/api/health`, `/api/status`, `/api/logs`, `/api/server/*`.
  - WebSocket client with auto-reconnect, `ping`/`pong` keepalive, and stream parsing for `snapshot`, `status`, and `log`.
- **Theme & Widgets**: Dark/Minecraft-friendly theme, connection status indicator, error banners.

### Phase 3: Features (`lib/features/`) (done)
1. **`settings`**:
   - Enter/save laptop LAN IP, port, and auth token.
   - "Test Connection" button calling `GET /api/health` and `GET /api/status` (verifies both reachability and token validity).
2. **`dashboard`**:
   - Live server status badge (`offline`, `starting`, `running`, `stopping`, `ready`).
   - PID, uptime, and last exit info.
   - Quick summary of recent console activity and connection state.
3. **`server_control`**:
   - Start, Stop (graceful), Force Stop (with confirmation dialog), and Restart buttons.
   - Proper loading/disabled states during transitions.
4. **`console`**:
   - Live auto-scrolling log viewer fed by `WS /ws` (`snapshot` + `log`).
   - Command input bar + send button (`command` over WS or `POST /api/server/command`).
   - Optional quick-command chips (`list`, `save-all`, `say `, `time set day`).

### Phase 4: Polish & Real-Device Testing
- Handle app lifecycle (pause/resume WebSocket cleanly when Android app goes to background/foreground).
- Optional convenience features: Windows Firewall setup helper script in `Backend/`, QR code printed by `Backend` CLI for fast token/IP entry in the app.
- Build and test Android APK on physical device over home Wi-Fi against a real Minecraft `.bat` server.

---

## 5. Design & Open Decisions for Planning
- **UI Design System**: Follow **shadcn/ui** design principles (clean neutral/zinc palette, crisp 1px borders, subtle card surfaces, clear typography, high-contrast status badges, and monospace styling for console logs). Implemented as a custom dark Material theme in `lib/core/theme/app_theme.dart`.
- **State management**: Plain `ChangeNotifier`, no package.
- **Connection UX**: Manual IP + token entry for now. QR code scan / mDNS auto-discovery still open.
- **Backend enhancements**: Whether to add a `GET /api/stats` or player-list parsing later, or keep the current API as-is for v1.
