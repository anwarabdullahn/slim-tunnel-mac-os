import XCTest
@testable import SlimCore

final class InstallerServiceTests: XCTestCase {
    func testInstallSlimSkipsWhenAlreadyInstalled() async throws {
        let mock = MockCommandRunner()
        await mock.enqueueRunResponse(.success(whichSuccess(command: "slim")))

        let dependencyService = DependencyService(commandRunner: mock)
        let installer = InstallerService(commandRunner: mock, dependencies: dependencyService)

        let progress = LockedStringBuffer()
        try await installer.installSlim { message in
            progress.append(message)
        }

        XCTAssertEqual(progress.values, ["Slim is already installed."])
        let invocations = await mock.recordedInvocations()
        XCTAssertEqual(invocations.count, 1)
    }

    func testInstallSlimUsesPrimaryHomebrewPath() async throws {
        let mock = MockCommandRunner()
        await mock.enqueueRunResponse(.success(whichMissing(command: "slim")))
        await mock.enqueueRunResponse(.success(whichSuccess(command: "brew")))
        await mock.enqueueRunResponse(.success(.testValue(command: "brew", arguments: ["install", "slim"], exitCode: 0)))
        await mock.enqueueRunResponse(.success(whichSuccess(command: "slim")))

        let dependencyService = DependencyService(commandRunner: mock)
        let installer = InstallerService(commandRunner: mock, dependencies: dependencyService)

        let progress = LockedStringBuffer()
        try await installer.installSlim { message in
            progress.append(message)
        }

        XCTAssertTrue(progress.values.contains("Installing Slim with Homebrew..."))
        XCTAssertTrue(progress.values.contains("Slim installed successfully."))

        let invocations = await mock.recordedInvocations()
        XCTAssertEqual(invocations.map(\.command), ["which", "which", "brew", "which"])
    }

    func testInstallSlimUsesFallbackTapWhenPrimaryInstallFails() async throws {
        let mock = MockCommandRunner()
        await mock.enqueueRunResponse(.success(whichMissing(command: "slim")))
        await mock.enqueueRunResponse(.success(whichSuccess(command: "brew")))
        await mock.enqueueRunResponse(.success(.testValue(command: "brew", arguments: ["install", "slim"], stderr: "No formula named slim", exitCode: 1)))
        await mock.enqueueRunResponse(.success(.testValue(command: "brew", arguments: ["tap", "sourcegraph/tap"], exitCode: 0)))
        await mock.enqueueRunResponse(.success(.testValue(command: "brew", arguments: ["install", "sourcegraph/tap/slim"], exitCode: 0)))
        await mock.enqueueRunResponse(.success(whichSuccess(command: "slim")))

        let dependencyService = DependencyService(commandRunner: mock)
        let installer = InstallerService(commandRunner: mock, dependencies: dependencyService)

        let progress = LockedStringBuffer()
        try await installer.installSlim { message in
            progress.append(message)
        }

        XCTAssertTrue(progress.values.contains("Primary install failed. Trying sourcegraph tap fallback..."))
        XCTAssertTrue(progress.values.contains("Slim installed successfully."))
    }

    func testInstallSlimThrowsWhenHomebrewIsMissing() async {
        let mock = MockCommandRunner()
        await mock.enqueueRunResponse(.success(whichMissing(command: "slim")))
        await mock.enqueueRunResponse(.success(whichMissing(command: "brew")))

        let dependencyService = DependencyService(commandRunner: mock)
        let installer = InstallerService(commandRunner: mock, dependencies: dependencyService)

        do {
            try await installer.installSlim { _ in }
            XCTFail("Expected InstallerError.homebrewUnavailable")
        } catch let error as InstallerError {
            switch error {
            case .homebrewUnavailable:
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
