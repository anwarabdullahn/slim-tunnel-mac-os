import Foundation
import Combine

public enum BootstrapState: Equatable, Sendable {
    case idle
    case loading(String)
    case installing(String)
    case ready
    case error(String)
}

@MainActor
public final class MenuBarViewModel: ObservableObject {
    @Published public private(set) var bootstrapState: BootstrapState = .idle
    @Published public private(set) var containers: [RunningContainer] = []
    @Published public private(set) var tunnels: [TunnelState] = []

    private let dependencies: DependencyService
    private let installer: InstallerService
    private let dockerService: DockerService
    private let slimService: SlimService
    private let tunnelStore: TunnelStore
    private var hasLoaded = false

    public init(
        dependencies: DependencyService,
        installer: InstallerService,
        dockerService: DockerService,
        slimService: SlimService,
        tunnelStore: TunnelStore = TunnelStore()
    ) {
        self.dependencies = dependencies
        self.installer = installer
        self.dockerService = dockerService
        self.slimService = slimService
        self.tunnelStore = tunnelStore
        syncTunnelsFromStore()
    }

    public convenience init() {
        let runner = CommandRunner()
        let dependencies = DependencyService(commandRunner: runner)
        let installer = InstallerService(commandRunner: runner, dependencies: dependencies)
        let dockerService = DockerService(commandRunner: runner)
        let slimService = SlimService(commandRunner: runner)

        self.init(
            dependencies: dependencies,
            installer: installer,
            dockerService: dockerService,
            slimService: slimService
        )
    }

    public func loadIfNeeded() async {
        guard !hasLoaded else { return }
        hasLoaded = true
        await load()
    }

    public func load() async {
        bootstrapState = .loading("Checking Docker...")

        guard await dependencies.hasCommand("docker") else {
            bootstrapState = .error("Docker CLI is not installed. Install Docker Desktop and retry.")
            return
        }

        guard await dependencies.isDockerDaemonReachable() else {
            bootstrapState = .error("Docker is installed, but the daemon is not reachable. Start Docker Desktop and retry.")
            return
        }

        let hasSlim = await dependencies.hasCommand("slim")
        if !hasSlim {
            bootstrapState = .installing("Slim not found. Installing...")

            do {
                try await installer.installSlim { [weak self] message in
                    Task { @MainActor in
                        self?.bootstrapState = .installing(message)
                    }
                }
            } catch {
                bootstrapState = .error(error.localizedDescription)
                return
            }
        }

        bootstrapState = .ready
        await refreshContainers()
    }

    public func refreshContainers() async {
        do {
            containers = try await dockerService.listRunningContainers()
            if case .error = bootstrapState {
                bootstrapState = .ready
            }
        } catch {
            bootstrapState = .error(error.localizedDescription)
        }
    }

    public func expose(container: RunningContainer, port: ContainerPort) {
        let tunnelID = UUID()
        tunnelStore.upsert(
            TunnelState(
                id: tunnelID,
                containerId: container.id,
                containerName: container.name,
                hostPort: port.hostPort,
                status: .starting
            )
        )
        syncTunnelsFromStore()

        Task {
            do {
                try await slimService.startTunnel(
                    tunnelID: tunnelID,
                    containerID: container.id,
                    containerName: container.name,
                    hostPort: port.hostPort,
                    onEvent: { [weak self] event in
                        Task { @MainActor in
                            self?.handleTunnelEvent(event, tunnelID: tunnelID)
                        }
                    }
                )
            } catch {
                markTunnelAsFailed(tunnelID: tunnelID, message: error.localizedDescription)
            }
        }
    }

    public func stopTunnel(id: UUID) {
        tunnelStore.update(id: id) { tunnel in
            tunnel.status = .stopping
        }
        syncTunnelsFromStore()

        Task {
            await slimService.stopTunnel(id)
            tunnelStore.remove(id: id)
            syncTunnelsFromStore()
        }
    }

    public func shutdown() async {
        await slimService.stopAll()
        tunnelStore.clear()
        syncTunnelsFromStore()
    }

    private func handleTunnelEvent(_ event: SlimTunnelEvent, tunnelID: UUID) {
        switch event {
        case .log:
            return
        case .activated(let url):
            tunnelStore.update(id: tunnelID) { tunnel in
                tunnel.status = .active
                tunnel.publicURL = url
                tunnel.errorMessage = nil
            }
            syncTunnelsFromStore()
        case .failed(let message):
            markTunnelAsFailed(tunnelID: tunnelID, message: message)
        case .terminated(let exitCode):
            tunnelStore.update(id: tunnelID) { tunnel in
                if exitCode != 0 && tunnel.status != .stopping {
                    tunnel.status = .failed
                    if tunnel.errorMessage == nil {
                        tunnel.errorMessage = "Slim process exited with status \(exitCode)."
                    }
                }
            }

            if exitCode == 0 {
                tunnelStore.remove(id: tunnelID)
            }
            syncTunnelsFromStore()
        }
    }

    private func markTunnelAsFailed(tunnelID: UUID, message: String) {
        tunnelStore.update(id: tunnelID) { tunnel in
            tunnel.status = .failed
            tunnel.errorMessage = message
        }
        syncTunnelsFromStore()
    }

    private func syncTunnelsFromStore() {
        tunnels = tunnelStore.tunnels
    }
}
