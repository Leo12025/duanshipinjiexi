import XCTest
@testable import ShortsLibrary

final class CreatorTests: XCTestCase {
    func testProfileURLBuilderUsesUID() {
        XCTAssertEqual(
            ProfileURLBuilder.canonicalURL(for: .bilibili, userID: "123456")?.absoluteString,
            "https://space.bilibili.com/123456"
        )
        XCTAssertEqual(
            ProfileURLBuilder.canonicalURL(for: .douyin, userID: "MS4wLjABAAAA_demo")?.absoluteString,
            "https://www.douyin.com/user/MS4wLjABAAAA_demo"
        )
        XCTAssertNil(ProfileURLBuilder.canonicalURL(for: .douyin, userID: "bad id!"))
    }

    func testAuthorExtractorReadsDouyinID() {
        let html = #"""
        {"aweme_detail":{"author":{"sec_uid":"MS4wLjABAAAA_demo","nickname":"张三","unique_id":"zhangsan"}}}
        """#
        let identity = AuthorExtractor.extract(
            platform: .douyin,
            html: html,
            url: URL(string: "https://www.douyin.com/video/7123456789012345678")!
        )
        XCTAssertEqual(identity.userID, "MS4wLjABAAAA_demo")
        XCTAssertEqual(identity.uniqueID, "zhangsan")
        XCTAssertEqual(
            identity.profileURL?.absoluteString,
            "https://www.douyin.com/user/MS4wLjABAAAA_demo"
        )
    }

    func testProfileParserReadsBilibiliUIDFromURL() throws {
        let parser = ConfiguredProfileParser(
            source: .bilibili,
            supportedHosts: ["bilibili.com"],
            urlIDPatterns: [#"space\.bilibili\.com/(\d+)"#],
            idKeys: ["mid"],
            nameKeys: ["uname", "name"],
            uniqueIDKeys: [],
            avatarKeys: ["face"]
        )
        let html = #"""
        <html><head><meta name="author" content="影视up"></head>
        <body>{"uname":"影视up","face":"https://i0.hdslb.com/bfs/face/a.jpg"}</body></html>
        """#
        let profile = try parser.parse(
            url: URL(string: "https://space.bilibili.com/123456")!,
            html: html,
            capturedJSON: []
        )
        XCTAssertEqual(profile.platformUserId, "123456")
        XCTAssertEqual(profile.displayName, "影视up")
        XCTAssertEqual(profile.profileURL.absoluteString, "https://space.bilibili.com/123456")
    }

    func testNotLinkedFeedbackExpiresAfterThreeDays() {
        let active = AccountLinkFeedback(candidateKey: "douyin::abc")
        XCTAssertTrue(active.isActive)
        XCTAssertEqual(active.expiresAt.timeIntervalSince(active.createdAt), 3 * 24 * 60 * 60, accuracy: 1)

        let expired = AccountLinkFeedback(
            candidateKey: "douyin::abc",
            expiresAt: Date().addingTimeInterval(-60)
        )
        XCTAssertFalse(expired.isActive)
    }
}
