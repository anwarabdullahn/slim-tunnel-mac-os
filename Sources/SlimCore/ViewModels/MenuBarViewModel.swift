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
    @Published public private(set) var slimUser: String?

    private let dependencies: DependencyService
    private let installer: InstallerService
    private let dockerService: DockerService
    private let slimService: SlimService
    private let telemetry: TelemetryService
    private let tunnelStore: TunnelStore
    private let refreshIntervalNanoseconds: UInt64
    private let authRetryIntervalNanoseconds: UInt64
    private var hasLoaded = false
    private var isShuttingDown = false
    private var refreshTask: Task<Void, Never>?
    private var authRetryTasks: [UUID: Task<Void, Never>] = [:]
    private var startingTunnelIDs: Set<UUID> = []

    public init(
        dependencies: DependencyService,
        installer: InstallerService,
        dockerService: DockerService,
        slimService: SlimService,
        telemetry: TelemetryService,
        refreshIntervalNanoseconds: UInt64 = 20_000_000_000,
        authRetryIntervalNanoseconds: UInt64 = 3_000_000_000,
        tunnelStore: TunnelStore = TunnelStore()
    ) {
        self.dependencies = dependencies
        self.installer = installer
        self.dockerService = dockerService
        self.slimService = slimService
        self.telemetry = telemetry
        self.refreshIntervalNanoseconds = refreshIntervalNanoseconds
        self.authRetryIntervalNanoseconds = authRetryIntervalNanoseconds
        self.tunnelStore = tunnelStore
        syncTunnelsFromStore()
    }

    public convenience init() {
        let runner = CommandRunner()
        let dependencies = DependencyService(commandRunner: runner)
        let installer = InstallerService(commandRunner: runner, dependencies: dependencies)
        let dockerService = DockerService(commandRunner: runner)
        let slimService = SlimService(commandRunner: runner)
        let telemetry = TelemetryService()

        self.init(
            dependencies: dependencies,
            installer: installer,
            dockerService: dockerService,
            slimService: slimService,
            telemetry: telemetry
        )
    }

    deinit {
        refreshTask?.cancel()
        for task in authRetryTasks.values {
            task.cancel()
        }
    }

    public func loadIfNeeded() async {
        guard !hasLoaded else { return }
        hasLoaded = true
        await load()
    }

    public func load() async {
        record(.info, category: "bootstrap", "Bootstrapping menu bar app")
        bootstrapState = .loading("Checking Docker...")

        guard await dependencies.hasCommand("docker") else {
            bootstrapState = .error("Docker CLI is not installed. Install Docker Desktop and retry.")
            stopAutoRefresh()
            record(.error, category: "bootstrap", "Docker CLI not found")
            return
        }

        guard await dependencies.isDockerDaemonReachable() else {
            bootstrapState = .error("Docker is installed, but the daemon is not reachable. Start Docker Desktop and retry.")
            stopAutoRefresh()
            record(.error, category: "bootstrap", "Docker daemon is not reachable")
            return
        }

        let hasSlim = await dependencies.hasCommand("slim")
        if !hasSlim {
            bootstrapState = .installing("Slim not found. Installing...")
            record(.info, category: "installer", "Slim binary missing; starting auto-install")

            do {
                try await installer.installSlim { [weak self] message in
                    Task { @MainActor in
                        self?.bootstrapState = .installing(message)
                        self?.record(.info, category: "installer", message)
                    }
                }
            } catch {
                bootstrapState = .error(error.localizedDescription)
                stopAutoRefresh()
                record(.error, category: "installer", "Slim install failed", metadata: ["error": error.localizedDescription])
                return
            }
        }

        bootstrapState = .ready
        await refreshContainers(showErrors: true, source: "bootstrap")
        await refreshSlimAuth()
        startAutoRefresh()
    }

    public func refreshContainers() async {
        await refreshContainers(showErrors: true, source: "manual")
    }

    private func refreshContainers(showErrors: Bool, source: String) async {
        do {
            containers = try await dockerService.listRunningContainers()
            if case .error = bootstrapState {
                bootstrapState = .ready
            }
            record(
                .info,
                category: "docker",
                "Container refresh succeeded",
                metadata: ["source": source, "count": String(containers.count)]
            )
        } catch {
            if showErrors {
                bootstrapState = .error(error.localizedDescription)
            }
            record(
                .warning,
                category: "docker",
                "Container refresh failed",
                metadata: ["source": source, "error": error.localizedDescription]
            )
        }
    }

    public func refreshSlimAuth() async {
        slimUser = await slimService.checkAuth()
    }

    public func slimLogout() async {
        await slimService.logout()
        slimUser = nil
    }

    public func expose(container: RunningContainer, port: ContainerPort) {
        if let existingTunnel = tunnels.first(where: { $0.containerId == container.id && $0.hostPort == port.hostPort }) {
            guard existingTunnel.status == .failed else {
                record(
                    .info,
                    category: "tunnel",
                    "Skipped expose; tunnel already exists",
                    metadata: [
                        "container": container.name,
                        "hostPort": String(port.hostPort),
                        "status": existingTunnel.status.rawValue
                    ]
                )
                return
            }

            restartTunnel(
                tunnelID: existingTunnel.id,
                containerID: container.id,
                containerName: container.name,
                hostPort: port.hostPort,
                source: "re-expose"
            )
            return
        }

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
        cancelAuthRetry(for: tunnelID)
        record(
            .info,
            category: "tunnel",
            "Starting tunnel",
            metadata: ["container": container.name, "hostPort": String(port.hostPort)]
        )

        startTunnelProcess(
            tunnelID: tunnelID,
            containerID: container.id,
            containerName: container.name,
            hostPort: port.hostPort
        )
    }

    public func retryTunnel(id: UUID) {
        guard let tunnel = tunnels.first(where: { $0.id == id }) else {
            return
        }

        guard tunnel.status == .failed else {
            return
        }

        restartTunnel(
            tunnelID: tunnel.id,
            containerID: tunnel.containerId,
            containerName: tunnel.containerName,
            hostPort: tunnel.hostPort,
            source: "manual-retry"
        )
    }

    public func stopTunnel(id: UUID) {
        tunnelStore.update(id: id) { tunnel in
            tunnel.status = .stopping
        }
        syncTunnelsFromStore()
        cancelAuthRetry(for: id)
        record(.info, category: "tunnel", "Stopping tunnel", metadata: ["tunnelID": id.uuidString])

        Task {
            await slimService.stopTunnel(id)
            tunnelStore.remove(id: id)
            startingTunnelIDs.remove(id)
            syncTunnelsFromStore()
            record(.info, category: "tunnel", "Stopped tunnel", metadata: ["tunnelID": id.uuidString])
        }
    }

    public func shutdown() async {
        guard !isShuttingDown else {
            return
        }
        isShuttingDown = true

        stopAutoRefresh()
        for id in Array(authRetryTasks.keys) {
            cancelAuthRetry(for: id)
        }
        await slimService.stopAll()
        tunnelStore.clear()
        startingTunnelIDs.removeAll()
        syncTunnelsFromStore()
        record(.info, category: "app", "Shutdown complete; stopped all tunnels")
    }

    private func handleTunnelEvent(_ event: SlimTunnelEvent, tunnelID: UUID) {
        switch event {
        case .log:
            return
        case .activated(let url):
            startingTunnelIDs.remove(tunnelID)
            cancelAuthRetry(for: tunnelID)
            tunnelStore.update(id: tunnelID) { tunnel in
                tunnel.status = .active
                tunnel.publicURL = url
                tunnel.errorMessage = nil
            }
            syncTunnelsFromStore()
            record(.info, category: "tunnel", "Tunnel active", metadata: ["tunnelID": tunnelID.uuidString, "url": url.absoluteString])
        case .failed(let message):
            startingTunnelIDs.remove(tunnelID)
            if SlimErrorMapper.isAuthenticationRequiredMessage(message) {
                tunnelStore.update(id: tunnelID) { tunnel in
                    tunnel.status = .starting
                    tunnel.errorMessage = "Slim login required. Complete login once; retrying automatically..."
                }
                syncTunnelsFromStore()
                scheduleAuthRetry(for: tunnelID)
                record(
                    .warning,
                    category: "tunnel",
                    "Tunnel requires slim login; automatic retry scheduled",
                    metadata: ["tunnelID": tunnelID.uuidString]
                )
            } else {
                cancelAuthRetry(for: tunnelID)
                markTunnelAsFailed(tunnelID: tunnelID, message: message)
                record(.warning, category: "tunnel", "Tunnel reported failure", metadata: ["tunnelID": tunnelID.uuidString, "error": message])
            }
        case .terminated(let exitCode):
            startingTunnelIDs.remove(tunnelID)
            tunnelStore.update(id: tunnelID) { tunnel in
                if exitCode != 0 && tunnel.status != .stopping && authRetryTasks[tunnelID] == nil {
                    tunnel.status = .failed
                    if tunnel.errorMessage == nil {
                        tunnel.errorMessage = "Slim process exited with status \(exitCode)."
                    }
                }
            }

            if exitCode == 0 {
                cancelAuthRetry(for: tunnelID)
                tunnelStore.remove(id: tunnelID)
            }
            syncTunnelsFromStore()

            let level: TelemetryLevel = exitCode == 0 ? .info : .warning
            record(
                level,
                category: "tunnel",
                "Tunnel process terminated",
                metadata: ["tunnelID": tunnelID.uuidString, "exitCode": String(exitCode)]
            )
        }
    }

    private func markTunnelAsFailed(tunnelID: UUID, message: String) {
        let mappedMessage = SlimErrorMapper.userFacingMessage(from: message)
        tunnelStore.update(id: tunnelID) { tunnel in
            tunnel.status = .failed
            tunnel.errorMessage = mappedMessage
        }
        syncTunnelsFromStore()
    }

    private func restartTunnel(
        tunnelID: UUID,
        containerID: String,
        containerName: String,
        hostPort: Int,
        source: String
    ) {
        startingTunnelIDs.remove(tunnelID)
        cancelAuthRetry(for: tunnelID)

        tunnelStore.update(id: tunnelID) { tunnel in
            tunnel.status = .starting
            tunnel.publicURL = nil
            tunnel.errorMessage = nil
        }
        syncTunnelsFromStore()

        record(
            .info,
            category: "tunnel",
            "Retrying tunnel",
            metadata: [
                "tunnelID": tunnelID.uuidString,
                "container": containerName,
                "hostPort": String(hostPort),
                "source": source
            ]
        )

        startTunnelProcess(
            tunnelID: tunnelID,
            containerID: containerID,
            containerName: containerName,
            hostPort: hostPort
        )
    }

    private func startTunnelProcess(
        tunnelID: UUID,
        containerID: String,
        containerName: String,
        hostPort: Int
    ) {
        guard !startingTunnelIDs.contains(tunnelID) else {
            return
        }

        startingTunnelIDs.insert(tunnelID)
        tunnelStore.update(id: tunnelID) { tunnel in
            tunnel.status = .starting
        }
        syncTunnelsFromStore()

        Task {
            do {
                try await slimService.startTunnel(
                    tunnelID: tunnelID,
                    containerID: containerID,
                    containerName: containerName,
                    hostPort: hostPort,
                    onEvent: { [weak self] event in
                        Task { @MainActor in
                            self?.handleTunnelEvent(event, tunnelID: tunnelID)
                        }
                    }
                )
            } catch {
                await MainActor.run {
                    self.startingTunnelIDs.remove(tunnelID)
                    self.markTunnelAsFailed(tunnelID: tunnelID, message: error.localizedDescription)
                    self.record(
                        .error,
                        category: "tunnel",
                        "Failed to start tunnel",
                        metadata: ["container": containerName, "hostPort": String(hostPort), "error": error.localizedDescription]
                    )
                }
            }
        }
    }

    private func scheduleAuthRetry(for tunnelID: UUID) {
        guard authRetryTasks[tunnelID] == nil else {
            return
        }

        let interval = authRetryIntervalNanoseconds
        authRetryTasks[tunnelID] = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: interval)
                if Task.isCancelled {
                    break
                }

                await MainActor.run {
                    guard let self else { return }
                    guard let tunnel = self.tunnels.first(where: { $0.id == tunnelID }) else {
                        self.cancelAuthRetry(for: tunnelID)
                        return
                    }

                    if tunnel.status == .active || tunnel.status == .stopping {
                        self.cancelAuthRetry(for: tunnelID)
                        return
                    }

                    self.startTunnelProcess(
                        tunnelID: tunnelID,
                        containerID: tunnel.containerId,
                        containerName: tunnel.containerName,
                        hostPort: tunnel.hostPort
                    )
                }
            }
        }
    }

    private func cancelAuthRetry(for tunnelID: UUID) {
        authRetryTasks[tunnelID]?.cancel()
        authRetryTasks[tunnelID] = nil
    }

    private func startAutoRefresh() {
        guard refreshTask == nil else {
            return
        }

        let interval = refreshIntervalNanoseconds
        refreshTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: interval)
                if Task.isCancelled {
                    break
                }
                guard let self else {
                    break
                }
                await self.refreshContainers(showErrors: false, source: "polling")
            }
        }

        record(.info, category: "polling", "Started automatic container refresh")
    }

    private func stopAutoRefresh() {
        refreshTask?.cancel()
        refreshTask = nil
        record(.info, category: "polling", "Stopped automatic container refresh")
    }

    private func record(
        _ level: TelemetryLevel,
        category: String,
        _ message: String,
        metadata: [String: String] = [:]
    ) {
        Task {
            await telemetry.record(level: level, category: category, message: message, metadata: metadata)
        }
    }

    private func syncTunnelsFromStore() {
        tunnels = tunnelStore.tunnels
    }
}
