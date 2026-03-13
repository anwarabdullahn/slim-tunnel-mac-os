import Foundation

public enum TransportProtocol: String, Codable, Sendable {
    case tcp
    case udp
}

public struct ContainerPort: Codable, Hashable, Identifiable, Sendable {
    public let hostPort: Int
    public let containerPort: Int
    public let protocolType: TransportProtocol

    public var id: String {
        "\(hostPort)-\(containerPort)-\(protocolType.rawValue)"
    }

    public init(hostPort: Int, containerPort: Int, protocolType: TransportProtocol) {
        self.hostPort = hostPort
        self.containerPort = containerPort
        self.protocolType = protocolType
    }
}

public struct RunningContainer: Codable, Hashable, Identifiable, Sendable {
    public let id: String
    public let name: String
    public let image: String
    public let status: String
    public let ports: [ContainerPort]
    public let composeProject: String?
    public let composeService: String?

    public init(
        id: String,
        name: String,
        image: String,
        status: String,
        ports: [ContainerPort],
        composeProject: String? = nil,
        composeService: String? = nil
    ) {
        self.id = id
        self.name = name
        self.image = image
        self.status = status
        self.ports = ports
        self.composeProject = composeProject
        self.composeService = composeService
    }
}
