# AGENTS.md

Instructions and conventions for AI coding agents and contributors working on **MobileMinecraftServerManager**.

## Project Overview

**MobileMinecraftServerManager** is a personal-use mobile app and host companion for managing a Minecraft server running on a Windows 11 laptop via a `.bat` launcher, controlled from an Android phone over the same local Wi-Fi network (LAN).

- **`Backend/`** — Zero-dependency Node.js (>=20, ESM) host companion service that runs on the Windows 11 laptop, spawns and manages the Minecraft `.bat` process, captures console output, and exposes an HTTP + WebSocket API on port `8787` (default).
- **`Frontend/`** — Flutter application targeting **Android** (personal use, sideloaded/debug/release APK). See `HANDOFF.md` for which screens exist.

## Repository Structure

```text
MobileMinecraftServerManager/
├── Backend/
│   ├── config.example.json       # Template for local Backend/config.json (gitignored)
│   ├── package.json              # Node.js ESM package (no external dependencies)
│   ├── README.md                 # Host setup & API reference
│   ├── src/
│   │   ├── index.js              # CLI entry point (--init and server startup)
│   │   ├── config.js             # Config loading, defaults, env overrides, validation
│   │   ├── serverManager.js      # .bat process lifecycle, stdin commands, log ring buffer, scheduled/crash restarts
│   │   ├── backupManager.js      # World backups (zip via Windows' tar.exe)
│   │   ├── playerTracker.js      # Online players, read from console output
│   │   ├── apiServer.js          # HTTP REST API + bearer auth middleware
│   │   └── websocket.js          # Minimal RFC 6455 WebSocket server (/ws)
│   └── test/                     # Node built-in test runner (node --test)
└── Frontend/
    ├── assets/
    │   ├── icons/
    │   └── images/
    ├── lib/
    │   ├── app/                  # App entry setup, navigation, and app-level composition
    │   ├── core/                 # Shared config, networking, theme, and reusable widgets
    │   │   ├── config/
    │   │   ├── network/
    │   │   ├── theme/
    │   │   └── widgets/
    │   └── features/
    │       ├── backups/          # Creating and listing world backups
    │       ├── console/          # Sending commands and viewing live server output
    │       ├── dashboard/        # Server overview and status
    │       ├── players/          # Online players and moderation
    │       ├── server_control/   # Starting, stopping, and restarting the server
    │       └── settings/         # Laptop IP, port, token, and connection testing
    └── test/
        ├── core/
        └── features/
```

## Architecture & Design Rules

### Backend (`Backend/`)
- **Zero external dependencies**: Keep `Backend/` dependency-free using Node.js built-in modules (`http`, `crypto`, `child_process`, `fs`, `os`, `path`) unless there is a compelling reason approved by the user.
- **Windows `.bat` handling**: The server is launched via a `.bat` file (with `workingDirectory` defaulting to the `.bat` file's parent directory so `@user_jvm_args.txt` and relative paths resolve). `autoDismissPause` defaults to `true` so trailing `pause` prompts do not hang the process on exit.
- **Authentication**: All HTTP endpoints except `GET /api/health` require `Authorization: Bearer <authToken>`. WebSocket `/ws` requires `?token=<authToken>` (or Bearer header). Never weaken or bypass auth checks.
- **Secrets**: `Backend/config.json` contains `authToken` and local paths; it is gitignored and must never be committed.

### Frontend (`Frontend/`)
- **Target platform**: Android first (personal use on a local LAN).
- **Feature-first organization**: Keep feature-specific code inside `lib/features/<feature>/`, organized into:
  - `data/` — API/WebSocket clients, DTOs, local persistence
  - `domain/` — Models, state, business rules
  - `presentation/` — Screens, widgets, controllers
- **Shared code**: Put cross-feature config, networking, theme, and reusable UI components in `lib/core/`.
- **LAN HTTP/WS on Android**: Because the backend serves plain HTTP/WS on a local LAN IP (e.g. `http://192.168.x.x:8787`), Android builds must explicitly allow cleartext traffic for LAN/development use (e.g., via `android:usesCleartextTraffic="true"` or an Android `network_security_config.xml`).
- **Resilient networking**: The phone may sleep, switch Wi-Fi, or open the app while the laptop backend is offline. Always handle timeouts, connection errors, and WebSocket reconnection gracefully without crashing.

## Verification Commands

- **Backend tests** (run from repo root or `Backend/`):
  ```powershell
  npm --prefix Backend test
  ```
- **Frontend checks**:
  ```powershell
  cd Frontend; flutter analyze; flutter test
  ```

## Working Guidelines

- Check `HANDOFF.md` at the start of a session to see the current project state, verified test status, and planned next steps.
- Update `HANDOFF.md` whenever a milestone is completed, an API contract changes, or new open decisions arise.
- Do not modify `Backend/` API contracts without updating both `Backend/README.md` and `HANDOFF.md`.
