import Foundation

public struct DetectedLink: Equatable, Sendable {
    public enum Kind: Sendable {
        case url
        case filePath
        case email
    }

    public let range: Range<Int> // column indices in line
    public let text: String
    public let targetURL: URL
    public let kind: Kind
}

public enum Linkifier {
    private static let urlRegex = try! NSRegularExpression(
        pattern: #"(https?://[^\s<>\"'\)\]]+)"#,
        options: [.caseInsensitive]
    )

    private static let filePathRegex = try! NSRegularExpression(
        pattern: #"(?:^|[\s'\"(])((?:/|~/)[^\s'\"\):]+)"#,
        options: []
    )

    public static func detectLinks(in line: String) -> [DetectedLink] {
        guard !line.isEmpty else { return [] }
        let nsLine = line as NSString
        let fullRange = NSRange(location: 0, length: nsLine.length)
        var results: [DetectedLink] = []

        for match in urlRegex.matches(in: line, range: fullRange) {
            var raw = nsLine.substring(with: match.range(at: 1))
            while let last = raw.last, [".", ",", ";", ":", "!", "?"].contains(last) {
                raw.removeLast()
            }
            if let url = URL(string: raw) {
                let start = match.range(at: 1).location
                let end = start + (raw as NSString).length
                results.append(DetectedLink(range: start..<end, text: raw, targetURL: url, kind: .url))
            }
        }

        for match in filePathRegex.matches(in: line, range: fullRange) {
            let range = match.range(at: 1)
            let raw = nsLine.substring(with: range)
            let expanded = (raw as NSString).expandingTildeInPath
            if FileManager.default.fileExists(atPath: expanded) {
                let url = URL(fileURLWithPath: expanded)
                let start = range.location
                let end = start + range.length
                if !results.contains(where: { $0.range.overlaps(start..<end) }) {
                    results.append(DetectedLink(range: start..<end, text: raw, targetURL: url, kind: .filePath))
                }
            }
        }
        return results
    }
}
