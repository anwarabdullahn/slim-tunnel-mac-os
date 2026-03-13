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
        let failureTracker = FailureTracker()

        do {
            let managedProcess = try await commandRunner.startStreaming(
                "slim",
                arguments: ["share", "--port", String(hostPort)],
                environment: [:],
                onStdoutLine: { line in
                    onEvent(.log(line))

                    if let failureMessage = SlimErrorMapper.failureMessageIfPresent(in: line), failureTracker.markFirstFailure() {
                        onEvent(.failed(failureMessage))
                    }

                    if let url = SlimURLParser.extractFirstURL(from: line) {
                        onEvent(.activated(url))
                    }
                },
                onStderrLine: { line in
                    onEvent(.log(line))

                    if let failureMessage = SlimErrorMapper.failureMessageIfPresent(in: line), failureTracker.markFirstFailure() {
                        onEvent(.failed(failureMessage))
                    }

                    if let url = SlimURLParser.extractFirstURL(from: line) {
                        onEvent(.activated(url))
                    }
                },
                onTerminate: { [weak self] exitCode in
                    Task {
                        await self?.handleTermination(
                            tunnelID: tunnelID,
                            exitCode: exitCode,
                            failureAlreadyReported: failureTracker.hasFailure,
                            onEvent: onEvent
                        )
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

    public func checkAuth() async -> String? {
        let result = try? await commandRunner.run("slim", arguments: ["whoami"], environment: [:])
        guard let result, result.wasSuccessful else { return nil }
        let trimmed = result.stdout.trimmingCharacters(in: CharacterSet.whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    public func logout() async {
        _ = try? await commandRunner.run("slim", arguments: ["logout"], environment: [:])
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
        failureAlreadyReported: Bool,
        onEvent: @escaping @Sendable (SlimTunnelEvent) -> Void
    ) async {
        processes[tunnelID] = nil

        if exitCode != 0 && !failureAlreadyReported {
            onEvent(.failed("Slim share exited before activation. If authentication is required, run `slim login` in Terminal and retry."))
        }

        onEvent(.terminated(exitCode))
    }
}

private final class FailureTracker: @unchecked Sendable {
    private let lock = NSLock()
    private var value = false

    var hasFailure: Bool {
        lock.lock()
        defer { lock.unlock() }
        return value
    }

    func markFirstFailure() -> Bool {
        lock.lock()
        defer { lock.unlock() }

        if value {
            return false
        }

        value = true
        return true
    }
}
