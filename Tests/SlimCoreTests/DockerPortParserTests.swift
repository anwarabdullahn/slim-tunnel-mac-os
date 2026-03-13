import XCTest
@testable import SlimCore

final class DockerPortParserTests: XCTestCase {
    func testParsesStandardDockerPortMapping() {
        let raw = "0.0.0.0:8080->80/tcp, :::8080->80/tcp"

        let ports = DockerPortParser.parsePublishedPorts(raw)

        XCTAssertEqual(ports.count, 1)
        XCTAssertEqual(ports.first?.hostPort, 8080)
        XCTAssertEqual(ports.first?.containerPort, 80)
        XCTAssertEqual(ports.first?.protocolType, .tcp)
    }

    func testIgnoresUnpublishedExposedPorts() {
        let raw = "80/tcp, 443/tcp"

        let ports = DockerPortParser.parsePublishedPorts(raw)

        XCTAssertTrue(ports.isEmpty)
    }

    func testParsesMultipleMappings() {
        let raw = "127.0.0.1:5432->5432/tcp, 0.0.0.0:9000->9000/udp"

        let ports = DockerPortParser.parsePublishedPorts(raw)

        XCTAssertEqual(ports.count, 2)
        XCTAssertEqual(ports[0], ContainerPort(hostPort: 5432, containerPort: 5432, protocolType: .tcp))
        XCTAssertEqual(ports[1], ContainerPort(hostPort: 9000, containerPort: 9000, protocolType: .udp))
    }
}
