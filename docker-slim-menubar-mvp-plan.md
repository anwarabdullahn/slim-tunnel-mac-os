# Docker + Slim Native macOS (Swift) Menu Bar App Plan

## Summary

Build a native macOS menu bar app in Swift/SwiftUI that lists running Docker containers and lets users expose a selected published port to the internet using `slim share`.

## Target Stack

- Language: Swift 5.10+
- UI: SwiftUI with `MenuBarExtra` (macOS 13+) and AppKit interop where needed
- Process execution: `Foundation.Process` + `Pipe`
- Concurrency: Swift Concurrency (`async/await`, `Task`, `actor`)
- State: `@MainActor` observable store (`ObservableObject` / `@Observable`)
- Testing: XCTest

## Problem

Developers can run apps in Docker quickly, but sharing them externally still requires manual CLI steps and command-line process management.

## Goals

- Show all running containers, similar to `docker ps`.
- Show published host ports per container.
- Allow one-click tunnel creation with Slim for a selected host port.
- Display active tunnel URL and provide copy/stop actions.
- Auto-install Slim when missing, with visible install progress and retry.
- Keep UX lightweight and menu-bar-first.

## Non-Goals (MVP)

- Building a full Docker GUI replacement.
- Managing Docker networks, volumes, or images.
- Multi-user team management for shared tunnels.
- Custom Slim subdomain/password features.
- Persisted history of previous tunnels.

## User Stories

1. As a developer, I can open a menu bar app and see my currently running containers.
2. As a developer, I can choose a container port and expose it publicly with one click.
3. As a developer, I can copy the generated public URL quickly.
4. As a developer, I can stop the tunnel without dropping back to Terminal.

## Functional Requirements

| ID   | Requirement                 | Notes                                                        |
| ---- | --------------------------- | ------------------------------------------------------------ |
| FR-1 | List running containers     | Backed by Docker CLI (`docker ps`)                           |
| FR-2 | Show published ports        | Only host-published ports are exposable                      |
| FR-3 | Expose port via Slim        | Run `slim share --port <hostPort>`                           |
| FR-4 | Show tunnel URL             | Parse from Slim stdout                                       |
| FR-5 | Stop tunnel                 | Terminate tracked Slim process                               |
| FR-6 | Refresh state               | Manual refresh + optional polling                            |
| FR-7 | Handle missing dependencies | Detect Docker prerequisite and runtime Slim availability     |
| FR-8 | Auto-install Slim           | If `slim` is missing, download/install automatically in-app  |
| FR-9 | Auth handling               | MVP does not preflight `slim login`; show actionable runtime errors |

## Technical Constraints

- Slim tunnels expose host ports, not container-only internal ports.
- `slim share` is a long-running foreground process.
- Slim currently does not provide a documented JSON output for `share`.
- First-time Slim setup may require system permissions (cert trust, networking rules).
- Slim installation flow must handle network/download failures and partial installs safely.
- Slim license is PolyForm Shield 1.0.0; legal review is needed before commercial distribution.

## Proposed Architecture

### High-Level Components

1. `CommandRunner`: thin wrapper around `Process` for launching commands, streaming stdout/stderr, and handling termination.
2. `InstallerService`: installs/upgrades Slim when missing.
3. `DockerService`: discovers containers and published ports by calling Docker CLI.
4. `SlimService`: starts, tracks, and stops `slim share` processes.
5. `TunnelStore`: `@MainActor` in-memory state of active tunnels and statuses.
6. `MenuBarViewModel`: coordinates services and user actions.
7. `MenuBarUI`: `MenuBarExtra` rendering + actions.

### Suggested Swift Module Layout

1. `SlimMenuBarApp.swift` (app entry + menu bar scene)
2. `Models/` (`RunningContainer`, `ContainerPort`, `TunnelState`)
3. `Services/` (`CommandRunner`, `InstallerService`, `DockerService`, `SlimService`, `DependencyService`)
4. `State/` (`TunnelStore`, `MenuBarViewModel`)
5. `Utilities/` (URL extraction, logging, validation)
6. `Tests/` (XCTest for parsers and service behavior)

### Process Model

1. App starts and checks Docker availability.
2. App checks Slim binary and auto-installs if missing.
3. App fetches running containers and renders the menu.
4. User selects `Expose` on a host port.
5. App spawns `slim share --port <hostPort>` via `Process` and streams stdout.
6. URL is parsed and stored; UI switches from `Starting` to `Active`.
7. User selects `Stop`; app sends interrupt (`SIGINT`) then force terminates on timeout.
8. On app quit, all tracked tunnel processes are terminated cleanly.

### Command Contracts

| Purpose                           | Command                                           | Parsing Strategy                                   |
| --------------------------------- | ------------------------------------------------- | -------------------------------------------------- |
| List containers                   | `docker ps --format '{{json .}}'`                 | Parse NDJSON line-by-line with `JSONDecoder`       |
| Inspect ports (optional fallback) | `docker inspect <containerId>`                    | Parse JSON port mappings into Swift structs         |
| Install Slim                      | Scripted download/install sequence                | Parse installer output and map to install states    |
| Start tunnel                      | `slim share --port <hostPort>`                    | Parse streamed stdout for first `https://` URL      |
| Stop tunnel                       | Process signal (`SIGINT` then force kill timeout) | Track `Process` instance and termination state      |

### Data Model (MVP, Swift)

```swift
struct ContainerPort: Codable, Identifiable {
    let id = UUID()
    let hostPort: Int
    let containerPort: Int
    let protocolType: TransportProtocol

    enum TransportProtocol: String, Codable {
        case tcp
        case udp
    }
}

struct RunningContainer: Codable, Identifiable {
    let id: String
    let name: String
    let image: String
    let status: String
    let ports: [ContainerPort]
}

struct TunnelState: Identifiable {
    let id: UUID
    let containerId: String
    let containerName: String
    let hostPort: Int
    var status: TunnelStatus
    var publicURL: URL?
    var errorMessage: String?
    let startedAt: Date

    enum TunnelStatus {
        case starting
        case active
        case stopping
        case failed
    }
}
```

## UX Plan (Menu Bar)

### Top-Level Menu Sections

1. `Running Containers`
2. `Active Tunnels`
3. `Actions` (Refresh, Settings, Quit)

Rendered with `MenuBarExtra` content and refreshed through `MenuBarViewModel` published state.

### Container Row Actions

1. `Expose <hostPort>` for each published host port.
2. `Open Logs` (optional, post-MVP).
3. Disabled state with tooltip when no published ports exist.

### Tunnel Row Actions

1. `Copy URL`
2. `Open in Browser`
3. `Stop Tunnel`

### Error and Empty States

1. Docker not running.
2. Slim install failed (with retry action).
3. Slim runtime auth/permission error (actionable message from CLI output).
4. No running containers.
5. Container has no published ports.

## Security and Reliability

- Never store tunnel passwords or tokens in plaintext app logs.
- Redact sensitive CLI output before persisting diagnostics.
- Kill orphan tunnel processes on app shutdown.
- Add startup reconciliation to detect stale tracked tunnels.
- Keep app unsandboxed for MVP if needed to execute external CLIs; revisit entitlements before distribution.

## Delivery Plan

| Phase   | Scope                                           | Exit Criteria                                              |
| ------- | ----------------------------------------------- | ---------------------------------------------------------- |
| Phase 1 | Swift app foundation and menu bar shell         | App launches via `MenuBarExtra` on macOS 13+              |
| Phase 2 | Dependency checks + auto-install Slim           | Missing Slim is installed in-app with success/failure UX   |
| Phase 3 | Container listing with published ports          | Menu renders live `docker ps` data                         |
| Phase 4 | Tunnel lifecycle and multi-tunnel management    | User can expose/stop one or many tunnels reliably          |
| Phase 5 | Hardened UX and MVP packaging                   | Stable errors, polished UX, internal distribution-ready    |

## Implementation Checklist

1. Bootstrap a native macOS app (SwiftUI + `MenuBarExtra`).
2. Implement `CommandRunner` wrapper over `Process`/`Pipe`.
3. Implement `InstallerService` for auto-installing Slim with progress + retry.
4. Implement `DockerService` parser and mapping logic with XCTest coverage.
5. Implement `SlimService` spawn/stream/terminate behavior with mocked process tests.
6. Implement URL extraction regex + `URL` validation for Slim output.
7. Build `MenuBarViewModel` and UI states (`loading`, `installing`, `empty`, `error`, `active`).
8. Add tunnel row actions (`Copy URL`, `Open in Browser`, `Stop Tunnel`).
9. Add dependency checks (`which docker`, `which slim`) and runtime auth error mapping.
10. Add lightweight structured logging for install and tunnel lifecycle events.
11. Run manual QA scenarios from the test matrix below.

## Test Matrix (Manual)

| Scenario                                | Expected Result                          |
| --------------------------------------- | ---------------------------------------- |
| Docker running, one container with `-p` | Container appears with exposable port    |
| Container without published ports       | Expose action disabled                   |
| Slim missing                            | App auto-installs Slim, then continues   |
| Slim auto-install fails                 | Clear error and retry action shown       |
| Slim auth required at runtime           | Actionable CLI-based guidance shown      |
| Start tunnel success                    | URL appears and copy/open actions work   |
| Stop tunnel                             | Process exits and tunnel row disappears  |
| App quit while tunnel active            | Tunnel process is terminated cleanly     |

## Risks and Mitigations

| Risk                            | Impact                   | Mitigation                                  |
| ------------------------------- | ------------------------ | ------------------------------------------- |
| Auto-install script drift       | Install fails            | Versioned installer and fallback messaging  |
| Slim output format changes      | URL parsing may fail     | Keep parser tolerant and version-check Slim |
| Docker CLI format differences   | Container parsing breaks | Add fallback inspect strategy               |
| Permission prompts on first run | Confusing onboarding     | Add first-run checklist and setup guide     |
| License constraints             | Distribution risk        | Complete legal review before release        |

## MVP Decisions (Locked)

1. Auto-install Slim is in MVP scope.
2. Custom subdomain/password is out of MVP scope.
3. Minimum supported version is macOS 13+.
4. Signing/notarization is deferred for now (internal distribution first).
5. Persisted tunnel history is out of MVP scope.

## Suggested Next Step

Create a thin Swift technical spike that implements only three flows end-to-end in a menu bar app: `List Containers`, `Expose Port`, and `Stop Tunnel`.
