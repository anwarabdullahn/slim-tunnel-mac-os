import Foundation

public enum InstallerError: Error, LocalizedError {
    case curlUnavailable
    case installFailed(String)
    case verificationFailed

    public var errorDescription: String? {
        switch self {
        case .curlUnavailable:
            return "The `curl` command is required for auto-install, but it was not found on this machine."
        case .installFailed(let details):
            return "Slim installation failed: \(details)"
        case .verificationFailed:
            return "Slim install command finished, but `slim` is still not available in PATH."
        }
    }
}

public actor InstallerService {
    private let commandRunner: any CommandRunning
    private let dependencies: DependencyService
    private let installCommand = "curl -sL https://slim.sh/install.sh | sh"

    public init(commandRunner: any CommandRunning, dependencies: DependencyService) {
        self.commandRunner = commandRunner
        self.dependencies = dependencies
    }

    public func installSlim(progress: @escaping @Sendable (String) -> Void) async throws {
        if await dependencies.hasCommand("slim") {
            progress("Slim is already installed.")
            return
        }

        guard await dependencies.hasCommand("curl") else {
            throw InstallerError.curlUnavailable
        }

        progress("Installing Slim using the official installer script...")
        let directInstall = try await commandRunner.run(
            "sh",
            arguments: ["-lc", installCommand],
            environment: [:]
        )

        if !directInstall.wasSuccessful {
            if shouldRetryWithAdminAuthorization(directInstall.preferredErrorOutput) {
                progress("Installer needs administrator permission. Prompting for password...")
                let elevated = try await runElevatedInstall()
                if !elevated.wasSuccessful {
                    throw InstallerError.installFailed(elevated.preferredErrorOutput)
                }
            } else {
                throw InstallerError.installFailed(directInstall.preferredErrorOutput)
            }
        }

        guard await dependencies.hasCommand("slim") else {
            throw InstallerError.verificationFailed
        }

        progress("Slim installed successfully.")
    }

    private func runElevatedInstall() async throws -> CommandResult {
        let escapedCommand = installCommand
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
        let script = "do shell script \"\(escapedCommand)\" with administrator privileges"

        return try await commandRunner.run(
            "osascript",
            arguments: ["-e", script],
            environment: [:]
        )
    }

    private func shouldRetryWithAdminAuthorization(_ output: String) -> Bool {
        let normalized = output.lowercased()
        return normalized.contains("password") ||
            normalized.contains("sudo") ||
            normalized.contains("permission denied") ||
            normalized.contains("operation not permitted") ||
            normalized.contains("no tty")
    }
}
