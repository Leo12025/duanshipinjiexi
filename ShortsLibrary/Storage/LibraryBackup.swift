import Foundation
import SwiftData

@MainActor
enum LibraryBackup {
    static func export(in context: ModelContext) throws -> URL {
        let descriptor = FetchDescriptor<LibraryItem>(sortBy: [SortDescriptor(\.createdAt)])
        let items = (try? context.fetch(descriptor)) ?? []
        let followAccounts = (try? context.fetch(FetchDescriptor<FollowedAccount>())) ?? []
        let creators = (try? context.fetch(FetchDescriptor<Creator>())) ?? []
        let candidates = (try? context.fetch(FetchDescriptor<PendingAccountCandidate>())) ?? []
        let feedbacks = (try? context.fetch(FetchDescriptor<AccountLinkFeedback>())) ?? []

        let backup = LibraryBackupFile(
            version: 2,
            exportedAt: Date(),
            creators: creators.map { creator in
                LibraryBackupCreator(
                    id: creator.id,
                    name: creator.name,
                    note: creator.note,
                    aliases: creator.aliases,
                    avatarPHash: creator.avatarPHash,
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
            items: items.map { item in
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
            },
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
            feedbacks: feedbacks.filter { $0.isActive }.map {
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
        let data = try encoder.encode(backup)

        let formatter = DateFormatter()
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        let filename = "library-\(formatter.string(from: Date())).json"
        let url = AppPaths.root.appendingPathComponent(filename)
        try data.write(to: url, options: .atomic)
        return url
    }

    @discardableResult
    static func restore(from url: URL, in context: ModelContext) throws -> Int {
        let data = try Data(contentsOf: url)
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let backup = try decoder.decode(LibraryBackupFile.self, from: data)
        guard backup.version <= 2 else {
            throw AppError.fileSystem("不支持的备份版本 \(backup.version)")
        }

        var creatorsByID: [UUID: Creator] = [:]
        for saved in backup.creators ?? [] {
            let savedID = saved.id
            let creator: Creator
            if let existing = (try? context.fetch(FetchDescriptor<Creator>(
                predicate: #Predicate { $0.id == savedID }
            )))?.first {
                creator = existing
            } else {
                creator = Creator(name: saved.name, note: saved.note)
                creator.id = saved.id
                context.insert(creator)
            }
            creator.name = saved.name
            creator.note = saved.note
            creator.aliases = saved.aliases
            creator.avatarPHash = saved.avatarPHash
            creator.createdAt = saved.createdAt
            creator.updatedAt = saved.updatedAt
            creatorsByID[saved.id] = creator
        }
        var restoredCreators = creatorsByID.count

        let allItems = (try? context.fetch(FetchDescriptor<LibraryItem>())) ?? []
        var existingByKey: [String: LibraryItem] = [:]
        for item in allItems {
            existingByKey[key(source: item.source, sourceId: item.sourceId)] = item
        }

        var seenItemKeys: Set<String> = []
        var restoredItems = 0
        for saved in backup.items {
            let itemKey = key(source: saved.source, sourceId: saved.sourceId)
            guard seenItemKeys.insert(itemKey).inserted,
                  let source = MediaSource(rawValue: saved.source),
                  let kind = MediaKind(rawValue: saved.kind) else { continue }

            if let existing = existingByKey[itemKey], existing.updatedAt > saved.updatedAt { continue }

            let item: LibraryItem
            if let existing = existingByKey[itemKey] {
                item = existing
            } else {
                item = LibraryItem(
                    source: source,
                    sourceId: saved.sourceId,
                    kind: kind,
                    title: saved.title,
                    author: saved.author,
                    caption: saved.caption,
                    pageURL: URL(string: saved.pageURLString) ?? URL(string: "about:blank")!
                )
                item.id = saved.id
                context.insert(item)
            }

            item.kind = kind.rawValue
            item.title = saved.title
            item.author = saved.author
            item.caption = saved.caption
            item.pageURLString = saved.pageURLString
            item.createdAt = saved.createdAt
            item.updatedAt = saved.updatedAt
            item.isFavorite = saved.isFavorite
            item.isTrashed = saved.isTrashed
            item.trashedAt = saved.trashedAt
            item.duration = saved.duration
            item.resolution = saved.resolution
            item.byteSize = saved.byteSize
            item.sourceVideoURLString = saved.sourceVideoURLString
            item.sourceVideoFallbackURLStrings = saved.sourceVideoFallbackURLStrings ?? []
            item.sourceAudioURLString = saved.sourceAudioURLString
            item.sourceCoverURLString = saved.sourceCoverURLString
            item.sourceImageURLStrings = saved.sourceImageURLStrings
            item.sourceLivePhotoVideoURLStrings = saved.sourceLivePhotoVideoURLStrings ?? []
            item.downloadFailed = saved.downloadFailed
            item.lastDownloadError = saved.lastDownloadError
            item.needsAudioMux = saved.needsAudioMux ?? false
            item.aiSummary = saved.aiSummary ?? ""
            item.aiHighlights = saved.aiHighlights ?? []
            item.aiTags = saved.aiTags ?? []
            item.aiContentType = saved.aiContentType
            item.aiTone = saved.aiTone
            item.aiTranscript = saved.aiTranscript
            item.aiProviderID = saved.aiProviderID
            item.aiModel = saved.aiModel
            item.aiStatus = saved.aiStatus ?? "idle"
            item.aiError = saved.aiError
            item.aiUpdatedAt = saved.aiUpdatedAt
            item.authorAccountID = saved.authorAccountID
            item.authorMatchConfidence = saved.authorMatchConfidence
            item.authorMatchSource = saved.authorMatchSource
            item.creator = saved.creatorID.flatMap { creatorsByID[$0] }

            for file in item.files { context.delete(file) }
            item.files = []

            var hasMissingFile = false
            for savedFile in saved.files {
                guard isValidRelativePath(savedFile.relativePath),
                      let role = FileRole(rawValue: savedFile.role) else {
                    hasMissingFile = true
                    continue
                }
                let file = MediaFile(
                    relativePath: savedFile.relativePath,
                    role: role,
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
                if !file.existsOnDisk { hasMissingFile = true }
            }
            if hasMissingFile { item.downloadFailed = true }

            existingByKey[itemKey] = item
            restoredItems += 1
        }

        var restoredAccounts = 0
        let existingAccounts = (try? context.fetch(FetchDescriptor<FollowedAccount>())) ?? []
        var accountsByKey: [String: FollowedAccount] = [:]
        for account in existingAccounts {
            accountsByKey[key(source: account.platform, sourceId: account.platformUserId)] = account
        }
        var seenAccountKeys: Set<String> = []

        for saved in backup.accounts ?? [] {
            let accountKey = key(source: saved.platform, sourceId: saved.platformUserId)
            guard seenAccountKeys.insert(accountKey).inserted,
                  let platform = MediaSource(rawValue: saved.platform),
                  let source = FollowSource(rawValue: saved.source) else { continue }

            let account: FollowedAccount
            if let existing = accountsByKey[accountKey] {
                if existing.syncedAt > saved.syncedAt { continue }
                account = existing
            } else {
                account = FollowedAccount(
                    platform: platform,
                    platformUserId: saved.platformUserId,
                    secUserId: saved.secUserId,
                    displayName: saved.displayName,
                    remark: saved.remark,
                    groupName: saved.groupName,
                    avatarURLString: saved.avatarURLString,
                    profileURLString: saved.profileURLString,
                    uniqueID: saved.uniqueID,
                    lastCheckedAt: saved.lastCheckedAt,
                    source: source
                )
                account.id = saved.id
                context.insert(account)
            }
            account.secUserId = saved.secUserId
            account.displayName = saved.displayName
            account.remark = saved.remark
            account.groupName = saved.groupName
            account.avatarURLString = saved.avatarURLString
            account.avatarPHash = saved.avatarPHash
            account.profileURLString = saved.profileURLString ?? ProfileURLBuilder.canonicalURL(
                for: platform,
                userID: saved.platformUserId,
                uniqueID: saved.uniqueID
            )?.absoluteString
            account.uniqueID = saved.uniqueID
            account.lastCheckedAt = saved.lastCheckedAt
            account.syncedAt = saved.syncedAt
            account.createdAt = saved.createdAt
            account.creator = saved.creatorID.flatMap { creatorsByID[$0] }
            accountsByKey[accountKey] = account
            restoredAccounts += 1
        }

        if (backup.creators ?? []).isEmpty {
            for account in accountsByKey.values where account.creator == nil {
                let creator = Creator(name: account.displayName, note: account.remark)
                context.insert(creator)
                creator.accounts.append(account)
                creatorsByID[creator.id] = creator
                restoredCreators += 1
            }
        }

        var restoredCandidates = 0
        for saved in backup.pendingCandidates ?? [] {
            let savedID = saved.id
            let descriptor = FetchDescriptor<PendingAccountCandidate>(
                predicate: #Predicate { $0.id == savedID }
            )
            let candidate = (try? context.fetch(descriptor))?.first ?? {
                let value = PendingAccountCandidate(
                    platform: MediaSource(rawValue: saved.platform) ?? .douyin,
                    platformUserId: saved.platformUserId,
                    secUserId: saved.secUserId,
                    uniqueID: saved.uniqueID,
                    displayName: saved.displayName,
                    remark: saved.remark,
                    profileURLString: saved.profileURLString,
                    avatarURLString: saved.avatarURLString,
                    confidence: saved.confidence,
                    reason: saved.reason,
                    source: saved.source,
                    itemID: saved.itemID
                )
                value.id = saved.id
                context.insert(value)
                return value
            }()
            candidate.status = saved.status
            candidate.createdAt = saved.createdAt
            restoredCandidates += 1
        }

        var restoredFeedbacks = 0
        for saved in backup.feedbacks ?? [] where saved.expiresAt > Date() {
            let savedID = saved.id
            let descriptor = FetchDescriptor<AccountLinkFeedback>(
                predicate: #Predicate { $0.id == savedID }
            )
            guard (try? context.fetch(descriptor))?.first == nil else { continue }
            let feedback = AccountLinkFeedback(
                itemID: saved.itemID,
                candidateKey: saved.candidateKey,
                creatorID: saved.creatorID,
                reason: saved.reason,
                expiresAt: saved.expiresAt
            )
            feedback.id = saved.id
            feedback.createdAt = saved.createdAt
            context.insert(feedback)
            restoredFeedbacks += 1
        }

        try context.save()
        return restoredItems + restoredAccounts + restoredCreators + restoredCandidates + restoredFeedbacks
    }

    private static func isValidRelativePath(_ path: String) -> Bool {
        guard !path.isEmpty,
              !path.hasPrefix("/"),
              !path.contains(".."),
              !path.contains("\\") else { return false }
        let root = AppPaths.root.standardizedFileURL.path
        let resolved = AppPaths.root.appendingPathComponent(path).standardizedFileURL.path
        return resolved.hasPrefix(root + "/")
    }

    private static func key(source: String, sourceId: String) -> String {
        "\(source)::\(sourceId)"
    }
}

private struct LibraryBackupFile: Codable {
    let version: Int
    let exportedAt: Date
    let creators: [LibraryBackupCreator]?
    let accounts: [LibraryBackupAccount]?
    let items: [LibraryBackupItem]
    let pendingCandidates: [LibraryBackupCandidate]?
    let feedbacks: [LibraryBackupFeedback]?
}

private struct LibraryBackupCreator: Codable {
    let id: UUID
    let name: String
    let note: String?
    let aliases: [String]
    let avatarPHash: String?
    let accountIDs: [UUID]
    let itemIDs: [UUID]
    let createdAt: Date
    let updatedAt: Date
}

private struct LibraryBackupAccount: Codable {
    let id: UUID
    let platform: String
    let platformUserId: String
    let secUserId: String?
    let displayName: String
    let remark: String?
    let groupName: String?
    let avatarURLString: String?
    let avatarPHash: String?
    let profileURLString: String?
    let uniqueID: String?
    let lastCheckedAt: Date?
    let creatorID: UUID?
    let source: String
    let syncedAt: Date
    let createdAt: Date
}

private struct LibraryBackupItem: Codable {
    let id: UUID
    let source: String
    let sourceId: String
    let kind: String
    let title: String
    let author: String?
    let caption: String?
    let pageURLString: String
    let createdAt: Date
    let updatedAt: Date
    let isFavorite: Bool
    let isTrashed: Bool
    let trashedAt: Date?
    let duration: Double?
    let resolution: String?
    let byteSize: Int64?
    let sourceVideoURLString: String?
    let sourceVideoFallbackURLStrings: [String]?
    let sourceAudioURLString: String?
    let sourceCoverURLString: String?
    let sourceImageURLStrings: [String]
    let sourceLivePhotoVideoURLStrings: [String]?
    let downloadFailed: Bool
    let lastDownloadError: String?
    let needsAudioMux: Bool?
    let aiSummary: String?
    let aiHighlights: [String]?
    let aiTags: [String]?
    let aiContentType: String?
    let aiTone: String?
    let aiTranscript: String?
    let aiProviderID: String?
    let aiModel: String?
    let aiStatus: String?
    let aiError: String?
    let aiUpdatedAt: Date?
    let creatorID: UUID?
    let authorAccountID: UUID?
    let authorMatchConfidence: Int?
    let authorMatchSource: String?
    let files: [LibraryBackupMediaFile]
}

private struct LibraryBackupMediaFile: Codable {
    let relativePath: String
    let role: String
    let mimeType: String
    let width: Int?
    let height: Int?
    let orderIndex: Int
    let isAnimated: Bool?
    let isLongImageSplit: Bool?
    let segmentIndex: Int?
    let segmentCount: Int?
}

private struct LibraryBackupCandidate: Codable {
    let id: UUID
    let platform: String
    let platformUserId: String
    let secUserId: String?
    let uniqueID: String?
    let displayName: String
    let remark: String?
    let profileURLString: String?
    let avatarURLString: String?
    let confidence: Int
    let reason: String
    let source: String
    let itemID: UUID?
    let status: String
    let createdAt: Date
}

private struct LibraryBackupFeedback: Codable {
    let id: UUID
    let itemID: UUID?
    let candidateKey: String
    let creatorID: UUID?
    let reason: String
    let createdAt: Date
    let expiresAt: Date
}
