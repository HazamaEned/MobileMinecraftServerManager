# MobileMinecraftServerManager
Mobile app for managing a Minecraft server from a phone while the host laptop is on.

## Repository layout

The Flutter application will live in `Frontend/`.

```text
Frontend/
├── assets/
│   ├── icons/
│   └── images/
├── lib/
│   ├── app/                  # App entry setup, navigation, and app-level composition
│   ├── core/                 # Shared config, networking, theme, and reusable widgets
│   └── features/
│       ├── console/          # Sending commands and viewing server output
│       ├── dashboard/        # Server overview and status
│       ├── server_control/   # Starting, stopping, and restarting the server
│       └── settings/         # App and connection settings
└── test/
    ├── core/
    └── features/
```

Keep feature-specific code inside its feature folder. As a feature grows, organize
it into `data/` (API and persistence), `domain/` (models and business rules), and
`presentation/` (screens and UI). Put code shared by multiple features in `lib/core/`.

The app is intended to let you run server commands, restart the server, and open
or close it remotely.


