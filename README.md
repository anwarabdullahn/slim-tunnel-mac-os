# Slim Tunnel for macOS

A lightweight macOS menu bar app for exposing Docker container ports as public tunnels using [Slim](https://slim.sh).

## Features

- **Live container list** — automatically discovers running Docker containers grouped by Docker Compose project
- **One-click tunnels** — expose any published port as a public URL with a single click
- **Tunnel status** — real-time status indicators (🟢 active, 🟡 starting/stopping, 🔴 failed)
- **Tunnel actions** — copy URL, open in browser, retry failed tunnels, stop tunnels
- **Auto-refresh** — container list refreshes every 20 seconds in the background
- **Launch at Login** — optionally start the app automatically on macOS login
- **Auto-install** — installs the `slim` CLI automatically if not found

## Requirements

- macOS 13 (Ventura) or later
- [Docker Desktop](https://www.docker.com/products/docker-desktop/) running
- Internet connection (for tunnel activation)

## Installation

### Build a release app bundle

```bash
git clone git@github.com:anwarabdullahn/slim-tunnel-mac-os.git
cd slim-tunnel-mac-os
./build-release.sh
```

This produces `release/Slim Tunnel.app`. Drag it into your `/Applications` folder.

> **First launch:** right-click → **Open** to bypass Gatekeeper (unsigned build). After that it opens normally.

> The `slim` CLI is installed automatically on first launch if not already present.

## Usage

1. Launch the app — it appears as an icon (`↔`) in your menu bar
2. Click the icon to open the menu
3. Under **Running Containers**, find your container and select a port to expose
4. The tunnel will appear under **Active Tunnels** while it connects
5. Once active, click the tunnel entry to copy the URL or open it in the browser

### Settings

Open the **Settings** submenu to:
- **Launch at Login** — toggle whether the app starts automatically with macOS

## How it works

The app wraps the `slim share` CLI command. When you expose a port, it runs:

```bash
slim share --port <hostPort>
```

Slim establishes a secure tunnel and returns a public URL. The app monitors the process output to detect activation, errors, and termination, updating the UI accordingly.

## Project structure

```
Sources/
  SlimCore/               # Core logic (no UI dependency)
    Models/               # TunnelState, ContainerModels
    Services/             # DockerService, SlimService, CommandRunner
    State/                # TunnelStore
    Utilities/            # SlimErrorMapper, SlimURLParser
    ViewModels/           # MenuBarViewModel
  SlimMenuBarApp/         # SwiftUI menu bar app
    SlimMenuBarApp.swift  # App entry point
    MenuBarContentView.swift
Tests/
  SlimCoreTests/          # Unit tests for core logic
```

## License

MIT
