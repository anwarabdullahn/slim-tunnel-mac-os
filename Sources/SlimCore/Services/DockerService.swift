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

            containers.append(
                RunningContainer(
                    id: row.id,
                    name: displayName,
                    image: row.image,
                    status: row.status,
                    ports: DockerPortParser.parsePublishedPorts(row.ports)
                )
            )
        }

        return containers.sorted { lhs, rhs in
            lhs.name.localizedCaseInsensitiveCompare(rhs.name) == .orderedAscending
        }
    }
}

private struct DockerPSRow: Decodable {
    let id: String
    let image: String
    let status: String
    let names: String
    let ports: String

    enum CodingKeys: String, CodingKey {
        case id = "ID"
        case image = "Image"
        case status = "Status"
        case names = "Names"
        case ports = "Ports"
    }
}
