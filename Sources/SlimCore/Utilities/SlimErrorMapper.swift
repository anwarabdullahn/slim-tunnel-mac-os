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
}
