import Foundation

public enum TunnelStatus: String, Sendable {
    case starting
    case active
    case stopping
    case failed
}

public struct TunnelState: Identifiable, Hashable, Sendable {
    public let id: UUID
    public let containerId: String
    public let containerName: String
    public let hostPort: Int
    public var status: TunnelStatus
    public var publicURL: URL?
    public var errorMessage: String?
    public let startedAt: Date

    public init(
        id: UUID,
        containerId: String,
        containerName: String,
        hostPort: Int,
        status: TunnelStatus,
        publicURL: URL? = nil,
        errorMessage: String? = nil,
        startedAt: Date = Date()
    ) {
        self.id = id
        self.containerId = containerId
        self.containerName = containerName
        self.hostPort = hostPort
        self.status = status
        self.publicURL = publicURL
        self.errorMessage = errorMessage
        self.startedAt = startedAt
    }
}

public extension TunnelStatus {
    var label: String {
        switch self {
        case .starting:
            return "Starting"
        case .active:
            return "Active"
        case .stopping:
            return "Stopping"
        case .failed:
            return "Failed"
        }
    }
}
