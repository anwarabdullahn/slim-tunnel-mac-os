import XCTest
@testable import SlimCore

final class DockerServiceTests: XCTestCase {
    func testListRunningContainersParsesNDJSONRows() async throws {
        let mock = MockCommandRunner()
        let stdout = """
        {"ID":"abc123","Image":"nginx:latest","Status":"Up 2 minutes","Names":"web","Ports":"0.0.0.0:8080->80/tcp","Labels":"com.docker.compose.project=cbip,com.docker.compose.service=warehouse-api"}
        {"ID":"def456","Image":"redis:7","Status":"Up 1 minute","Names":"cache","Ports":"","Labels":""}
        """

        await mock.enqueueRunResponse(
            .success(
                .testValue(
                    command: "docker",
                    arguments: ["ps", "--format", "{{json .}}"],
                    stdout: stdout,
                    exitCode: 0
                )
            )
        )

        let service = DockerService(commandRunner: mock)
        let containers = try await service.listRunningContainers()

        XCTAssertEqual(containers.count, 2)
        XCTAssertEqual(containers[0].name, "cache")
        XCTAssertEqual(containers[1].name, "web")
        XCTAssertEqual(containers[1].ports.first?.hostPort, 8080)
        XCTAssertTrue(containers[0].ports.isEmpty)
        XCTAssertEqual(containers[1].composeProject, "cbip")
        XCTAssertEqual(containers[1].composeService, "warehouse-api")
        XCTAssertNil(containers[0].composeProject)
        XCTAssertNil(containers[0].composeService)

        let invocations = await mock.recordedInvocations()
        XCTAssertEqual(invocations, [
            .init(command: "docker", arguments: ["ps", "--format", "{{json .}}"])
        ])
    }

    func testListRunningContainersThrowsOnCommandFailure() async {
        let mock = MockCommandRunner()
        await mock.enqueueRunResponse(
            .success(
                .testValue(
                    command: "docker",
                    arguments: ["ps", "--format", "{{json .}}"],
                    stderr: "Cannot connect to the Docker daemon",
                    exitCode: 1
                )
            )
        )

        let service = DockerService(commandRunner: mock)

        do {
            _ = try await service.listRunningContainers()
            XCTFail("Expected DockerServiceError.commandFailed")
        } catch let error as DockerServiceError {
            switch error {
            case .commandFailed(let message):
                XCTAssertTrue(message.contains("Docker daemon"))
            }
        } catch {
            XCTFail("Unexpected error: \(error)")
        }
    }
}
