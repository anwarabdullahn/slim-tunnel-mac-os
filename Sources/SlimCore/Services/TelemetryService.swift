import Foundation
import OSLog

public enum TelemetryLevel: String, Sendable {
    case info
    case warning
    case error
}

public struct TelemetryEntry: Identifiable, Sendable {
    public let id: UUID
    public let timestamp: Date
    public let level: TelemetryLevel
    public let category: String
    public let message: String
    public let metadata: [String: String]

    public init(
        id: UUID = UUID(),
        timestamp: Date = Date(),
        level: TelemetryLevel,
        category: String,
        message: String,
        metadata: [String: String] = [:]
    ) {
        self.id = id
        self.timestamp = timestamp
        self.level = level
        self.category = category
        self.message = message
        self.metadata = metadata
    }
}

public actor TelemetryService {
    private let logger: Logger
    private let maxEntries: Int
    private var entries: [TelemetryEntry] = []

    public init(subsystem: String = "SlimMenuBarApp", category: String = "telemetry", maxEntries: Int = 300) {
        self.logger = Logger(subsystem: subsystem, category: category)
        self.maxEntries = maxEntries
    }

    public func record(
        level: TelemetryLevel,
        category: String,
        message: String,
        metadata: [String: String] = [:]
    ) {
        let entry = TelemetryEntry(level: level, category: category, message: message, metadata: metadata)
        entries.append(entry)

        if entries.count > maxEntries {
            entries.removeFirst(entries.count - maxEntries)
        }

        let rendered = "[\(category)] \(message)\(renderMetadata(metadata))"
        switch level {
        case .info:
            logger.info("\(rendered, privacy: .public)")
        case .warning:
            logger.warning("\(rendered, privacy: .public)")
        case .error:
            logger.error("\(rendered, privacy: .public)")
        }
    }

    public func recentEntries(limit: Int = 100) -> [TelemetryEntry] {
        guard limit > 0 else {
            return []
        }
        return Array(entries.suffix(limit))
    }

    private func renderMetadata(_ metadata: [String: String]) -> String {
        guard !metadata.isEmpty else {
            return ""
        }

        let rendered = metadata
            .sorted { lhs, rhs in lhs.key < rhs.key }
            .map { "\($0.key)=\($0.value)" }
            .joined(separator: " ")

        return " {\(rendered)}"
    }
}
