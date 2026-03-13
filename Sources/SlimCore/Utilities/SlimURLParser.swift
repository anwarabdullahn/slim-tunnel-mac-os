import Foundation

public enum SlimURLParser {
    public static func extractFirstURL(from text: String) -> URL? {
        let pattern = #"https://[A-Za-z0-9._~:/?#\[\]@!$&'()*+,;=%-]+"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else {
            return nil
        }

        let range = NSRange(location: 0, length: text.utf16.count)
        guard let match = regex.firstMatch(in: text, range: range), let swiftRange = Range(match.range, in: text) else {
            return nil
        }

        let rawURL = String(text[swiftRange]).trimmingCharacters(in: CharacterSet(charactersIn: "),.;]"))
        return URL(string: rawURL)
    }
}
