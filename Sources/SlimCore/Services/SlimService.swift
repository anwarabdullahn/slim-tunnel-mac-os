import Foundation

public enum SlimTunnelEvent: Sendable {
    case log(String)
    case activated(URL)
    case failed(String)
    case terminated(Int32)
}

public enum SlimServiceError: Error, LocalizedError {
    case startFailed(String)

    public var errorDescription: String? {
        switch self {
        case .startFailed(let message):
            return "Unable to start Slim share: \(message)"
        }
    }
}

public actor SlimService {
    private let commandRunner: any CommandRunning
    private var processes: [UUID: ManagedProcess] = [:]

    public init(commandRunner: any CommandRunning) {
        self.commandRunner = commandRunner
    }

    public func startTunnel(
        tunnelID: UUID,
        containerID: String,
        containerName: String,
        hostPort: Int,
        onEvent: @escaping @Sendable (SlimTunnelEvent) -> Void
    ) async throws {
        do {
            let managedProcess = try await commandRunner.startStreaming(
                "slim",
                arguments: ["share", "--port", String(hostPort)],
                environment: [:],
                onStdoutLine: { line in
                    onEvent(.log(line))
                    if let url = SlimURLParser.extractFirstURL(from: line) {
                        onEvent(.activated(url))
                    }
                },
                onStderrLine: { line in
                    onEvent(.log(line))
                    let normalized = line.lowercased()
                    if normalized.contains("error") || normalized.contains("failed") || normalized.contains("denied") {
                        onEvent(.failed(SlimErrorMapper.userFacingMessage(from: line)))
                    }
                    if let url = SlimURLParser.extractFirstURL(from: line) {
                        onEvent(.activated(url))
                    }
                },
                onTerminate: { [weak self] exitCode in
                    Task {
                        await self?.handleTermination(tunnelID: tunnelID, exitCode: exitCode, onEvent: onEvent)
                    }
                }
            )

            processes[tunnelID] = managedProcess
        } catch {
            throw SlimServiceError.startFailed(SlimErrorMapper.userFacingMessage(from: error.localizedDescription))
        }
    }

    public func stopTunnel(_ tunnelID: UUID) async {
        guard let process = processes[tunnelID] else {
            return
        }

        await process.stop()
        processes[tunnelID] = nil
    }

    public func stopAll() async {
        let allProcesses = processes
        for (id, process) in allProcesses {
            await process.stop()
            processes[id] = nil
        }
    }

    private func handleTermination(
        tunnelID: UUID,
        exitCode: Int32,
        onEvent: @escaping @Sendable (SlimTunnelEvent) -> Void
    ) async {
        processes[tunnelID] = nil
        onEvent(.terminated(exitCode))
    }
}
