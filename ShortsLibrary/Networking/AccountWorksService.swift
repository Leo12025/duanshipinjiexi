import Foundation
import SwiftData

/// 已关注账号的作品增量同步。
///
/// 只读取用户主动打开的账号作品页，并从页面 HTML / XHR 中抽取公开作品链接；
/// 不构造平台签名、不绕过风控、不做全网批量抓取。
@MainActor
enum AccountWorksService {
    private static let maxWorksPerSync = 12

    static func sync(account: FollowedAccount, in context: ModelContext) async throws -> String {
        let platform = account.platformEnum
        guard let profileURL = canonicalProfileURL(for: account) else {
            throw AppError.parsingFailed("账号 ID 无效，无法生成主页链接")
        }
        guard let worksURL = worksURL(for: platform, profileURL: profileURL) else {
            throw AppError.parsingFailed("\(platform.displayName)暂不支持作品同步")
        }

        let rendered = try await WebViewPageLoader.loadDetailed(from: worksURL)
        let text = rendered.html + "\n" + rendered.capturedJSON.joined(separator: "\n")
        let links = workLinks(for: platform, in: text)
        guard !links.isEmpty else {
            throw AppError.parsingFailed("未从作品页找到可解析链接，请确认已登录或该账号没有公开作品")
        }

        var created = 0
        var existing = 0
        var failed = 0
        for url in links.prefix(maxWorksPerSync) {
            do {
                let outcome = try await LinkIngestService.ingest(url: url, modelContext: context)
                if outcome.isNew { created += 1 } else { existing += 1 }
            } catch {
                failed += 1
            }
        }

        account.lastCheckedAt = Date()
        account.syncedAt = Date()
        try? context.save()

        var summary = "发现 \(links.count) 个作品，新增 \(created) 个，已存在 \(existing) 个"
        if failed > 0 { summary += "，失败 \(failed) 个" }
        return summary
    }

    private static func canonicalProfileURL(for account: FollowedAccount) -> URL? {
        if let raw = account.profileURLString,
           let url = URL(string: raw),
           ProfileURLBuilder.isAllowed(url, for: account.platformEnum) {
            return url
        }
        return ProfileURLBuilder.canonicalURL(
            for: account.platformEnum,
            userID: account.platformUserId,
            uniqueID: account.uniqueID
        )
    }

    private static func worksURL(for platform: MediaSource, profileURL: URL) -> URL? {
        var components = URLComponents(url: profileURL, resolvingAgainstBaseURL: false)
        switch platform {
        case .bilibili:
            components?.path = profileURL.path.hasSuffix("/video")
                ? profileURL.path
                : profileURL.path + "/video"
            components?.query = nil
        case .douyin:
            components?.queryItems = [URLQueryItem(name: "showTab", value: "post")]
        case .kuaishou:
            components?.queryItems = [URLQueryItem(name: "tab", value: "video")]
        case .xiaohongshu:
            components?.queryItems = [URLQueryItem(name: "channel", value: "note")]
        case .wechatChannels:
            return nil
        }
        return components?.url
    }

    private static func workLinks(for platform: MediaSource, in text: String) -> [URL] {
        var candidates: [URL] = []

        switch platform {
        case .bilibili:
            candidates += matches(#"BV[0-9A-Za-z]{10}"#, in: text).compactMap {
                URL(string: "https://www.bilibili.com/video/\($0)")
            }
            candidates += matches(#"/video/av(\d+)"#, in: text).compactMap {
                URL(string: "https://www.bilibili.com/video/av\($0)")
            }
        case .douyin:
            candidates += matches(#"/video/(\d{8,})"#, in: text).compactMap {
                URL(string: "https://www.douyin.com/video/\($0)")
            }
        case .kuaishou:
            candidates += matches(#"/(?:short-video|video)/(\d{8,})"#, in: text).compactMap {
                URL(string: "https://www.kuaishou.com/short-video/\($0)")
            }
        case .xiaohongshu:
            candidates += matches(#"/explore/([0-9a-fA-F]{16,})"#, in: text).compactMap {
                URL(string: "https://www.xiaohongshu.com/explore/\($0)")
            }
        case .wechatChannels:
            break
        }

        candidates += LinkExtractor.allURLs(in: text).filter { url in
            ProfileURLBuilder.isAllowed(url, for: platform)
                && ProfileParserRegistry.parser(for: url) == nil
                && ParserRegistry.parser(for: url) != nil
        }

        var seen: Set<String> = []
        return candidates.filter { url in
            guard ProfileURLBuilder.isAllowed(url, for: platform),
                  ProfileParserRegistry.parser(for: url) == nil,
                  ParserRegistry.parser(for: url) != nil else { return false }
            return seen.insert(url.normalizedCacheKey).inserted
        }
    }

    private static func matches(_ pattern: String, in text: String) -> [String] {
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return [] }
        let range = NSRange(text.startIndex..., in: text)
        return regex.matches(in: text, options: [], range: range).compactMap { match in
            let capture = match.numberOfRanges > 1 ? match.range(at: 1) : match.range
            guard let swiftRange = Range(capture, in: text) else { return nil }
            return String(text[swiftRange])
        }
    }
}
