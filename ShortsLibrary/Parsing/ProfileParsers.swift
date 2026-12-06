import Foundation

struct ConfiguredProfileParser: ProfilePlatformParser {
    let source: MediaSource
    let supportedHosts: [String]
    let urlIDPatterns: [String]
    let idKeys: [String]
    let nameKeys: [String]
    let uniqueIDKeys: [String]
    let avatarKeys: [String]

    func parse(url: URL, html: String, capturedJSON: [String]) throws -> ParsedProfile {
        guard ProfileURLBuilder.isAllowed(url, for: source) else {
            throw AppError.unsupportedPlatform(url.host() ?? "未知")
        }

        let text = html + "\n" + capturedJSON.joined(separator: "\n")
        let userID = firstValidID(from: url.absoluteString, patterns: urlIDPatterns)
            ?? firstValidID(from: text, patterns: patterns(for: idKeys))
        guard let userID else {
            throw AppError.parsingFailed("未从\(source.displayName)主页中读取到用户 ID")
        }

        let metadata = HTMLMetadataExtractor.extract(html: html, finalURL: url)
        let name = firstString(from: text, patterns: patterns(for: nameKeys))
            ?? metadata.author?.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let name, !name.isEmpty, name.count <= 80 else {
            throw AppError.parsingFailed("未从\(source.displayName)主页中读取到用户名称")
        }

        let uniqueID = firstValidID(from: text, patterns: patterns(for: uniqueIDKeys))
        let avatar = firstURLString(from: text, avatarKeys: avatarKeys)
        let bio = firstString(from: text, patterns: [
            #""signature"\s*:\s*"((?:[^"\\]|\\.){1,240})""#,
            #""bio"\s*:\s*"((?:[^"\\]|\\.){1,240})""#,
            #""desc"\s*:\s*"((?:[^"\\]|\\.){1,240})""#,
            #""description"\s*:\s*"((?:[^"\\]|\\.){1,240})""#
        ])
        let profileURL = ProfileURLBuilder.canonicalURL(
            for: source,
            userID: userID,
            uniqueID: uniqueID
        ) ?? url

        let fromURL = firstValidID(from: url.absoluteString, patterns: urlIDPatterns) != nil
        return ParsedProfile(
            platform: source,
            platformUserId: userID,
            secUserId: source == .douyin ? userID : nil,
            uniqueID: uniqueID,
            displayName: name,
            bio: bio,
            avatarURLString: avatar,
            profileURL: profileURL,
            confidence: fromURL ? 100 : 90,
            rawSource: capturedJSON.isEmpty ? "html" : "html+captured"
        )
    }

    private func patterns(for keys: [String]) -> [String] {
        keys.flatMap { key in
            [
                #""\#(key)"\s*:\s*"([^"]{1,120})""#,
                #""\#(key)"\s*:\s*(\d{3,20})"#
            ]
        }
    }

    private func firstString(from text: String, patterns: [String]) -> String? {
        for pattern in patterns {
            guard let raw = firstCapture(pattern: pattern, in: text) else { continue }
            let value = decodeJSONString(raw)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if !value.isEmpty { return value }
        }
        return nil
    }

    private func firstValidID(from text: String, patterns: [String]) -> String? {
        for pattern in patterns {
            guard let raw = firstCapture(pattern: pattern, in: text) else { continue }
            let value = decodeJSONString(raw).trimmingCharacters(in: .whitespacesAndNewlines)
            if ProfileURLBuilder.isValidID(value) { return value }
        }
        return nil
    }

    private func firstURLString(from text: String, avatarKeys: [String]) -> String? {
        let avatarPatterns = avatarKeys.flatMap { key in
            [
                #""\#(key)"\s*:\s*\{[\s\S]{0,240}?"url_list"\s*:\s*\[\s*"([^"]+)""#,
                #""\#(key)"\s*:\s*\{[\s\S]{0,240}?"url"\s*:\s*"([^"]+)""#,
                #""\#(key)"\s*:\s*\[\s*"([^"]+)""#,
                #""\#(key)"\s*:\s*"([^"]+)""#
            ]
        } + [
            #"url_list"\s*:\s*\[\s*"([^"]+)""#,
            #"<img[^>]*class=["']?[^"']*avatar[^"']*["']?[^>]*src=["']([^"']+)["']"#,
            #"<img[^>]*src=["']([^"']+)["'][^>]*class=["']?[^"']*avatar[^"']*["']?#"#
        ]

        let candidates = avatarPatterns.compactMap { pattern -> String? in
            guard let raw = firstCapture(pattern: pattern, in: text) else { return nil }
            let decoded = decodeJSONString(raw)
            let value = decoded.hasPrefix("//") ? "https:" + decoded : decoded
            guard let url = URL(string: value),
                  ["http", "https"].contains(url.scheme?.lowercased() ?? "") else { return nil }
            return url.absoluteString
        }
        return candidates.first(where: isAvatarURL) ?? candidates.first
    }

    private func isAvatarURL(_ value: String) -> Bool {
        guard let url = URL(string: value) else { return false }
        let target = "\(url.host() ?? "")\(url.path)"
        return ["avatar", "face", "head", "profile"].contains { marker in
            target.localizedCaseInsensitiveContains(marker)
        }
    }

    private func decodeJSONString(_ raw: String) -> String {
        guard let data = "\"\(raw)\"".data(using: .utf8),
              let value = try? JSONDecoder().decode(String.self, from: data) else { return raw }
        return value
    }

    private func firstCapture(pattern: String, in text: String) -> String? {
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return nil }
        let range = NSRange(location: 0, length: text.utf16.count)
        guard let match = regex.firstMatch(in: text, range: range),
              match.numberOfRanges > 1,
              let swiftRange = Range(match.range(at: 1), in: text) else { return nil }
        return String(text[swiftRange])
    }
}

private extension Optional where Wrapped == String {
    var isEmpty: Bool { self?.isEmpty ?? true }
}
