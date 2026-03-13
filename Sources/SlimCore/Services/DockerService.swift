import Foundation

public enum DockerServiceError: Error, LocalizedError {
    case commandFailed(String)

    public var errorDescription: String? {
        switch self {
        case .commandFailed(let message):
            return "Docker command failed: \(message)"
        }
    }
}

public actor DockerService {
    private let commandRunner: any CommandRunning

    public init(commandRunner: any CommandRunning) {
        self.commandRunner = commandRunner
    }

    public func listRunningContainers() async throws -> [RunningContainer] {
        let result = try await commandRunner.run(
            "docker",
            arguments: ["ps", "--format", "{{json .}}"],
            environment: [:]
        )

        guard result.wasSuccessful else {
            throw DockerServiceError.commandFailed(result.preferredErrorOutput)
        }

        let lines = result.stdout
            .split(whereSeparator: \.isNewline)
            .map(String.init)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }

        var containers: [RunningContainer] = []
        let decoder = JSONDecoder()

        for line in lines {
            guard let data = line.data(using: .utf8) else {
                continue
            }

            guard let row = try? decoder.decode(DockerPSRow.self, from: data) else {
                continue
            }

            let displayName = row.names
                .split(separator: ",")
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .first ?? row.id

            let labels = parseLabels(row.labels)
            let composeProject = labels["com.docker.compose.project"]?.trimmingCharacters(in: .whitespacesAndNewlines)
            let composeService = labels["com.docker.compose.service"]?.trimmingCharacters(in: .whitespacesAndNewlines)

            containers.append(
                RunningContainer(
                    id: row.id,
                    name: displayName,
                    image: row.image,
                    status: row.status,
                    ports: DockerPortParser.parsePublishedPorts(row.ports),
                    composeProject: composeProject?.isEmpty == true ? nil : composeProject,
                    composeService: composeService?.isEmpty == true ? nil : composeService
                )
            )
        }

        return containers.sorted { lhs, rhs in
            lhs.name.localizedCaseInsensitiveCompare(rhs.name) == .orderedAscending
        }
    }

    private func parseLabels(_ rawLabels: String) -> [String: String] {
        let trimmed = rawLabels.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return [:]
        }

        var result: [String: String] = [:]
        for part in trimmed.split(separator: ",") {
            let segment = part.trimmingCharacters(in: .whitespacesAndNewlines)
            guard let separatorIndex = segment.firstIndex(of: "=") else {
                continue
            }

            let key = String(segment[..<separatorIndex]).trimmingCharacters(in: .whitespacesAndNewlines)
            let value = String(segment[segment.index(after: separatorIndex)...]).trimmingCharacters(in: .whitespacesAndNewlines)
            guard !key.isEmpty else {
                continue
            }

            result[key] = value
        }

        return result
    }
}

private struct DockerPSRow: Decodable {
    let id: String
    let image: String
    let status: String
    let names: String
    let ports: String
    let labels: String

    enum CodingKeys: String, CodingKey {
        case id = "ID"
        case image = "Image"
        case status = "Status"
        case names = "Names"
        case ports = "Ports"
        case labels = "Labels"
    }
}
