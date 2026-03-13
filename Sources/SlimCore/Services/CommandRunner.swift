import Foundation

public struct CommandResult: Sendable {
    public let command: String
    public let arguments: [String]
    public let stdout: String
    public let stderr: String
    public let exitCode: Int32

    public var wasSuccessful: Bool {
        exitCode == 0
    }

    public var preferredErrorOutput: String {
        let stderrTrimmed = stderr.trimmingCharacters(in: .whitespacesAndNewlines)
        if !stderrTrimmed.isEmpty {
            return stderrTrimmed
        }

        let stdoutTrimmed = stdout.trimmingCharacters(in: .whitespacesAndNewlines)
        return stdoutTrimmed.isEmpty ? "Unknown command failure." : stdoutTrimmed
    }
}

public enum CommandRunnerError: Error, LocalizedError {
    case commandNotFound(String)
    case launchFailed(String)

    public var errorDescription: String? {
        switch self {
        case .commandNotFound(let command):
            return "Command not found: \(command)"
        case .launchFailed(let description):
            return "Unable to launch process: \(description)"
        }
    }
}

public protocol CommandRunning: Sendable {
    func run(_ command: String, arguments: [String], environment: [String: String]) async throws -> CommandResult
    func startStreaming(
        _ command: String,
        arguments: [String],
        environment: [String: String],
        onStdoutLine: @escaping @Sendable (String) -> Void,
        onStderrLine: @escaping @Sendable (String) -> Void,
        onTerminate: @escaping @Sendable (Int32) -> Void
    ) async throws -> ManagedProcess
}

public actor CommandRunner: CommandRunning {
    public init() {}

    public func run(
        _ command: String,
        arguments: [String] = [],
        environment: [String: String] = [:]
    ) async throws -> CommandResult {
        let stdoutPipe = Pipe()
        let stderrPipe = Pipe()
        let process = try makeProcess(command: command, arguments: arguments, environment: environment)
        process.standardOutput = stdoutPipe
        process.standardError = stderrPipe

        do {
            try process.run()
        } catch {
            throw CommandRunnerError.launchFailed(error.localizedDescription)
        }

        let exitCode = await withCheckedContinuation { continuation in
            process.terminationHandler = { completed in
                continuation.resume(returning: completed.terminationStatus)
            }
        }

        let stdoutData = stdoutPipe.fileHandleForReading.readDataToEndOfFile()
        let stderrData = stderrPipe.fileHandleForReading.readDataToEndOfFile()

        return CommandResult(
            command: command,
            arguments: arguments,
            stdout: String(data: stdoutData, encoding: .utf8) ?? "",
            stderr: String(data: stderrData, encoding: .utf8) ?? "",
            exitCode: exitCode
        )
    }

    public func startStreaming(
        _ command: String,
        arguments: [String] = [],
        environment: [String: String] = [:],
        onStdoutLine: @escaping @Sendable (String) -> Void,
        onStderrLine: @escaping @Sendable (String) -> Void,
        onTerminate: @escaping @Sendable (Int32) -> Void
    ) async throws -> ManagedProcess {
        let process = try makeProcess(command: command, arguments: arguments, environment: environment)
        let stdoutPipe = Pipe()
        let stderrPipe = Pipe()
        process.standardOutput = stdoutPipe
        process.standardError = stderrPipe

        let stdoutAccumulator = LineAccumulator()
        let stderrAccumulator = LineAccumulator()

        stdoutPipe.fileHandleForReading.readabilityHandler = { handle in
            let data = handle.availableData
            if data.isEmpty {
                handle.readabilityHandler = nil
                for line in stdoutAccumulator.flush() {
                    onStdoutLine(line)
                }
                return
            }

            for line in stdoutAccumulator.append(data) {
                onStdoutLine(line)
            }
        }

        stderrPipe.fileHandleForReading.readabilityHandler = { handle in
            let data = handle.availableData
            if data.isEmpty {
                handle.readabilityHandler = nil
                for line in stderrAccumulator.flush() {
                    onStderrLine(line)
                }
                return
            }

            for line in stderrAccumulator.append(data) {
                onStderrLine(line)
            }
        }

        let managedProcess = ManagedProcess(process: process)
        process.terminationHandler = { completed in
            stdoutPipe.fileHandleForReading.readabilityHandler = nil
            stderrPipe.fileHandleForReading.readabilityHandler = nil
            managedProcess.setTerminationStatus(completed.terminationStatus)
            onTerminate(completed.terminationStatus)
        }

        do {
            try process.run()
        } catch {
            throw CommandRunnerError.launchFailed(error.localizedDescription)
        }

        return managedProcess
    }

    private func makeProcess(
        command: String,
        arguments: [String],
        environment: [String: String]
    ) throws -> Process {
        guard !command.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw CommandRunnerError.commandNotFound(command)
        }

        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        process.arguments = [command] + arguments

        var mergedEnvironment = ProcessInfo.processInfo.environment
        environment.forEach { key, value in
            mergedEnvironment[key] = value
        }
        mergedEnvironment["PATH"] = makeAugmentedPath(from: mergedEnvironment["PATH"])
        process.environment = mergedEnvironment

        return process
    }

    private func makeAugmentedPath(from currentPath: String?) -> String {
        var pathComponents = (currentPath ?? "")
            .split(separator: ":")
            .map(String.init)
            .filter { !$0.isEmpty }

        let extraComponents = [
            "/opt/homebrew/bin",
            "/usr/local/bin",
            "\(NSHomeDirectory())/.slim/bin"
        ]

        for component in extraComponents where !pathComponents.contains(component) {
            pathComponents.append(component)
        }

        return pathComponents.joined(separator: ":")
    }
}

public final class ManagedProcess: @unchecked Sendable {
    private let process: Process
    private let lock = NSLock()
    private var terminationStatus: Int32?
    private var continuations: [CheckedContinuation<Int32, Never>] = []

    init(process: Process) {
        self.process = process
    }

    public var isRunning: Bool {
        process.isRunning
    }

    public func sendInterrupt() {
        guard process.isRunning else { return }
        process.interrupt()
    }

    public func terminate() {
        guard process.isRunning else { return }
        process.terminate()
    }

    public func waitForExit() async -> Int32 {
        await withCheckedContinuation { continuation in
            lock.lock()
            if let status = terminationStatus {
                lock.unlock()
                continuation.resume(returning: status)
                return
            }
            continuations.append(continuation)
            lock.unlock()
        }
    }

    public func stop(gracePeriodNanoseconds: UInt64 = 1_500_000_000) async {
        sendInterrupt()
        let waitTask = Task { await waitForExit() }

        try? await Task.sleep(nanoseconds: gracePeriodNanoseconds)
        if process.isRunning {
            terminate()
        }

        _ = await waitTask.value
    }

    func setTerminationStatus(_ status: Int32) {
        lock.lock()
        if terminationStatus != nil {
            lock.unlock()
            return
        }

        terminationStatus = status
        let waiters = continuations
        continuations.removeAll()
        lock.unlock()

        for waiter in waiters {
            waiter.resume(returning: status)
        }
    }
}

private final class LineAccumulator: @unchecked Sendable {
    private let lock = NSLock()
    private var pending = Data()

    func append(_ data: Data) -> [String] {
        lock.lock()
        defer { lock.unlock() }

        pending.append(data)

        guard let decoded = String(data: pending, encoding: .utf8) else {
            return []
        }

        let lines = decoded.components(separatedBy: .newlines)
        guard lines.count > 1 else {
            return []
        }

        pending = Data((lines.last ?? "").utf8)
        return lines.dropLast().map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
    }

    func flush() -> [String] {
        lock.lock()
        defer { lock.unlock() }

        guard let decoded = String(data: pending, encoding: .utf8) else {
            pending = Data()
            return []
        }

        pending = Data()
        let trimmed = decoded.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? [] : [trimmed]
    }
}
