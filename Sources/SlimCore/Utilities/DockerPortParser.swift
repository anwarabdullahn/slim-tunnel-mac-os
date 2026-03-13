import Foundation

public enum DockerPortParser {
    public static func parsePublishedPorts(_ portsColumn: String) -> [ContainerPort] {
        if portsColumn.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return []
        }

        let mappings = portsColumn.split(separator: ",")
        var deduped: Set<ContainerPort> = []

        for rawMapping in mappings {
            let mapping = rawMapping.trimmingCharacters(in: .whitespacesAndNewlines)
            guard mapping.contains("->") else { continue }

            let sides = mapping.components(separatedBy: "->")
            guard sides.count == 2 else { continue }

            guard
                let hostPort = extractLastPortNumber(from: sides[0]),
                let destination = extractContainerPortAndProtocol(from: sides[1])
            else {
                continue
            }

            deduped.insert(
                ContainerPort(
                    hostPort: hostPort,
                    containerPort: destination.port,
                    protocolType: destination.protocolType
                )
            )
        }

        return deduped.sorted { lhs, rhs in
            if lhs.hostPort == rhs.hostPort {
                return lhs.containerPort < rhs.containerPort
            }
            return lhs.hostPort < rhs.hostPort
        }
    }

    private static func extractLastPortNumber(from value: String) -> Int? {
        let digitRuns = value.split(whereSeparator: { !$0.isNumber })
        guard let lastRun = digitRuns.last else {
            return nil
        }
        return Int(lastRun)
    }

    private static func extractContainerPortAndProtocol(from value: String) -> (port: Int, protocolType: TransportProtocol)? {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        let parts = trimmed.split(separator: "/")
        guard parts.count == 2, let containerPort = Int(parts[0]) else {
            return nil
        }

        let protocolString = String(parts[1]).lowercased()
        guard let protocolType = TransportProtocol(rawValue: protocolString) else {
            return nil
        }

        return (containerPort, protocolType)
    }
}
