import XCTest
import Darwin
@testable import SlimCore

final class SlimServiceTests: XCTestCase {
    func testStartTunnelEmitsActivatedURLAndStopTerminatesProcess() async throws {
        let temporaryDirectory = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: temporaryDirectory) }

        let script = """
        #!/bin/sh
        echo "starting tunnel"
        echo "share url: https://unit-test.slim.dev"
        sleep 10
        """
        try installFakeSlimScript(in: temporaryDirectory, script: script)

        let originalPath = ProcessInfo.processInfo.environment["PATH"] ?? ""
        setenv("PATH", "\(temporaryDirectory.path):\(originalPath)", 1)
        defer { setenv("PATH", originalPath, 1) }

        let commandRunner = CommandRunner()
        let slimService = SlimService(commandRunner: commandRunner)
        let events = TunnelEventCollector()

        let tunnelID = UUID()
        try await slimService.startTunnel(
            tunnelID: tunnelID,
            containerID: "c1",
            containerName: "web",
            hostPort: 3000,
            onEvent: { event in
                Task {
                    await events.append(event)
                }
            }
        )

        let activated = await waitUntil(timeoutNanoseconds: 2_000_000_000) {
            await events.hasActivatedURL()
        }
        XCTAssertTrue(activated)

        await slimService.stopTunnel(tunnelID)

        let terminated = await waitUntil(timeoutNanoseconds: 2_000_000_000) {
            await events.hasTerminationEvent()
        }
        XCTAssertTrue(terminated)
    }

    func testStartTunnelDetectsLoginRequiredFailure() async throws {
        let temporaryDirectory = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: temporaryDirectory) }

        let script = """
        #!/bin/sh
        echo "Please run slim login to continue" 1>&2
        exit 1
        """
        try installFakeSlimScript(in: temporaryDirectory, script: script)

        let originalPath = ProcessInfo.processInfo.environment["PATH"] ?? ""
        setenv("PATH", "\(temporaryDirectory.path):\(originalPath)", 1)
        defer { setenv("PATH", originalPath, 1) }

        let commandRunner = CommandRunner()
        let slimService = SlimService(commandRunner: commandRunner)
        let events = TunnelEventCollector()

        try await slimService.startTunnel(
            tunnelID: UUID(),
            containerID: "c2",
            containerName: "api",
            hostPort: 8080,
            onEvent: { event in
                Task {
                    await events.append(event)
                }
            }
        )

        let failedWithAuthMessage = await waitUntil(timeoutNanoseconds: 2_000_000_000) {
            await events.hasFailure(containing: "slim login")
        }
        XCTAssertTrue(failedWithAuthMessage)
    }

    private func makeTemporaryDirectory() throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("slim-ui-tests-\(UUID().uuidString)", isDirectory: true)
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
        condition: @escaping @Sendable () async -> Bool
    ) async -> Bool {
        let deadline = DispatchTime.now().uptimeNanoseconds + timeoutNanoseconds

        while DispatchTime.now().uptimeNanoseconds < deadline {
            if await condition() {
                return true
            }
            try? await Task.sleep(nanoseconds: pollNanoseconds)
        }

        return await condition()
    }
}

private actor TunnelEventCollector {
    private var events: [SlimTunnelEvent] = []

    func append(_ event: SlimTunnelEvent) {
        events.append(event)
    }

    func hasActivatedURL() -> Bool {
        events.contains(where: {
            if case .activated = $0 {
                return true
            }
            return false
        })
    }

    func hasTerminationEvent() -> Bool {
        events.contains(where: {
            if case .terminated = $0 {
                return true
            }
            return false
        })
    }

    func hasFailure(containing value: String) -> Bool {
        events.contains(where: {
            if case .failed(let message) = $0 {
                return message.localizedCaseInsensitiveContains(value)
            }
            return false
        })
    }
}
