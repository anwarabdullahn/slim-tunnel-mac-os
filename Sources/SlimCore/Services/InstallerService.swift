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
        let result = try await commandRunner.run(
            "sh",
            arguments: ["-lc", "curl -sL https://slim.sh/install.sh | sh"],
            environment: [:]
        )

        if !result.wasSuccessful {
            throw InstallerError.installFailed(result.preferredErrorOutput)
        }

        guard await dependencies.hasCommand("slim") else {
            throw InstallerError.verificationFailed
        }

        progress("Slim installed successfully.")
    }
}
