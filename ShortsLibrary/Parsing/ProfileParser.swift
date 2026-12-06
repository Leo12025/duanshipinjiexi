import Foundation

struct ParsedProfile: Sendable {
    let platform: MediaSource
    let platformUserId: String
    let secUserId: String?
    let uniqueID: String?
    let displayName: String
    let bio: String?
    let avatarURLString: String?
    let profileURL: URL
    let confidence: Int
    let rawSource: String
}

protocol ProfilePlatformParser {
    var source: MediaSource { get }
    var supportedHosts: [String] { get }
    var urlIDPatterns: [String] { get }
    func canHandle(url: URL) -> Bool
    func parse(url: URL, html: String, capturedJSON: [String]) throws -> ParsedProfile
}

extension ProfilePlatformParser {
    func canHandle(url: URL) -> Bool {
        guard let host = url.host()?.lowercased() else { return false }
        let hostMatches = supportedHosts.contains { base in
            host == base || host.hasSuffix(".\(base)")
        }
        guard hostMatches else { return false }

        let absoluteString = url.absoluteString
        let range = NSRange(location: 0, length: absoluteString.utf16.count)
        return urlIDPatterns.contains { pattern in
            guard let regex = try? NSRegularExpression(pattern: pattern) else { return false }
            return regex.firstMatch(in: absoluteString, range: range) != nil
        }
    }
}
