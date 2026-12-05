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
    func canHandle(url: URL) -> Bool
    func parse(url: URL, html: String, capturedJSON: [String]) throws -> ParsedProfile
}

extension ProfilePlatformParser {
    func canHandle(url: URL) -> Bool {
        guard let host = url.host()?.lowercased() else { return false }
        return supportedHosts.contains { base in
            host == base || host.hasSuffix(".\(base)")
        }
    }
}
