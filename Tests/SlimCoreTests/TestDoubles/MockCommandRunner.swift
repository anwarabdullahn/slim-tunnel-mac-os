import Foundation
@testable import SlimCore

actor MockCommandRunner: CommandRunning {
    struct Invocation: Equatable, Sendable {
        let command: String
        let arguments: [String]
    }

    enum MockError: Error {
        case missingRunResponse
        case startStreamingNotConfigured
    }

    private var runResponses: [Result<CommandResult, Error>] = []
    private var invocations: [Invocation] = []

    func enqueueRunResponse(_ response: Result<CommandResult, Error>) {
        runResponses.append(response)
    }

    func run(_ command: String, arguments: [String], environment: [String : String]) async throws -> CommandResult {
        invocations.append(Invocation(command: command, arguments: arguments))

        guard !runResponses.isEmpty else {
            throw MockError.missingRunResponse
        }

        return try runResponses.removeFirst().get()
    }

    func startStreaming(
        _ command: String,
        arguments: [String],
        environment: [String : String],
        onStdoutLine: @escaping @Sendable (String) -> Void,
        onStderrLine: @escaping @Sendable (String) -> Void,
        onTerminate: @escaping @Sendable (Int32) -> Void
    ) async throws -> ManagedProcess {
        throw MockError.startStreamingNotConfigured
    }

    func recordedInvocations() -> [Invocation] {
        invocations
    }
}

extension CommandResult {
    static func testValue(
        command: String,
        arguments: [String],
        stdout: String = "",
        stderr: String = "",
        exitCode: Int32 = 0
    ) -> CommandResult {
        CommandResult(command: command, arguments: arguments, stdout: stdout, stderr: stderr, exitCode: exitCode)
    }
}
