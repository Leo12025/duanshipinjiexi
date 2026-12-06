import Foundation
import SwiftData

@MainActor
enum LibraryBackup {
    static func export(in context: ModelContext) throws -> URL {
        let followAccounts = (try? context.fetch(FetchDescriptor<FollowedAccount>())) ?? []
        let creators = (try? context.fetch(FetchDescriptor<Creator>())) ?? []
        let candidates = (try? context.fetch(FetchDescriptor<PendingAccountCandidate>())) ?? []
        let feedbacks = (try? context.fetch(FetchDescriptor<AccountLinkFeedback>())) ?? []

        let backup = LibraryBackupFile(
            version: 3,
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
                    itemIDs: [],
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
            items: nil,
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
    static func restorePlainJSON(from url: URL, in context: ModelContext) throws -> Int {
        let data = try Data(contentsOf: url)
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let backup = try decoder.decode(LibraryBackupFile.self, from: data)
        guard backup.version <= 3 else {
            throw AppError.fileSystem("不支持的备份版本 \(backup.version)")
        }

        var creatorsByID: [UUID: Creator] = [:]
        var restoredCreators = 0
        for saved in backup.creators ?? [] {
            let savedID = saved.id
            let savedAliases = saved.aliases ?? []
            let creator: Creator
            if let existing = (try? context.fetch(FetchDescriptor<Creator>(
                predicate: #Predicate { $0.id == savedID }
            )))?.first {
                creator = existing
                if saved.updatedAt > existing.updatedAt {
                    existing.name = saved.name
                    existing.note = saved.note
                    existing.aliases = savedAliases
                    existing.avatarPHash = saved.avatarPHash
                    existing.coverItemID = saved.coverItemID
                    existing.updatedAt = saved.updatedAt
                } else {
                    if existing.name.isEmpty { existing.name = saved.name }
                    if existing.displayNote.isEmpty { existing.note = saved.note }
                    if existing.aliases.isEmpty { existing.aliases = savedAliases }
                    if existing.avatarPHash == nil { existing.avatarPHash = saved.avatarPHash }
                    if existing.coverItemID == nil { existing.coverItemID = saved.coverItemID }
                }
            } else {
                creator = Creator(name: saved.name, note: saved.note)
                creator.id = saved.id
                creator.aliases = savedAliases
                creator.avatarPHash = saved.avatarPHash
                creator.coverItemID = saved.coverItemID
                creator.createdAt = saved.createdAt
                creator.updatedAt = saved.updatedAt
                context.insert(creator)
            }
            creatorsByID[saved.id] = creator
            restoredCreators += 1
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

            let savedProfileURL = nonEmpty(saved.profileURLString)
                ?? ProfileURLBuilder.canonicalURL(
                    for: platform,
                    userID: saved.platformUserId,
                    uniqueID: saved.uniqueID
                )?.absoluteString
            let account: FollowedAccount
            let savedIsNewer: Bool
            if let existing = accountsByKey[accountKey] {
                account = existing
                savedIsNewer = saved.syncedAt > existing.syncedAt
            } else {
                account = FollowedAccount(
                    platform: platform,
                    platformUserId: saved.platformUserId,
                    secUserId: saved.secUserId,
                    displayName: saved.displayName,
                    remark: saved.remark,
                    bio: saved.bio,
                    groupName: saved.groupName,
                    avatarURLString: saved.avatarURLString,
                    profileURLString: savedProfileURL,
                    uniqueID: saved.uniqueID,
                    lastCheckedAt: saved.lastCheckedAt,
                    source: source
                )
                account.id = saved.id
                account.createdAt = saved.createdAt
                account.syncedAt = saved.syncedAt
                context.insert(account)
                savedIsNewer = true
            }

            if savedIsNewer {
                account.displayName = saved.displayName
                account.remark = saved.remark
                account.bio = saved.bio
                account.groupName = saved.groupName
                account.syncedAt = saved.syncedAt
                account.lastCheckedAt = saved.lastCheckedAt
            } else {
                if account.displayName.isEmpty { account.displayName = saved.displayName }
                if nonEmpty(account.remark) == nil { account.remark = saved.remark }
                if nonEmpty(account.bio) == nil { account.bio = saved.bio }
                if nonEmpty(account.groupName) == nil { account.groupName = saved.groupName }
                if account.lastCheckedAt == nil { account.lastCheckedAt = saved.lastCheckedAt }
            }

            if let value = nonEmpty(saved.secUserId),
               savedIsNewer || nonEmpty(account.secUserId) == nil {
                account.secUserId = value
            }
            if let value = nonEmpty(saved.uniqueID),
               savedIsNewer || nonEmpty(account.uniqueID) == nil {
                account.uniqueID = value
            }
            if let value = nonEmpty(saved.avatarURLString),
               savedIsNewer || nonEmpty(account.avatarURLString) == nil {
                account.avatarURLString = value
            }
            if let value = savedProfileURL,
               savedIsNewer || nonEmpty(account.profileURLString) == nil {
                account.profileURLString = value
            }
            if let value = nonEmpty(saved.avatarPHash),
               savedIsNewer || nonEmpty(account.avatarPHash) == nil {
                account.avatarPHash = value
            }

            if let creatorID = saved.creatorID,
               let creator = creatorsByID[creatorID] ?? (try? context.fetch(FetchDescriptor<Creator>(
                   predicate: #Predicate { $0.id == creatorID }
               )))?.first {
                account.creator = creator
            }
            accountsByKey[accountKey] = account
            restoredAccounts += 1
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
        return restoredCreators + restoredAccounts + restoredCandidates + restoredFeedbacks
    }

    private static func nonEmpty(_ value: String?) -> String? {
        guard let value, !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return nil
        }
        return value
    }

    private static func key(source: String, sourceId: String) -> String {
        "\(source)::\(sourceId)"
    }
}

struct LibraryBackupFile: Codable {
    var version: Int
    var exportedAt: Date
    var creators: [LibraryBackupCreator]?
    var accounts: [LibraryBackupAccount]?
    var items: [LibraryBackupItem]?
    var pendingCandidates: [LibraryBackupCandidate]?
    var feedbacks: [LibraryBackupFeedback]?

    private enum CodingKeys: String, CodingKey {
        case version
        case exportedAt
        case creators
        case accounts
        case items
        case pendingCandidates
        case feedbacks
    }

    init(
        version: Int,
        exportedAt: Date,
        creators: [LibraryBackupCreator]?,
        accounts: [LibraryBackupAccount]?,
        items: [LibraryBackupItem]? = nil,
        pendingCandidates: [LibraryBackupCandidate]?,
        feedbacks: [LibraryBackupFeedback]?
    ) {
        self.version = version
        self.exportedAt = exportedAt
        self.creators = creators
        self.accounts = accounts
        self.items = items
        self.pendingCandidates = pendingCandidates
        self.feedbacks = feedbacks
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        version = try container.decode(Int.self, forKey: .version)
        exportedAt = try container.decode(Date.self, forKey: .exportedAt)
        creators = try container.decodeIfPresent([LibraryBackupCreator].self, forKey: .creators)
        accounts = try container.decodeIfPresent([LibraryBackupAccount].self, forKey: .accounts)
        items = try container.decodeIfPresent([LibraryBackupItem].self, forKey: .items)
        pendingCandidates = try container.decodeIfPresent(
            [LibraryBackupCandidate].self,
            forKey: .pendingCandidates
        )
        feedbacks = try container.decodeIfPresent([LibraryBackupFeedback].self, forKey: .feedbacks)
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(version, forKey: .version)
        try container.encode(exportedAt, forKey: .exportedAt)
        try container.encodeIfPresent(creators, forKey: .creators)
        try container.encodeIfPresent(accounts, forKey: .accounts)
        try container.encodeIfPresent(items, forKey: .items)
        try container.encodeIfPresent(pendingCandidates, forKey: .pendingCandidates)
        try container.encodeIfPresent(feedbacks, forKey: .feedbacks)
    }
}

struct LibraryBackupCreator: Codable {
    let id: UUID
    let name: String
    let note: String?
    let aliases: [String]?
    let avatarPHash: String?
    let coverItemID: UUID?
    let accountIDs: [UUID]?
    let itemIDs: [UUID]?
    let createdAt: Date
    let updatedAt: Date
}

struct LibraryBackupAccount: Codable {
    let id: UUID
    let platform: String
    let platformUserId: String
    let secUserId: String?
    let displayName: String
    let remark: String?
    let bio: String?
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

struct LibraryBackupItem: Codable {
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
    let visualPHash: String?
    let contentFingerprint: String?
    let duplicateGroupID: UUID?
    let creatorID: UUID?
    let authorAccountID: UUID?
    let authorMatchConfidence: Int?
    let authorMatchSource: String?
    let files: [LibraryBackupMediaFile]
}

struct LibraryBackupMediaFile: Codable {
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

struct LibraryBackupCandidate: Codable {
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

struct LibraryBackupFeedback: Codable {
    let id: UUID
    let itemID: UUID?
    let candidateKey: String
    let creatorID: UUID?
    let reason: String
    let createdAt: Date
    let expiresAt: Date
}
