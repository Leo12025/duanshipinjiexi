import Foundation

@MainActor
enum ProfileService {
    static func parse(url: URL) async throws -> ParsedProfile {
        guard let parser = ProfileParserRegistry.parser(for: url) else {
            throw AppError.unsupportedPlatform(url.host() ?? "未知")
        }

        if let publicPage = try? await NetworkClient.shared.html(from: url),
           let profile = try? parser.parse(url: publicPage.1, html: publicPage.0, capturedJSON: []) {
            return profile
        }

        let rendered = try await WebViewPageLoader.loadDetailed(from: url)
        do {
            return try parser.parse(
                url: rendered.url,
                html: rendered.html,
                capturedJSON: rendered.capturedJSON
            )
        } catch {
            throw AppError.parsingFailed("未从页面读取到完整的用户信息，请确认已登录或手动录入")
        }
    }
}
