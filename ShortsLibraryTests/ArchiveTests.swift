import XCTest
import SwiftData
@testable import ShortsLibrary

final class ArchiveTests: XCTestCase {
    func testZIPArchiveRoundTrip() throws {
        let entries = [
            ZIPEntry(path: "library.json", data: Data("{\"version\":4}".utf8)),
            ZIPEntry(path: "media/items/demo/cover.jpg", data: Data([0x01, 0x02, 0x03]))
        ]
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("zip-\(UUID().uuidString).shortsarchive")
        defer { try? FileManager.default.removeItem(at: url) }

        try ZIPArchive.write(entries, to: url)
        let decoded = try ZIPArchive.read(from: url)
        XCTAssertEqual(decoded["library.json"], entries[0].data)
        XCTAssertEqual(decoded["media/items/demo/cover.jpg"], entries[1].data)
        XCTAssertEqual(ZIPArchive.crc32(entries[1].data), ZIPArchive.crc32(decoded["media/items/demo/cover.jpg"]!))
    }

    func testArchiveRoundTripRestoresItemsAndMedia() throws {
        let context = try makeContext()
        let sourceID = "archive-\(UUID().uuidString)"
        let item = LibraryItem(
            source: .douyin,
            sourceId: sourceID,
            kind: .video,
            title: "归档视频",
            author: "张三",
            caption: "描述",
            pageURL: URL(string: "https://www.douyin.com/video/archive")!
        )
        item.aiTags = ["测试"]
        context.insert(item)

        let relativePath = AppPaths.relativePath(
            source: "douyin",
            sourceId: sourceID,
            filename: "cover.jpg"
        )
        let mediaURL = AppPaths.root.appendingPathComponent(relativePath)
        let mediaData = Data("cover-bytes".utf8)
        try mediaData.write(to: mediaURL, options: .atomic)
        defer { try? FileManager.default.removeItem(at: mediaURL) }

        let file = MediaFile(
            relativePath: relativePath,
            role: .cover,
            mimeType: "image/jpeg"
        )
        item.files.append(file)
        context.insert(file)
        try context.save()

        let archiveURL = try LibraryBackup.exportArchive(in: context)
        defer { try? FileManager.default.removeItem(at: archiveURL) }

        let restoredContext = try makeContext()
        try FileManager.default.removeItem(at: mediaURL)

        let count = try LibraryBackup.restore(from: archiveURL, in: restoredContext)
        XCTAssertGreaterThan(count, 0)

        let items = try restoredContext.fetch(FetchDescriptor<LibraryItem>())
        XCTAssertEqual(items.count, 1)
        XCTAssertEqual(items.first?.title, "归档视频")
        XCTAssertEqual(items.first?.aiTags, ["测试"])
        XCTAssertEqual(items.first?.files.count, 1)
        XCTAssertEqual(try Data(contentsOf: mediaURL), mediaData)
    }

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
}
