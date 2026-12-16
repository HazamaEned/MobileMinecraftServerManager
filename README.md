# MobileMinecraftServerManager

Manage a Minecraft server running on a Windows 11 laptop from an Android phone on
the same Wi-Fi network.

From the app you can:

- Start, stop, restart, or force stop the server
- See live status, uptime, and startup progress
- Watch the console live and send commands
- See who is online, and kick, ban, op, or whitelist players
- Back up the world, and restart with a countdown that warns players

The backend also starts the server again if it crashes.

The laptop must be on and running the backend for the app to connect.

## How it works

| Part | Runs on | What it does |
| :--- | :--- | :--- |
| [`Backend/`](Backend/README.md) | Windows 11 laptop | Node.js service that launches your Minecraft `.bat` file and exposes it over HTTP and WebSocket on port `8787` |
| `Frontend/` | Android phone | Flutter app that connects to the backend |

## Setup

### 1. Laptop (backend)

Requires Node.js 20 or newer and a Minecraft server that starts from a `.bat` file.
There are no packages to install.

```powershell
cd Backend
npm run init-config
```

This creates `Backend/config.json` with a random `authToken`. Set `serverBatPath` in
that file to your server's `.bat` file, using double backslashes
(`C:\\MinecraftServer\\run.bat`), then start the backend:

```powershell
npm start
```

It prints the laptop's LAN IP address and port. If the phone can't connect, allow
inbound TCP port `8787` on the **Private** profile in Windows Defender Firewall.

### 2. Phone (app)

Build the APK on any computer with Flutter (Dart SDK 3.14.3 or newer), JDK 17+, and the Android
SDK:

```powershell
cd Frontend
flutter build apk --release
```

Copy `Frontend/build/app/outputs/flutter-apk/app-release.apk` to the phone and install
it. On the app's **Connection** screen, enter the laptop's LAN IP, the port, and the `authToken`
from `Backend/config.json`, then test the connection and save.

## Security

The backend is meant for a trusted home network. It uses plain HTTP, so don't expose
port `8787` directly to the internet. Anyone with the `authToken` can control the
server; `Backend/config.json` is gitignored and should never be committed.

## Development

```powershell
# Backend tests
npm --prefix Backend test

# Frontend checks
cd Frontend
flutter analyze
flutter test
```

```text
Backend/
├── src/                  # Config, .bat process management, HTTP API, WebSocket
└── test/
Frontend/
├── android/
├── lib/
│   ├── app/              # App setup and navigation
│   ├── core/             # Shared config, networking, theme, and widgets
│   └── features/
│       ├── console/
│       ├── dashboard/
│       ├── server_control/
│       └── settings/
└── test/
```

## More documentation

- [`Backend/README.md`](Backend/README.md): backend setup and API reference
- [`HANDOFF.md`](HANDOFF.md): current state and roadmap
- [`AGENTS.md`](AGENTS.md): architecture rules and conventions for contributors
