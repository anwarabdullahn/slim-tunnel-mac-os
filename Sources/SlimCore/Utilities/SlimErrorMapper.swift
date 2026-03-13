import Foundation

public enum SlimErrorMapper {
    public static func userFacingMessage(from rawMessage: String) -> String {
        let trimmed = rawMessage.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            return "Slim failed with an unknown error."
        }

        let normalized = trimmed.lowercased()

        if normalized.contains("login") || normalized.contains("not authenticated") || normalized.contains("unauthorized") {
            return "Slim authentication is required. Run `slim login` in Terminal, then retry."
        }

        if normalized.contains("permission denied") || normalized.contains("operation not permitted") || normalized.contains("access denied") {
            return "Slim needs local system permissions. Approve macOS prompts and retry."
        }

        if normalized.contains("address already in use") || normalized.contains("bind") {
            return "The selected host port is already in use. Pick another published port and retry."
        }

        if normalized.contains("network") && (normalized.contains("unreachable") || normalized.contains("timed out")) {
            return "Slim could not reach the network. Check connectivity and retry."
        }

        return trimmed
    }

    public static func failureMessageIfPresent(in rawLine: String) -> String? {
        let trimmed = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return nil
        }

        let normalized = trimmed.lowercased()
        let indicators = [
            "error",
            "failed",
            "failure",
            "denied",
            "forbidden",
            "unauthorized",
            "not authenticated",
            "login",
            "not logged in",
            "permission denied",
            "operation not permitted"
        ]

        guard indicators.contains(where: { normalized.contains($0) }) else {
            return nil
        }

        return userFacingMessage(from: trimmed)
    }

    public static func isAuthenticationRequiredMessage(_ message: String) -> Bool {
        let normalized = message.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if normalized.isEmpty {
            return false
        }

        return normalized.contains("slim login") ||
            normalized.contains("not authenticated") ||
            normalized.contains("unauthorized") ||
            normalized.contains("not logged in")
    }
}
