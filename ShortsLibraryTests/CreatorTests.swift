import XCTest
import SwiftData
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

@MainActor
final class CreatorLinkingTests: XCTestCase {
    private func makeContext() throws -> ModelContext {
        let schema = Schema([
            Creator.self,
            FollowedAccount.self,
            LibraryItem.self,
            MediaFile.self,
            PendingAccountCandidate.self,
            AccountLinkFeedback.self
        ])
        let container = try ModelContainer(
            for: schema,
            configurations: ModelConfiguration(inMemory: true)
        )
        return ModelContext(container)
    }

    private func makeItem(context: ModelContext) -> LibraryItem {
        let item = LibraryItem(
            source: .douyin,
            sourceId: UUID().uuidString,
            kind: .video,
            title: "测试视频",
            author: "张三",
            caption: nil,
            pageURL: URL(string: "https://www.douyin.com/video/1")!
        )
        context.insert(item)
        return item
    }

    func testNotLinkedSuppressionIsGlobalAndExpires() throws {
        let context = try makeContext()
        let item = makeItem(context: context)
        let candidate = AccountCandidate(
            platform: .douyin,
            platformUserId: "uid-1",
            displayName: "张三",
            confidence: 90,
            reason: "测试",
            itemID: item.id
        )

        AccountLinkingService.recordNotLinked(candidate: candidate, in: context)

        let anotherItem = makeItem(context: context)
        let sameCreatorOnAnotherItem = AccountCandidate(
            platform: .douyin,
            platformUserId: candidate.platformUserId,
            displayName: candidate.displayName,
            confidence: 90,
            reason: "测试",
            itemID: anotherItem.id
        )
        XCTAssertTrue(AccountLinkingService.isSuppressed(candidate: sameCreatorOnAnotherItem, in: context))

        let feedbacks = try context.fetch(FetchDescriptor<AccountLinkFeedback>())
        XCTAssertEqual(feedbacks.count, 1)
        XCTAssertNil(feedbacks.first?.itemID)
        feedbacks.first?.expiresAt = Date().addingTimeInterval(-1)
        XCTAssertFalse(AccountLinkingService.isSuppressed(candidate: sameCreatorOnAnotherItem, in: context))
    }

    func testRestoredV1BackupMigratesCreatorAndProfileURL() throws {
        let context = try makeContext()
        let now = ISO8601DateFormatter().string(from: Date())
        let itemID = UUID().uuidString
        let accountID = UUID().uuidString
        let backup: [String: Any] = [
            "version": 1,
            "exportedAt": now,
            "items": [[
                "id": itemID,
                "source": "douyin",
                "sourceId": "video-1",
                "kind": "video",
                "title": "视频",
                "author": "张三",
                "pageURLString": "https://www.douyin.com/video/1",
                "createdAt": now,
                "updatedAt": now,
                "isFavorite": false,
                "isTrashed": false,
                "sourceImageURLStrings": [],
                "downloadFailed": false,
                "files": []
            ]],
            "accounts": [[
                "id": accountID,
                "platform": "douyin",
                "platformUserId": "uid1",
                "displayName": "张三",
                "source": "profile",
                "syncedAt": now,
                "createdAt": now,
                "profileURLString": NSNull()
            ]]
        ]
        let data = try JSONSerialization.data(withJSONObject: backup)
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("creator-migration-\(UUID().uuidString).json")
        try data.write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }

        try LibraryBackup.restore(from: url, in: context)
        CreatorMigrationService.runIfNeeded(in: context)

        let items = try context.fetch(FetchDescriptor<LibraryItem>())
        let accounts = try context.fetch(FetchDescriptor<FollowedAccount>())
        XCTAssertTrue(items.isEmpty, "资源库视频属于中转数据，不应从备份恢复")
        let account = try XCTUnwrap(accounts.first)
        XCTAssertEqual(account.profileURLString, "https://www.douyin.com/user/uid1")
        XCTAssertNotNil(account.creator, "主页账号仍应纳入长期创作者存档")
    }

    func testMergeKeepsAccountsAndItems() throws {
        let context = try makeContext()
        let source = Creator(name: "旧")
        let target = Creator(name: "新")
        context.insert(source)
        context.insert(target)

        let account = FollowedAccount(
            platform: .douyin,
            platformUserId: "uid-2",
            displayName: "旧",
            source: .profile
        )
        let item = makeItem(context: context)
        account.creator = source
        item.creator = source
        context.insert(account)

        CreatorRepository.merge(source, into: target, in: context)

        XCTAssertEqual(target.accounts.count, 1)
        XCTAssertEqual(target.items.count, 1)
        XCTAssertTrue(target.aliases.contains("旧"))
        XCTAssertEqual(account.creator?.id, target.id)
        XCTAssertEqual(item.creator?.id, target.id)
    }

    func testNameOnlyCandidateCannotCreatePlatformAccount() throws {
        let context = try makeContext()
        let creator = Creator(name: "已有用户")
        context.insert(creator)
        let item = makeItem(context: context)
        let candidate = AccountCandidate(
            platform: .douyin,
            platformUserId: "name:张三",
            displayName: "张三",
            confidence: 30,
            reason: "仅凭名称",
            source: "nameOnly",
            itemID: item.id
        )

        let linked = AccountLinkingService.link(candidate: candidate, to: item, in: context)
        XCTAssertNil(linked)

        AccountLinkingService.merge(candidate: candidate, into: creator, item: item, in: context)
        let accounts = try context.fetch(FetchDescriptor<FollowedAccount>())
        XCTAssertTrue(accounts.isEmpty)
        XCTAssertEqual(item.creator?.id, creator.id)
    }

    func testAIRejectsInvalidOrPlaceholderIDs() {
        let candidate = AccountCandidate(
            platform: .douyin,
            platformUserId: "name:张三",
            displayName: "张三",
            confidence: 30,
            reason: "仅凭名称",
            source: "nameOnly"
        )
        let response = AccountResponse(accounts: [
            AccountSuggestion(
                platform: "douyin",
                platformUserId: "bad id!",
                displayName: "张三",
                confidence: 99,
                evidence: "非法 ID"
            ),
            AccountSuggestion(
                platform: "douyin",
                platformUserId: "name:张三",
                displayName: "张三",
                confidence: 99,
                evidence: "名称占位符"
            ),
            AccountSuggestion(
                platform: "douyin",
                platformUserId: "valid_uid",
                displayName: "张三",
                confidence: 99,
                evidence: "本地已有账号"
            ),
            AccountSuggestion(
                platform: "douyin",
                platformUserId: "hallucinated_uid",
                displayName: "张三",
                confidence: 99,
                evidence: "幻觉 ID"
            )
        ])

        let results = AIAccountAssistant.sanitizedAccounts(
            from: response,
            candidate: candidate,
            allowedUserIDs: ["valid_uid"]
        )
        XCTAssertEqual(results.count, 1)
        XCTAssertEqual(results.first?.platformUserId, "valid_uid")
        XCTAssertLessThanOrEqual(results.first?.confidence ?? 101, 80)
    }

    func testMigrationDoesNotRelinkUnlinkedItems() throws {
        let context = try makeContext()
        let item = makeItem(context: context)
        item.authorMatchSource = "unlinked"
        try context.save()

        CreatorMigrationService.runIfNeeded(in: context)

        XCTAssertNil(item.creator, "用户主动取消关联的视频不应被迁移重新挂回")
    }

    func testSuppressionWorksByCreatorIDAndCanBeCleared() throws {
        let context = try makeContext()
        let creatorID = UUID()
        context.insert(AccountLinkFeedback(
            candidateKey: "douyin::rejected",
            creatorID: creatorID
        ))
        let candidate = AccountCandidate(
            platform: .douyin,
            platformUserId: "another_uid",
            displayName: "其他账号",
            confidence: 80,
            reason: "测试"
        )

        XCTAssertTrue(AccountLinkingService.isSuppressed(
            candidate: candidate,
            creatorID: creatorID,
            in: context
        ))
        XCTAssertFalse(AccountLinkingService.isSuppressed(
            candidate: candidate,
            creatorID: UUID(),
            in: context
        ))

        XCTAssertEqual(AccountLinkingService.clearAllFeedback(in: context), 1)
        XCTAssertFalse(AccountLinkingService.isSuppressed(
            candidate: candidate,
            creatorID: creatorID,
            in: context
        ))
    }

    func testBackupDoesNotOverwriteNewerLocalNote() throws {
        let context = try makeContext()
        let creatorID = UUID()
        let now = Date()
        let formatter = ISO8601DateFormatter()

        let creator = Creator(name: "张三", note: "本地新备注")
        creator.id = creatorID
        creator.createdAt = now.addingTimeInterval(-3600)
        creator.updatedAt = now.addingTimeInterval(3600)
        context.insert(creator)
        try context.save()

        let backup: [String: Any] = [
            "version": 3,
            "exportedAt": formatter.string(from: now),
            "items": NSNull(),
            "creators": [[
                "id": creatorID.uuidString,
                "name": "张三",
                "note": "备份旧备注",
                "aliases": [],
                "avatarPHash": NSNull(),
                "accountIDs": [],
                "itemIDs": [],
                "createdAt": formatter.string(from: now.addingTimeInterval(-7200)),
                "updatedAt": formatter.string(from: now)
            ]],
            "accounts": [],
            "pendingCandidates": [],
            "feedbacks": []
        ]
        let data = try JSONSerialization.data(withJSONObject: backup)
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("creator-note-\(UUID().uuidString).json")
        try data.write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }

        try LibraryBackup.restore(from: url, in: context)

        XCTAssertEqual(creator.note, "本地新备注")
    }

    func testDetectKindRecognizesProfileAndMediaLinks() {
        let profileText = "看看这个主页 https://space.bilibili.com/123456"
        let profile = LinkIngestService.detectKind(in: profileText)
        XCTAssertEqual(profile?.isProfile, true)
        XCTAssertEqual(profile?.source, .bilibili)

        let media = LinkIngestService.detectKind(
            in: "https://www.douyin.com/video/7123456789012345678"
        )
        XCTAssertEqual(media?.isProfile, false)
        XCTAssertEqual(media?.source, .douyin)
    }

    func testDetectKindRecognizesCreatorHomepagesForAllPlatforms() {
        let profiles: [(String, MediaSource)] = [
            ("https://www.douyin.com/user/MS4wLjABAAAA_demo", .douyin),
            ("https://www.kuaishou.com/profile/3xTestUser123", .kuaishou),
            ("https://www.xiaohongshu.com/user/profile/5f1234567890abcdef", .xiaohongshu),
            ("https://space.bilibili.com/123456", .bilibili),
            ("https://channels.weixin.qq.com/finder-preview/v2_abc123XYZ", .wechatChannels)
        ]
        for (urlString, source) in profiles {
            let kind = LinkIngestService.detectKind(in: "主页：\(urlString)")
            XCTAssertEqual(kind?.isProfile, true, urlString)
            XCTAssertEqual(kind?.source, source, urlString)
        }
    }

    func testMediaParserRejectsDouyinProfilePath() {
        let profileURL = URL(string: "https://www.douyin.com/user/MS4wLjABAAAA_demo")!
        XCTAssertNil(ParserRegistry.parser(for: profileURL))
        XCTAssertNotNil(ProfileParserRegistry.parser(for: profileURL))

        let videoURL = URL(string: "https://www.douyin.com/video/7123456789012345678")!
        XCTAssertNotNil(ParserRegistry.parser(for: videoURL))
    }

    func testDetectKindKeepsMediaLinksAsMedia() {
        let mediaLinks = [
            "https://www.douyin.com/video/7123456789012345678",
            "https://www.bilibili.com/video/BV1xx411c7mD",
            "https://www.xiaohongshu.com/explore/65abc123"
        ]
        for link in mediaLinks {
            let kind = LinkIngestService.detectKind(in: link)
            XCTAssertEqual(kind?.isProfile, false, link)
        }
    }

    func testWechatChannelsCanonicalProfileURLIsSupported() {
        guard let url = ProfileURLBuilder.canonicalURL(for: .wechatChannels, userID: "v2_abc123XYZ") else {
            XCTFail("未生成视频号主页链接")
            return
        }
        XCTAssertNotNil(ProfileParserRegistry.parser(for: url))
        XCTAssertTrue(ProfileURLBuilder.isAllowed(url, for: .wechatChannels))
    }

    func testAvatarHashGrayscaleDoesNotOverflow() {
        XCTAssertEqual(FollowSimilarity.grayscaleByte(255, 255, 255), 255)
        XCTAssertEqual(FollowSimilarity.grayscaleByte(0, 0, 0), 0)
        XCTAssertEqual(FollowSimilarity.grayscaleByte(255, 0, 0), 76)
    }

    func testCreatorUsesAccountAvatarAndSelectedCover() throws {
        let context = try makeContext()
        let creator = Creator(name: "张三")
        context.insert(creator)
        let account = FollowedAccount(
            platform: .douyin,
            platformUserId: "avatar_uid",
            displayName: "张三",
            avatarURLString: "https://cdn.example.com/avatar.jpg",
            creator: creator
        )
        context.insert(account)
        let item = makeItem(context: context)
        CreatorRepository.link(item: item, to: creator, source: "manual", in: context)
        creator.coverItemID = item.id
        try context.save()

        XCTAssertEqual(creator.preferredAvatarURLString, "https://cdn.example.com/avatar.jpg")
        XCTAssertEqual(creator.selectedCoverItem?.id, item.id)
    }

    func testProfileParserReadsXiaohongshuAvatar() throws {
        guard let parser = ProfileParserRegistry.parser(
            for: URL(string: "https://www.xiaohongshu.com/user/profile/5f1234567890abcdef")!
        ) else {
            XCTFail("未找到小红书主页解析器")
            return
        }
        let html = #"""
        <html><body>{"nickname":"小红书用户","avatar":"https:\/\/sns-avatar-qc.xhscdn.com\/avatar\/abc.jpg"}</body></html>
        """#
        let profile = try parser.parse(
            url: URL(string: "https://www.xiaohongshu.com/user/profile/5f1234567890abcdef")!,
            html: html,
            capturedJSON: []
        )
        XCTAssertEqual(profile.avatarURLString, "https://sns-avatar-qc.xhscdn.com/avatar/abc.jpg")
    }

    func testUpsertAccountUpdatesAvatarOnRefresh() throws {
        let context = try makeContext()
        let account = FollowedAccount(
            platform: .xiaohongshu,
            platformUserId: "xhs_uid",
            displayName: "旧昵称"
        )
        context.insert(account)

        let candidate = AccountCandidate(
            platform: .xiaohongshu,
            platformUserId: "xhs_uid",
            displayName: "新昵称",
            avatarURLString: "https://sns-avatar-qc.xhscdn.com/avatar/new.jpg",
            confidence: 100,
            reason: "主页解析",
            source: "profile"
        )
        _ = CreatorRepository.upsertAccount(from: candidate, in: context, source: .profile)
        try context.save()

        XCTAssertEqual(account.displayName, "新昵称")
        XCTAssertEqual(account.avatarURLString, "https://sns-avatar-qc.xhscdn.com/avatar/new.jpg")
    }

    func testBackupRestoresCreatorCoverItemID() throws {
        let context = try makeContext()
        let creatorID = UUID()
        let coverItemID = UUID()
        let creator = Creator(name: "张三")
        creator.id = creatorID
        creator.createdAt = Date().addingTimeInterval(-3600)
        creator.updatedAt = Date().addingTimeInterval(-3600)
        context.insert(creator)
        try context.save()

        let backup: [String: Any] = [
            "version": 3,
            "exportedAt": ISO8601DateFormatter().string(from: Date()),
            "items": NSNull(),
            "creators": [[
                "id": creatorID.uuidString,
                "name": "张三",
                "note": NSNull(),
                "aliases": [],
                "avatarPHash": NSNull(),
                "coverItemID": coverItemID.uuidString,
                "accountIDs": [],
                "itemIDs": [],
                "createdAt": ISO8601DateFormatter().string(from: Date().addingTimeInterval(-7200)),
                "updatedAt": ISO8601DateFormatter().string(from: Date())
            ]],
            "accounts": [],
            "pendingCandidates": [],
            "feedbacks": []
        ]
        let data = try JSONSerialization.data(withJSONObject: backup)
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("creator-cover-\(UUID().uuidString).json")
        try data.write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }

        try LibraryBackup.restore(from: url, in: context)

        XCTAssertEqual(creator.coverItemID, coverItemID)
    }
}
