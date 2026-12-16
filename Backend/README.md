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
- `GET /api/status` — Current status (`offline`, `starting`, `running`, `stopping`), `ready`, `pid`, `uptimeMs`, `lastExit` (with `crashed`), `scheduledRestart` (`null` or `{ remainingMs, reason: "user" | "crash", backup }`), `crashRestarts` (`{ count, max, gaveUp }`)
- `GET /api/logs?sinceId=0&limit=200` — Buffered console output lines
- `POST /api/server/start` — Launches the configured `.bat` script
- `POST /api/server/stop` — Sends `stop` (or force-kills process tree with `{ "force": true }` or after `stopTimeoutMs`)
- `POST /api/server/restart` — Gracefully stops if active, then starts again. With `{ "delaySeconds": 0-3600, "backup": true }` (either one) it returns once the restart is scheduled; players are warned in chat, and a backup is taken while the server is down
- `POST /api/server/restart/cancel` — Cancels a scheduled restart, including one following a crash
- `GET /api/players` — `{ online: [names], max }`, read from the console (`max` is `null` until `list` has run)
- `GET /api/backups` — `{ running, percent, lastError, items: [{ name, createdAt, sizeBytes }] }`, newest first. `percent` is 0-100 by size while files are being archived, otherwise `null`
- `POST /api/backups` — Starts a world backup in the background and returns the same shape
- `POST /api/server/command` — Sends `{ "command": "..." }` to server stdin
- `WS /ws` — Streams `{ type: "snapshot" | "status" | "log" | "players" | "backups" | "pong" | "command_ack" | "error" }` and accepts `{ type: "command", command }` / `{ type: "ping" }`

## World Backups

Backups are zip files in `mcm-backups` inside the server folder, or in `backupDirectory` if set. To keep them on another drive, set `"backupDirectory": "D:\\mcm-backups"` in `config.json` (backslashes are doubled in JSON) and restart the companion. Existing backups are not moved; move the zips yourself to keep them in the list. The newest `maxBackups` (default 10) are kept and older ones are deleted. If the server is running, saving is paused while the world is copied. Start, stop and restart are refused until a backup finishes.

To restore one, stop the server, move the current world folder somewhere safe, and extract the zip into the server folder.

## Restarting After a Crash

If the server exits without being told to stop (from the app, the console or in game), it is started again after `autoRestartDelayMs` (default 10 seconds). After `autoRestartMaxAttempts` (3) within `autoRestartWindowMs` (10 minutes) it is left offline. Set `autoRestart` to `false` to turn this off.

If your `.bat` file restarts the server in a loop itself, the companion does not see those crashes.

## Tests

```powershell
npm test
```
