import Foundation
import SwiftData

enum IngestOutcome {
    case created(LibraryItem, [UUID])
    case existing(LibraryItem, [UUID])

    var item: LibraryItem {
        switch self {
        case .created(let item, _), .existing(let item, _): return item
        }
    }

    var pendingCandidateIDs: [UUID] {
        switch self {
        case .created(_, let ids), .existing(_, let ids): return ids
        }
    }

    var isNew: Bool {
        if case .created = self { return true }
        return false
    }

    var message: String {
        switch self {
        case .created:
            return "解析成功，任务已进入下载队列"
        case .existing(let item, _):
            return "「\(item.title)」已在资源库，元数据已更新"
        }
    }
}

enum DetectedLinkKind {
    case media(source: MediaSource)
    case profile(source: MediaSource)

    var source: MediaSource {
        switch self {
        case .media(let source), .profile(let source): return source
        }
    }

    var isProfile: Bool {
        if case .profile = self { return true }
        return false
    }

    var displayName: String {
        switch self {
        case .media(let source): return source.displayName
        case .profile(let source): return "\(source.displayName)创作者主页"
        }
    }
}

@MainActor
enum LinkIngestService {
    private static var inFlight: [String: Task<IngestOutcome, Error>] = [:]

    static func detectPlatform(in text: String) -> String? {
        detectKind(in: text)?.displayName
    }

    static func detectKind(in text: String) -> DetectedLinkKind? {
        guard let url = LinkExtractor.firstURL(in: text) else { return nil }
        return detectKind(url: url)
    }

    static func clearFailureCache(for url: URL) async {
        let loggedIn = await LoginSessionManager.shared.isLoggedIn(for: url)
        ParseCache.clear(for: url, loggedIn: loggedIn)
    }

    static func detectKind(url: URL) -> DetectedLinkKind? {
        if let parser = ProfileParserRegistry.parser(for: url) {
            return .profile(source: parser.source)
        }
        if let parser = ParserRegistry.parser(for: url) {
            return .media(source: parser.source)
        }
        return nil
    }

    @discardableResult
    static func ingest(
        text: String,
        modelContext: ModelContext,
        onStage: ((String) -> Void)? = nil
    ) async throws -> IngestOutcome {
        onStage?("正在识别链接…")
        guard let url = LinkExtractor.firstURL(in: text) else {
            throw AppError.invalidLink
        }
        return try await ingest(url: url, modelContext: modelContext, onStage: onStage)
    }

    @discardableResult
    static func ingest(
        url: URL,
        modelContext: ModelContext,
        onStage: ((String) -> Void)? = nil
    ) async throws -> IngestOutcome {
        onStage?("正在解析链接…")
        let key = url.absoluteString
        if let task = inFlight[key] {
            return try await task.value
        }
        let task = Task {
            try await ingestUncached(url: url, modelContext: modelContext, onStage: onStage)
        }
        inFlight[key] = task
        defer { inFlight[key] = nil }
        return try await task.value
    }

    private static func ingestUncached(
        url: URL,
        modelContext: ModelContext,
        onStage: ((String) -> Void)?
    ) async throws -> IngestOutcome {
        guard let parser = ParserRegistry.parser(for: url) else {
            throw AppError.unsupportedPlatform(url.host() ?? "未知")
        }
        if ProfileParserRegistry.parser(for: url) != nil {
            throw AppError.parsingFailed("这是创作者主页链接，请使用主页解析")
        }
        onStage?("已识别 \(parser.source.displayName) 链接，正在准备解析…")

        let loggedIn = await LoginSessionManager.shared.isLoggedIn(for: url)
        let parsed: ParsedMedia
        if let cached = ParseCache.parsed(for: url, loggedIn: loggedIn) {
            parsed = cached
        } else if ParseCache.hasRecentFailure(for: url, loggedIn: loggedIn) {
            throw AppError.platformChanged(parser.source.displayName)
        } else {
            onStage?("正在读取页面信息…")
            do {
                parsed = try await parser.parse(url: url)
                ParseCache.store(parsed, for: url, loggedIn: loggedIn)
                ParserHealthStore.record(platform: parser.source, succeeded: true)
            } catch {
                ParseCache.markFailure(for: url, loggedIn: loggedIn)
                ParserHealthStore.record(platform: parser.source, succeeded: false, error: error)
                throw error
            }
        }
        onStage?("正在保存资料并匹配作者…")
        let existed = LibraryRepository.shared.existingItem(
            source: parsed.source,
            sourceId: parsed.sourceId,
            in: modelContext,
            includeTrashed: true
        ) != nil
        let item = try LibraryRepository.shared.makeItem(from: parsed, in: modelContext)
        item.updatedAt = Date()
        try? modelContext.save()

        AccountLinkingService.autoLink(item: item, parsed: parsed, in: modelContext)
        let pendingIDs = AccountLinkingService.pending(for: item.id, in: modelContext).map(\.id)

        onStage?("正在加入下载队列…")
        MediaRetryService.enqueueRetry(item: item, in: modelContext)
        return existed ? .existing(item, pendingIDs) : .created(item, pendingIDs)
    }

    static func redownload(item: LibraryItem, in modelContext: ModelContext) {
        for file in item.files {
            if file.existsOnDisk {
                ThumbnailCache.invalidate(for: file.fileURL)
                VideoThumbnailCache.invalidate(for: file.fileURL)
                try? FileManager.default.removeItem(at: file.fileURL)
            }
            modelContext.delete(file)
        }
        item.files = []
        item.duration = nil
        item.resolution = nil
        item.byteSize = nil
        item.needsAudioMux = item.sourceAudioURLString != nil
        try? modelContext.save()
        MediaRetryService.enqueueRetry(item: item, in: modelContext)
    }
}
