import Foundation
import CryptoKit
import SwiftData

enum MediaConflictPolicy: String, Codable, CaseIterable, Identifiable {
    case keepLocal
    case overwrite

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .keepLocal: return "保留本机文件"
        case .overwrite: return "用归档文件覆盖"
        }
    }
}

struct LibraryRestoreOptions {
    var includeItems: Bool = true
    var includeCreators: Bool = true
    var includeAccounts: Bool = true
    var includeCandidates: Bool = true
    var includeFeedbacks: Bool = true
    var mediaConflictPolicy: MediaConflictPolicy = .keepLocal

    static let `default` = LibraryRestoreOptions()
}

private struct LibraryArchiveManifest: Codable {
    let version: Int
    let exportedAt: Date
    let appVersion: String
    let deviceName: String
    let counts: [String: Int]
    let files: [LibraryArchiveManifestFile]
}

private struct LibraryArchiveManifestFile: Codable {
    let path: String
    let size: Int
    let sha256: String
}

extension LibraryBackup {
    static let archiveExtension = "shortsarchive"

    static func exportArchive(in context: ModelContext) throws -> URL {
        let items = (try? context.fetch(FetchDescriptor<LibraryItem>())) ?? []
        let followAccounts = (try? context.fetch(FetchDescriptor<FollowedAccount>())) ?? []
        let creators = (try? context.fetch(FetchDescriptor<Creator>())) ?? []
        let candidates = (try? context.fetch(FetchDescriptor<PendingAccountCandidate>())) ?? []
        let feedbacks = (try? context.fetch(FetchDescriptor<AccountLinkFeedback>())) ?? []

        let backup = LibraryBackupFile(
            version: 4,
            exportedAt: Date(),
            creators: creators.map { creator in
                LibraryBackupCreator(
                    id: creator.id,
                    name: creator.name,
                    note: creator.note,
                    aliases: creator.aliases,
                    avatarPHash: creator.avatarPHash,
                    coverItemID: creator.coverItemID,
                    accountIDs: creator.accounts.map(\.id),
                    itemIDs: creator.items.map(\.id),
                    createdAt: creator.createdAt,
                    updatedAt: creator.updatedAt
                )
            },
            accounts: followAccounts.map { account in
                LibraryBackupAccount(
                    id: account.id,
                    platform: account.platform,
                    platformUserId: account.platformUserId,
                    secUserId: account.secUserId,
                    displayName: account.displayName,
                    remark: account.remark,
                    bio: account.bio,
                    groupName: account.groupName,
                    avatarURLString: account.avatarURLString,
                    avatarPHash: account.avatarPHash,
                    profileURLString: account.profileURLString,
                    uniqueID: account.uniqueID,
                    lastCheckedAt: account.lastCheckedAt,
                    creatorID: account.creator?.id,
                    source: account.source,
                    syncedAt: account.syncedAt,
                    createdAt: account.createdAt
                )
            },
            items: items.map(archiveItem),
            pendingCandidates: candidates.map {
                LibraryBackupCandidate(
                    id: $0.id,
                    platform: $0.platform,
                    platformUserId: $0.platformUserId,
                    secUserId: $0.secUserId,
                    uniqueID: $0.uniqueID,
                    displayName: $0.displayName,
                    remark: $0.remark,
                    profileURLString: $0.profileURLString,
                    avatarURLString: $0.avatarURLString,
                    confidence: $0.confidence,
                    reason: $0.reason,
                    source: $0.source,
                    itemID: $0.itemID,
                    status: $0.status,
                    createdAt: $0.createdAt
                )
            },
            feedbacks: feedbacks.filter(\.isActive).map {
                LibraryBackupFeedback(
                    id: $0.id,
                    itemID: $0.itemID,
                    candidateKey: $0.candidateKey,
                    creatorID: $0.creatorID,
                    reason: $0.reason,
                    createdAt: $0.createdAt,
                    expiresAt: $0.expiresAt
                )
            }
        )

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        let libraryData = try encoder.encode(backup)

        var entries: [ZIPEntry] = [ZIPEntry(path: "library.json", data: libraryData)]
        var manifestFiles: [LibraryArchiveManifestFile] = [
            LibraryArchiveManifestFile(
                path: "library.json",
                size: libraryData.count,
                sha256: sha256(libraryData)
            )
        ]

        var mediaPaths: Set<String> = []
        for item in items {
            for file in item.files where file.existsOnDisk {
                if let safe = safeRelativePath(file.relativePath) { mediaPaths.insert(safe) }
            }
        }
        for relativePath in mediaPaths.sorted() {
            let source = AppPaths.root.appendingPathComponent(relativePath)
            guard let data = try? Data(contentsOf: source) else { continue }
            let archivePath = "media/\(relativePath)"
            entries.append(ZIPEntry(path: archivePath, data: data))
            manifestFiles.append(LibraryArchiveManifestFile(
                path: archivePath,
                size: data.count,
                sha256: sha256(data)
            ))
        }

        let manifest = LibraryArchiveManifest(
            version: 1,
            exportedAt: backup.exportedAt,
            appVersion: Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "unknown",
            deviceName: ProcessInfo.processInfo.hostName,
            counts: [
                "items": items.count,
                "files": mediaPaths.count,
                "creators": creators.count,
                "accounts": followAccounts.count,
                "candidates": candidates.count,
                "feedbacks": feedbacks.count
            ],
            files: manifestFiles
        )
        let manifestData = try encoder.encode(manifest)
        entries.insert(ZIPEntry(path: "manifest.json", data: manifestData), at: 1)

        let formatter = DateFormatter()
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        let filename = "shortslibrary-\(formatter.string(from: backup.exportedAt)).\(archiveExtension)"
        let url = AppPaths.root.appendingPathComponent(filename)
        try ZIPArchive.write(entries, to: url)
        return url
    }

    static func restore(from url: URL, in context: ModelContext) throws -> Int {
        try restore(from: url, options: .default, in: context)
    }

    static func restore(
        from url: URL,
        options: LibraryRestoreOptions,
        in context: ModelContext
    ) throws -> Int {
        let data = try Data(contentsOf: url)
        let isArchive = data.count >= 4 && data[0] == 0x50 && data[1] == 0x4B
            && (data[2] == 0x03 || data[2] == 0x05)

        if isArchive {
            return try restoreArchive(from: url, options: options, in: context)
        }

        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let backup = try decoder.decode(LibraryBackupFile.self, from: data)
        guard backup.version <= 4 else {
            throw AppError.fileSystem("不支持的备份版本 \(backup.version)")
        }
        if backup.version >= 4 {
            return try restoreDecoded(backup, options: options, mediaRoot: nil, in: context)
        }
        return try restorePlainJSON(from: url, in: context)
    }

    private static func restoreArchive(
        from url: URL,
        options: LibraryRestoreOptions,
        in context: ModelContext
    ) throws -> Int {
        let entries = try ZIPArchive.read(from: url)
        guard let manifestData = entries["manifest.json"],
              let libraryData = entries["library.json"] else {
            throw AppError.fileSystem("归档缺少 manifest.json 或 library.json")
        }

        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let manifest = try decoder.decode(LibraryArchiveManifest.self, from: manifestData)
        guard manifest.version == 1 else {
            throw AppError.fileSystem("不支持的归档版本 \(manifest.version)")
        }
        for file in manifest.files {
            guard let entryData = entries[file.path],
                  entryData.count == file.size,
                  sha256(entryData) == file.sha256 else {
                throw AppError.fileSystem("归档校验失败：\(file.path)")
            }
        }

        let backup = try decoder.decode(LibraryBackupFile.self, from: libraryData)
        guard backup.version <= 4 else {
            throw AppError.fileSystem("不支持的备份版本 \(backup.version)")
        }

        let tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("shortslibrary-restore-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempRoot) }
        try FileManager.default.createDirectory(at: tempRoot, withIntermediateDirectories: true)

        let mediaPrefix = "media/"
        for (path, data) in entries where path.hasPrefix(mediaPrefix) {
            let relative = String(path.dropFirst(mediaPrefix.count))
            guard let safe = safeRelativePath(relative) else { continue }
            let destination = tempRoot.appendingPathComponent(safe)
            try? FileManager.default.createDirectory(
                at: destination.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            try data.write(to: destination, options: .atomic)
        }

        return try restoreDecoded(backup, options: options, mediaRoot: tempRoot, in: context)
    }

    private static func restoreDecoded(
        _ backup: LibraryBackupFile,
        options: LibraryRestoreOptions,
        mediaRoot: URL?,
        in context: ModelContext
    ) throws -> Int {
        let wantsCreatorData = options.includeCreators || options.includeAccounts
            || options.includeCandidates || options.includeFeedbacks
        var count = 0

        if wantsCreatorData {
            var legacy = backup
            legacy.version = 3
            legacy.items = nil
            if !options.includeCreators { legacy.creators = nil }
            if !options.includeAccounts { legacy.accounts = nil }
            if !options.includeCandidates { legacy.pendingCandidates = nil }
            if !options.includeFeedbacks { legacy.feedbacks = nil }

            let encoder = JSONEncoder()
            encoder.dateEncodingStrategy = .iso8601
            let data = try encoder.encode(legacy)
            let tempURL = FileManager.default.temporaryDirectory
                .appendingPathComponent("shortslibrary-legacy-\(UUID().uuidString).json")
            try data.write(to: tempURL, options: .atomic)
            defer { try? FileManager.default.removeItem(at: tempURL) }
            count += try LibraryBackup.restorePlainJSON(from: tempURL, in: context)
        }

        if options.includeItems {
            count += try restoreItems(
                backup.items ?? [],
                mediaRoot: mediaRoot,
                policy: options.mediaConflictPolicy,
                in: context
            )
        }
        return count
    }

    private static func restoreItems(
        _ savedItems: [LibraryBackupItem],
        mediaRoot: URL?,
        policy: MediaConflictPolicy,
        in context: ModelContext
    ) throws -> Int {
        var restored = 0

        for saved in savedItems {
            guard let source = MediaSource(rawValue: saved.source),
                  let kind = MediaKind(rawValue: saved.kind) else { continue }
            let sourceValue = source.rawValue
            let sourceID = saved.sourceId
            var descriptor = FetchDescriptor<LibraryItem>(predicate: #Predicate<LibraryItem> { item in
                item.source == sourceValue && item.sourceId == sourceID
            })
            descriptor.fetchLimit = 1

            let item: LibraryItem
            if let existing = try? context.fetch(descriptor).first {
                item = existing
            } else {
                let pageURL = URL(string: saved.pageURLString)
                    ?? URL(string: "https://example.invalid/")!
                item = LibraryItem(
                    source: source,
                    sourceId: sourceID,
                    kind: kind,
                    title: saved.title,
                    author: saved.author,
                    caption: saved.caption,
                    pageURL: pageURL
                )
                item.id = saved.id
                context.insert(item)
            }

            let isNewer = saved.updatedAt >= item.updatedAt
            if isNewer || item.title.isEmpty { item.title = saved.title }
            if isNewer || item.author == nil { item.author = saved.author }
            if isNewer || item.caption == nil { item.caption = saved.caption }
            if isNewer { item.kind = saved.kind }
            if isNewer || item.pageURLString.isEmpty { item.pageURLString = saved.pageURLString }
            if isNewer || item.createdAt == .distantPast { item.createdAt = saved.createdAt }
            if isNewer { item.updatedAt = saved.updatedAt }
            if isNewer || !item.isFavorite { item.isFavorite = saved.isFavorite }
            if isNewer || !item.isTrashed { item.isTrashed = saved.isTrashed }
            if isNewer || item.trashedAt == nil { item.trashedAt = saved.trashedAt }
            if isNewer || item.duration == nil { item.duration = saved.duration }
            if isNewer || item.resolution == nil { item.resolution = saved.resolution }
            if isNewer || item.byteSize == nil { item.byteSize = saved.byteSize }
            if isNewer || item.sourceVideoURLString == nil {
                item.sourceVideoURLString = saved.sourceVideoURLString
            }
            if isNewer || item.sourceVideoFallbackURLStrings.isEmpty {
                item.sourceVideoFallbackURLStrings = saved.sourceVideoFallbackURLStrings ?? []
            }
            if isNewer || item.sourceAudioURLString == nil {
                item.sourceAudioURLString = saved.sourceAudioURLString
            }
            if isNewer || item.sourceCoverURLString == nil {
                item.sourceCoverURLString = saved.sourceCoverURLString
            }
            if isNewer || item.sourceImageURLStrings.isEmpty {
                item.sourceImageURLStrings = saved.sourceImageURLStrings
            }
            if isNewer || item.sourceLivePhotoVideoURLStrings.isEmpty {
                item.sourceLivePhotoVideoURLStrings = saved.sourceLivePhotoVideoURLStrings ?? []
            }
            if isNewer { item.downloadFailed = saved.downloadFailed }
            if isNewer || item.lastDownloadError == nil { item.lastDownloadError = saved.lastDownloadError }
            if isNewer { item.needsAudioMux = saved.needsAudioMux ?? false }
            if isNewer || item.aiSummary.isEmpty { item.aiSummary = saved.aiSummary ?? "" }
            if isNewer || item.aiHighlights.isEmpty { item.aiHighlights = saved.aiHighlights ?? [] }
            if isNewer || item.aiTags.isEmpty { item.aiTags = saved.aiTags ?? [] }
            if isNewer || item.aiContentType == nil { item.aiContentType = saved.aiContentType }
            if isNewer || item.aiTone == nil { item.aiTone = saved.aiTone }
            if isNewer || item.aiTranscript == nil { item.aiTranscript = saved.aiTranscript }
            if isNewer || item.aiProviderID == nil { item.aiProviderID = saved.aiProviderID }
            if isNewer || item.aiModel == nil { item.aiModel = saved.aiModel }
            if isNewer || item.aiStatus == "idle" { item.aiStatus = saved.aiStatus ?? "idle" }
            if isNewer || item.aiError == nil { item.aiError = saved.aiError }
            if isNewer || item.aiUpdatedAt == nil { item.aiUpdatedAt = saved.aiUpdatedAt }
            if isNewer || item.visualPHash == nil { item.visualPHash = saved.visualPHash }
            if isNewer || item.contentFingerprint == nil { item.contentFingerprint = saved.contentFingerprint }
            if isNewer || item.duplicateGroupID == nil { item.duplicateGroupID = saved.duplicateGroupID }
            if isNewer || item.authorAccountID == nil { item.authorAccountID = saved.authorAccountID }
            if isNewer || item.authorMatchConfidence == nil {
                item.authorMatchConfidence = saved.authorMatchConfidence
            }
            if isNewer || item.authorMatchSource == nil { item.authorMatchSource = saved.authorMatchSource }

            if let creatorID = saved.creatorID,
               let creator = try? context.fetch(FetchDescriptor<Creator>(
                   predicate: #Predicate { $0.id == creatorID }
               )).first {
                item.creator = creator
            }

            for savedFile in saved.files {
                guard let relativePath = safeRelativePath(savedFile.relativePath) else { continue }
                if !item.files.contains(where: { $0.relativePath == relativePath }) {
                    let file = MediaFile(
                        relativePath: relativePath,
                        role: FileRole(rawValue: savedFile.role) ?? .image,
                        mimeType: savedFile.mimeType,
                        width: savedFile.width,
                        height: savedFile.height,
                        orderIndex: savedFile.orderIndex,
                        isAnimated: savedFile.isAnimated ?? false,
                        isLongImageSplit: savedFile.isLongImageSplit ?? false,
                        segmentIndex: savedFile.segmentIndex,
                        segmentCount: savedFile.segmentCount
                    )
                    item.files.append(file)
                    context.insert(file)
                }
                copyArchivedMedia(
                    relativePath: relativePath,
                    from: mediaRoot,
                    policy: policy
                )
            }
            restored += 1
        }

        try context.save()
        return restored
    }

    private static func copyArchivedMedia(
        relativePath: String,
        from mediaRoot: URL?,
        policy: MediaConflictPolicy
    ) {
        guard let mediaRoot else { return }
        let source = mediaRoot.appendingPathComponent(relativePath)
        guard FileManager.default.fileExists(atPath: source.path) else { return }
        let destination = AppPaths.root.appendingPathComponent(relativePath)
        let exists = FileManager.default.fileExists(atPath: destination.path)
        if exists && policy == .keepLocal { return }
        try? FileManager.default.createDirectory(
            at: destination.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        try? FileManager.default.removeItem(at: destination)
        try? FileManager.default.copyItem(at: source, to: destination)
    }

    private static func archiveItem(_ item: LibraryItem) -> LibraryBackupItem {
        LibraryBackupItem(
            id: item.id,
            source: item.source,
            sourceId: item.sourceId,
            kind: item.kind,
            title: item.title,
            author: item.author,
            caption: item.caption,
            pageURLString: item.pageURLString,
            createdAt: item.createdAt,
            updatedAt: item.updatedAt,
            isFavorite: item.isFavorite,
            isTrashed: item.isTrashed,
            trashedAt: item.trashedAt,
            duration: item.duration,
            resolution: item.resolution,
            byteSize: item.byteSize,
            sourceVideoURLString: item.sourceVideoURLString,
            sourceVideoFallbackURLStrings: item.sourceVideoFallbackURLStrings,
            sourceAudioURLString: item.sourceAudioURLString,
            sourceCoverURLString: item.sourceCoverURLString,
            sourceImageURLStrings: item.sourceImageURLStrings,
            sourceLivePhotoVideoURLStrings: item.sourceLivePhotoVideoURLStrings,
            downloadFailed: item.downloadFailed,
            lastDownloadError: item.lastDownloadError,
            needsAudioMux: item.needsAudioMux,
            aiSummary: item.aiSummary,
            aiHighlights: item.aiHighlights,
            aiTags: item.aiTags,
            aiContentType: item.aiContentType,
            aiTone: item.aiTone,
            aiTranscript: item.aiTranscript,
            aiProviderID: item.aiProviderID,
            aiModel: item.aiModel,
            aiStatus: item.aiStatus,
            aiError: item.aiError,
            aiUpdatedAt: item.aiUpdatedAt,
            visualPHash: item.visualPHash,
            contentFingerprint: item.contentFingerprint,
            duplicateGroupID: item.duplicateGroupID,
            creatorID: item.creator?.id,
            authorAccountID: item.authorAccountID,
            authorMatchConfidence: item.authorMatchConfidence,
            authorMatchSource: item.authorMatchSource,
            files: item.files.map { file in
                LibraryBackupMediaFile(
                    relativePath: file.relativePath,
                    role: file.role,
                    mimeType: file.mimeType,
                    width: file.width,
                    height: file.height,
                    orderIndex: file.orderIndex,
                    isAnimated: file.isAnimated,
                    isLongImageSplit: file.isLongImageSplit,
                    segmentIndex: file.segmentIndex,
                    segmentCount: file.segmentCount
                )
            }
        )
    }

    private static func sha256(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    private static func safeRelativePath(_ raw: String) -> String? {
        let replaced = raw.replacingOccurrences(of: "\\", with: "/")
        let components = replaced.split(separator: "/", omittingEmptySubsequences: true).map(String.init)
        guard !components.isEmpty, !components.contains("..") else { return nil }
        return components.joined(separator: "/")
    }
}
