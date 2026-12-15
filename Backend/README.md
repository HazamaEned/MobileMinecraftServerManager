# Backend (Host Companion)

Lightweight zero-dependency Node.js companion service that runs on your Windows 11 laptop and exposes your Minecraft `.bat` server over LAN (or a tunnel) for the Flutter mobile app.

## Setup (Windows 11)

1. Open PowerShell in `Backend/`:
   ```powershell
   cd Backend
   npm run init-config
   ```
   This creates `Backend/config.json` (ignored by git) with a freshly generated `authToken`.

2. Edit `Backend/config.json` and set `serverBatPath` to your Minecraft `.bat` file (for example, `C:\\MinecraftServer\\run.bat`).
   - `workingDirectory` defaults to the folder containing your `.bat` file, so `@user_jvm_args.txt` and relative paths work automatically.
   - `autoDismissPause` defaults to `true`, so a trailing `pause` in your `.bat` file will not hang the server after `stop` or a crash.

3. Start the host companion:
   ```powershell
   npm start
   ```
   It prints your laptop's LAN IP(s) and port (default `8787`).

4. **Windows Firewall (for phone access on the same Wi-Fi):**
   If your phone cannot reach `http://<laptop-lan-ip>:8787/api/health`, allow TCP port `8787` on your **Private** network profile in Windows Defender Firewall.

## API Summary

All endpoints except `/api/health` require `Authorization: Bearer <authToken>` (or `?token=<authToken>` on `/ws`).

- `GET /api/health` — Reachability check (`{ ok, service, version }`)
- `GET /api/status` — Current status (`offline`, `starting`, `running`, `stopping`), `ready`, `pid`, `uptimeMs`, `lastExit`
- `GET /api/logs?sinceId=0&limit=200` — Buffered console output lines
- `POST /api/server/start` — Launches the configured `.bat` script
- `POST /api/server/stop` — Sends `stop` (or force-kills process tree with `{ "force": true }` or after `stopTimeoutMs`)
- `POST /api/server/restart` — Gracefully stops if active, then starts again
- `POST /api/server/command` — Sends `{ "command": "..." }` to server stdin
- `WS /ws` — Streams `{ type: "snapshot" | "status" | "log" | "pong" | "command_ack" | "error" }` and accepts `{ type: "command", command }` / `{ type: "ping" }`

## Tests

```powershell
npm test
```
