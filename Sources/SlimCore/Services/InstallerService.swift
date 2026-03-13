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

public protocol PrivilegedScriptRunning: Sendable {
    func runWithAdministratorPrivileges(command: String) async throws -> CommandResult
}

public enum PrivilegedScriptRunnerError: Error, LocalizedError {
    case scriptInitializationFailed
    case scriptExecutionFailed(String)

    public var errorDescription: String? {
        switch self {
        case .scriptInitializationFailed:
            return "Failed to initialize AppleScript for privileged install command."
        case .scriptExecutionFailed(let details):
            return "Privileged install command failed: \(details)"
        }
    }
}

public actor AppleScriptPrivilegedRunner: PrivilegedScriptRunning {
    public init() {}

    public func runWithAdministratorPrivileges(command: String) async throws -> CommandResult {
        let escapedCommand = command
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
        let source = "do shell script \"\(escapedCommand)\" with administrator privileges"

        return try await MainActor.run {
            var executionError: NSDictionary?
            guard let script = NSAppleScript(source: source) else {
                throw PrivilegedScriptRunnerError.scriptInitializationFailed
            }

            let descriptor = script.executeAndReturnError(&executionError)
            if let executionError {
                let message = (executionError[NSAppleScript.errorMessage] as? String)
                    ?? (executionError[NSLocalizedDescriptionKey] as? String)
                    ?? executionError.description

                throw PrivilegedScriptRunnerError.scriptExecutionFailed(message)
            }

            return CommandResult(
                command: "applescript",
                arguments: [source],
                stdout: descriptor.stringValue ?? "",
                stderr: "",
                exitCode: 0
            )
        }
    }
}

public actor InstallerService {
    private let commandRunner: any CommandRunning
    private let dependencies: DependencyService
    private let privilegedRunner: any PrivilegedScriptRunning
    private let installCommand = "curl -sL https://slim.sh/install.sh | sh"

    public init(
        commandRunner: any CommandRunning,
        dependencies: DependencyService,
        privilegedRunner: any PrivilegedScriptRunning = AppleScriptPrivilegedRunner()
    ) {
        self.commandRunner = commandRunner
        self.dependencies = dependencies
        self.privilegedRunner = privilegedRunner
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
        try await privilegedRunner.runWithAdministratorPrivileges(command: installCommand)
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
