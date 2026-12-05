import Foundation

struct AuthorIdentity {
    var userID: String?
    var uniqueID: String?
    var profileURL: URL?
}

enum AuthorExtractor {
    static func extract(platform: MediaSource, html: String, url: URL) -> AuthorIdentity {
        var identity = AuthorIdentity()
        identity.userID = first(validID: capture(from: url.absoluteString, patterns: idPatterns(for: platform)))
            ?? first(validID: capture(from: html, patterns: idPatterns(for: platform)))
        identity.uniqueID = first(validID: capture(from: html, patterns: uniqueIDPatterns(for: platform)))
        identity.profileURL = ProfileURLBuilder.canonicalURL(
            for: platform,
            userID: identity.userID,
            uniqueID: identity.uniqueID
        )
        return identity
    }

    private static func idPatterns(for platform: MediaSource) -> [String] {
        switch platform {
        case .douyin:
            return [
                #""sec_uid"\s*:\s*"([A-Za-z0-9_-]+)""#,
                #""secUid"\s*:\s*"([A-Za-z0-9_-]+)""#,
                #"/user/([A-Za-z0-9_-]{8,})"#,
                #""uid"\s*:\s*"(\d{4,})""#,
                #""uid"\s*:\s*(\d{4,})"#
            ]
        case .kuaishou:
            return [
                #"/profile/([A-Za-z0-9_-]{5,})"#,
                #""userId"\s*:\s*"([A-Za-z0-9_-]{5,})""#,
                #""userId"\s*:\s*([A-Za-z0-9_-]{5,})"#,
                #""user_id"\s*:\s*"([A-Za-z0-9_-]{5,})""#,
                #""user_id"\s*:\s*([A-Za-z0-9_-]{5,})"#,
                #""userIdStr"\s*:\s*"([A-Za-z0-9_-]{5,})""#
            ]
        case .xiaohongshu:
            return [
                #"/user/profile/([A-Za-z0-9_-]{5,})"#,
                #""userId"\s*:\s*"([A-Za-z0-9_-]{5,})""#,
                #""user_id"\s*:\s*"([A-Za-z0-9_-]{5,})""#,
                #""userId"\s*:\s*([A-Za-z0-9_-]{5,})"#
            ]
        case .bilibili:
            return [
                #"space\.bilibili\.com/(\d+)"#,
                #""owner"\s*:\s*\{[^}]*?"mid"\s*:\s*(\d+)"#,
                #""author"\s*:\s*\{[^}]*?"mid"\s*:\s*(\d+)"#,
                #""mid"\s*:\s*(\d+)"#
            ]
        case .wechatChannels:
            return [
                #""finderUserName"\s*:\s*"([A-Za-z0-9_-]{5,})""#,
                #""username"\s*:\s*"([A-Za-z0-9_-]{5,})""#,
                #"/finder-preview/([A-Za-z0-9_-]{5,})"#,
                #"/sph/([A-Za-z0-9_-]{5,})"#
            ]
        }
    }

    private static func uniqueIDPatterns(for platform: MediaSource) -> [String] {
        switch platform {
        case .douyin:
            return [
                #""unique_id"\s*:\s*"([^"]{2,40})""#,
                #""uniqueId"\s*:\s*"([^"]{2,40})""#
            ]
        case .xiaohongshu:
            return [
                #""red_id"\s*:\s*"([^"]{2,40})""#,
                #""redId"\s*:\s*"([^"]{2,40})""#
            ]
        default:
            return []
        }
    }

    private static func capture(from text: String, patterns: [String]) -> String? {
        for pattern in patterns {
            guard let regex = try? NSRegularExpression(pattern: pattern) else { continue }
            let range = NSRange(location: 0, length: text.utf16.count)
            guard let match = regex.firstMatch(in: text, range: range),
                  match.numberOfRanges > 1,
                  let range = Range(match.range(at: 1), in: text) else { continue }
            let value = String(text[range]).trimmingCharacters(in: .whitespacesAndNewlines)
            if !value.isEmpty { return value }
        }
        return nil
    }

    private static func first(validID value: String?) -> String? {
        guard let value, ProfileURLBuilder.isValidID(value) else { return nil }
        return value
    }
}
