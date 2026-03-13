import Foundation

public actor DependencyService {
    private let commandRunner: any CommandRunning

    public init(commandRunner: any CommandRunning) {
        self.commandRunner = commandRunner
    }

    public func hasCommand(_ command: String) async -> Bool {
        guard !command.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return false
        }

        do {
            let result = try await commandRunner.run("which", arguments: [command], environment: [:])
            return result.wasSuccessful && !result.stdout.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        } catch {
            return false
        }
    }

    public func isDockerDaemonReachable() async -> Bool {
        do {
            let result = try await commandRunner.run("docker", arguments: ["info", "--format", "{{json .ServerVersion}}"], environment: [:])
            return result.wasSuccessful
        } catch {
            return false
        }
    }
}
