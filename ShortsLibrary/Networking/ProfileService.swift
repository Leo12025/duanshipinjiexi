import Foundation

@MainActor
enum ProfileService {
    static func parse(url: URL) async throws -> ParsedProfile {
        guard let parser = ProfileParserRegistry.parser(for: url) else {
            throw AppError.unsupportedPlatform(url.host() ?? "未知")
        }

        if !prefersWebView(for: url),
           let publicPage = try? await NetworkClient.shared.html(from: url) {
            try PublicPageLoader.ensureNotBlocked(html: publicPage.0, url: publicPage.1)
            if let profile = try? parser.parse(url: publicPage.1, html: publicPage.0, capturedJSON: []) {
                return profile
            }
        }

        let rendered = try await WebViewPageLoader.loadDetailed(from: url)
        let pageText = rendered.html + "\n" + rendered.capturedJSON.map { "<script>\($0)</script>" }.joined(separator: "\n")
        try PublicPageLoader.ensureNotBlocked(html: pageText, url: rendered.url)
        do {
            return try parser.parse(
                url: rendered.url,
                html: rendered.html,
                capturedJSON: rendered.capturedJSON
            )
        } catch {
            if prefersWebView(for: url) {
                throw AppError.verificationRequired(platformName(for: url))
            }
            throw AppError.parsingFailed("未从页面读取到完整的用户信息，请确认已登录或手动录入")
        }
    }

    static func parse(url: URL, html: String, capturedJSON: [String]) throws -> ParsedProfile {
        guard let parser = ProfileParserRegistry.parser(for: url) else {
            throw AppError.unsupportedPlatform(url.host() ?? "未知")
        }
        let pageText = html + "\n" + capturedJSON.joined(separator: "\n")
        try PublicPageLoader.ensureNotRateLimited(html: pageText)
        do {
            return try parser.parse(url: url, html: html, capturedJSON: capturedJSON)
        } catch {
            throw AppError.parsingFailed("未从页面读取到完整的用户信息，请确认已登录或手动录入")
        }
    }

    private static func platformName(for url: URL) -> String {
        ProfileParserRegistry.parser(for: url)?.source.displayName
            ?? ParserRegistry.parser(for: url)?.source.displayName
            ?? "该平台"
    }

    private static func prefersWebView(for url: URL) -> Bool {
        let host = url.host()?.lowercased() ?? ""
        return host.contains("xiaohongshu") || host.contains("xhslink")
            || host.contains("douyin") || host.contains("iesdouyin")
    }
}
