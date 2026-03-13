import XCTest
@testable import SlimCore

final class InstallerServiceTests: XCTestCase {
    func testInstallSlimSkipsWhenAlreadyInstalled() async throws {
        let mock = MockCommandRunner()
        let privilegedRunner = MockPrivilegedScriptRunner()
        await mock.enqueueRunResponse(.success(whichSuccess(command: "slim")))

        let dependencyService = DependencyService(commandRunner: mock)
        let installer = InstallerService(commandRunner: mock, dependencies: dependencyService, privilegedRunner: privilegedRunner)

        let progress = LockedStringBuffer()
        try await installer.installSlim { message in
            progress.append(message)
        }

        XCTAssertEqual(progress.values, ["Slim is already installed."])
        let invocations = await mock.recordedInvocations()
        XCTAssertEqual(invocations.count, 1)
    }

    func testInstallSlimUsesOfficialScriptPath() async throws {
        let mock = MockCommandRunner()
        let privilegedRunner = MockPrivilegedScriptRunner()
        await mock.enqueueRunResponse(.success(whichMissing(command: "slim")))
        await mock.enqueueRunResponse(.success(whichSuccess(command: "curl")))
        await mock.enqueueRunResponse(
            .success(
                .testValue(
                    command: "sh",
                    arguments: ["-lc", "curl -sL https://slim.sh/install.sh | sh"],
                    exitCode: 0
                )
            )
        )
        await mock.enqueueRunResponse(.success(whichSuccess(command: "slim")))

        let dependencyService = DependencyService(commandRunner: mock)
        let installer = InstallerService(commandRunner: mock, dependencies: dependencyService, privilegedRunner: privilegedRunner)

        let progress = LockedStringBuffer()
        try await installer.installSlim { message in
            progress.append(message)
        }

        XCTAssertTrue(progress.values.contains("Installing Slim using the official installer script..."))
        XCTAssertTrue(progress.values.contains("Slim installed successfully."))

        let invocations = await mock.recordedInvocations()
        XCTAssertEqual(invocations.map(\.command), ["which", "which", "sh", "which"])
    }

    func testInstallSlimThrowsWhenScriptFails() async {
        let mock = MockCommandRunner()
        let privilegedRunner = MockPrivilegedScriptRunner()
        await mock.enqueueRunResponse(.success(whichMissing(command: "slim")))
        await mock.enqueueRunResponse(.success(whichSuccess(command: "curl")))
        await mock.enqueueRunResponse(
            .success(
                .testValue(
                    command: "sh",
                    arguments: ["-lc", "curl -sL https://slim.sh/install.sh | sh"],
                    stderr: "network unreachable",
                    exitCode: 1
                )
            )
        )

        let dependencyService = DependencyService(commandRunner: mock)
        let installer = InstallerService(commandRunner: mock, dependencies: dependencyService, privilegedRunner: privilegedRunner)

        do {
            try await installer.installSlim { _ in }
            XCTFail("Expected InstallerError.installFailed")
        } catch let error as InstallerError {
            switch error {
            case .installFailed(let details):
                XCTAssertTrue(details.contains("network unreachable"))
            default:
                XCTFail("Unexpected installer error: \(error)")
            }
        } catch {
            XCTFail("Unexpected error: \(error)")
        }
    }

    func testInstallSlimRetriesWithAdminAuthorizationWhenPasswordIsRequired() async throws {
        let mock = MockCommandRunner()
        let privilegedRunner = MockPrivilegedScriptRunner()
        await mock.enqueueRunResponse(.success(whichMissing(command: "slim")))
        await mock.enqueueRunResponse(.success(whichSuccess(command: "curl")))
        await mock.enqueueRunResponse(
            .success(
                .testValue(
                    command: "sh",
                    arguments: ["-lc", "curl -sL https://slim.sh/install.sh | sh"],
                    stderr: "sudo: a terminal is required to read the password",
                    exitCode: 1
                )
            )
        )
        await mock.enqueueRunResponse(.success(whichSuccess(command: "slim")))

        let dependencyService = DependencyService(commandRunner: mock)
        let installer = InstallerService(commandRunner: mock, dependencies: dependencyService, privilegedRunner: privilegedRunner)

        let progress = LockedStringBuffer()
        try await installer.installSlim { message in
            progress.append(message)
        }

        XCTAssertTrue(progress.values.contains("Installer needs administrator permission. Prompting for password..."))
        XCTAssertTrue(progress.values.contains("Slim installed successfully."))

        let privilegedInvocations = await privilegedRunner.recordedCommands()
        XCTAssertEqual(privilegedInvocations, ["curl -sL https://slim.sh/install.sh | sh"])

        let invocations = await mock.recordedInvocations()
        XCTAssertEqual(invocations.map(\.command), ["which", "which", "sh", "which"])
    }

    func testInstallSlimThrowsWhenCurlIsMissing() async {
        let mock = MockCommandRunner()
        let privilegedRunner = MockPrivilegedScriptRunner()
        await mock.enqueueRunResponse(.success(whichMissing(command: "slim")))
        await mock.enqueueRunResponse(.success(whichMissing(command: "curl")))

        let dependencyService = DependencyService(commandRunner: mock)
        let installer = InstallerService(commandRunner: mock, dependencies: dependencyService, privilegedRunner: privilegedRunner)

        do {
            try await installer.installSlim { _ in }
            XCTFail("Expected InstallerError.curlUnavailable")
        } catch let error as InstallerError {
            switch error {
            case .curlUnavailable:
                XCTAssertTrue(true)
            default:
                XCTFail("Unexpected installer error: \(error)")
            }
        } catch {
            XCTFail("Unexpected error: \(error)")
        }
    }

    private func whichSuccess(command: String) -> CommandResult {
        .testValue(command: "which", arguments: [command], stdout: "/usr/local/bin/\(command)\n", exitCode: 0)
    }

    private func whichMissing(command: String) -> CommandResult {
        .testValue(command: "which", arguments: [command], stdout: "", stderr: "", exitCode: 1)
    }
}

private actor MockPrivilegedScriptRunner: PrivilegedScriptRunning {
    private var commands: [String] = []
    private var response: Result<CommandResult, Error> = .success(
        .testValue(
            command: "applescript",
            arguments: ["do shell script \"curl -sL https://slim.sh/install.sh | sh\" with administrator privileges"],
            exitCode: 0
        )
    )

    func runWithAdministratorPrivileges(command: String) async throws -> CommandResult {
        commands.append(command)
        return try response.get()
    }

    func recordedCommands() -> [String] {
        commands
    }
}

private final class LockedStringBuffer: @unchecked Sendable {
    private let lock = NSLock()
    private var storage: [String] = []

    var values: [String] {
        lock.lock()
        defer { lock.unlock() }
        return storage
    }

    func append(_ value: String) {
        lock.lock()
        storage.append(value)
        lock.unlock()
    }
}
