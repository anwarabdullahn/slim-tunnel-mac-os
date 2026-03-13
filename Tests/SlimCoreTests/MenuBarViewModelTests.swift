import XCTest
import Darwin
@testable import SlimCore

@MainActor
final class MenuBarViewModelTests: XCTestCase {
    func testExposeReusesExistingFailedTunnelForSameContainerPort() async throws {
        let temporaryDirectory = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: temporaryDirectory) }

        let script = """
        #!/bin/sh
        echo "permission denied" 1>&2
        exit 1
        """
        try installFakeSlimScript(in: temporaryDirectory, script: script)

        let originalPath = ProcessInfo.processInfo.environment["PATH"] ?? ""
        setenv("PATH", "\(temporaryDirectory.path):\(originalPath)", 1)
        defer { setenv("PATH", originalPath, 1) }

        let commandRunner = CommandRunner()
        let dependencyService = DependencyService(commandRunner: commandRunner)
        let installerService = InstallerService(commandRunner: commandRunner, dependencies: dependencyService)
        let dockerService = DockerService(commandRunner: commandRunner)
        let slimService = SlimService(commandRunner: commandRunner)
        let telemetry = TelemetryService(subsystem: "SlimCoreTests", category: "menu-bar-view-model")

        let viewModel = MenuBarViewModel(
            dependencies: dependencyService,
            installer: installerService,
            dockerService: dockerService,
            slimService: slimService,
            telemetry: telemetry,
            refreshIntervalNanoseconds: 60_000_000_000,
            authRetryIntervalNanoseconds: 60_000_000_000
        )

        let container = RunningContainer(
            id: "container-1",
            name: "api",
            image: "example/api:latest",
            status: "Up 1 minute",
            ports: [ContainerPort(hostPort: 8080, containerPort: 80, protocolType: .tcp)]
        )
        let port = container.ports[0]

        viewModel.expose(container: container, port: port)

        let firstFailureObserved = await waitUntil(timeoutNanoseconds: 2_000_000_000) {
            guard viewModel.tunnels.count == 1 else {
                return false
            }
            return viewModel.tunnels[0].status == .failed
        }
        XCTAssertTrue(firstFailureObserved)
        XCTAssertEqual(viewModel.tunnels.count, 1)

        let firstTunnelID = viewModel.tunnels[0].id

        viewModel.expose(container: container, port: port)

        XCTAssertEqual(viewModel.tunnels.count, 1)
        XCTAssertEqual(viewModel.tunnels[0].id, firstTunnelID)

        let secondFailureObserved = await waitUntil(timeoutNanoseconds: 2_000_000_000) {
            guard viewModel.tunnels.count == 1 else {
                return false
            }
            return viewModel.tunnels[0].id == firstTunnelID && viewModel.tunnels[0].status == .failed
        }
        XCTAssertTrue(secondFailureObserved)

        await viewModel.shutdown()
    }

    private func makeTemporaryDirectory() throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("slim-ui-view-model-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private func installFakeSlimScript(in directory: URL, script: String) throws {
        let scriptURL = directory.appendingPathComponent("slim")
        try script.write(to: scriptURL, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: scriptURL.path)
    }

    private func waitUntil(
        timeoutNanoseconds: UInt64,
        pollNanoseconds: UInt64 = 50_000_000,
        condition: @escaping @MainActor () -> Bool
    ) async -> Bool {
        let deadline = DispatchTime.now().uptimeNanoseconds + timeoutNanoseconds

        while DispatchTime.now().uptimeNanoseconds < deadline {
            if await MainActor.run(body: condition) {
                return true
            }
            try? await Task.sleep(nanoseconds: pollNanoseconds)
        }

        return await MainActor.run(body: condition)
    }
}
