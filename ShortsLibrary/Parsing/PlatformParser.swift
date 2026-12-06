import Foundation

protocol PlatformParser {
    var source: MediaSource { get }
    var supportedHosts: [String] { get }
    func canHandle(url: URL) -> Bool
    func parse(url: URL) async throws -> ParsedMedia
}

extension PlatformParser {
    func canHandle(url: URL) -> Bool {
        guard let host = url.host()?.lowercased() else { return false }
        let hostMatches = supportedHosts.contains { base in
            host == base || host.hasSuffix(".\(base)")
        }
        guard hostMatches else { return false }

        let path = url.path.lowercased()
        let profileMarkers = ["/user/", "/profile/", "/user/profile/", "/space/"]
        return !profileMarkers.contains { path.contains($0) }
    }
}
