import Foundation
import SwiftData

struct AccountCandidate: Identifiable, Sendable {
    let id: UUID
    let platform: MediaSource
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

    init(
        id: UUID = UUID(),
        platform: MediaSource,
        platformUserId: String,
        secUserId: String? = nil,
        uniqueID: String? = nil,
        displayName: String,
        remark: String? = nil,
        profileURLString: String? = nil,
        avatarURLString: String? = nil,
        confidence: Int,
        reason: String,
        source: String = "video",
        itemID: UUID? = nil
    ) {
        self.id = id
        self.platform = platform
        self.platformUserId = platformUserId
        self.secUserId = secUserId
        self.uniqueID = uniqueID
        self.displayName = displayName
        self.remark = remark
        self.profileURLString = profileURLString
        self.avatarURLString = avatarURLString
        self.confidence = min(100, max(0, confidence))
        self.reason = reason
        self.source = source
        self.itemID = itemID
    }

    var dedupeKey: String { "\(platform.rawValue)::\(platformUserId)" }

    var isNameOnly: Bool { source == "nameOnly" }

    var isFromAI: Bool { source == "ai" }

    init(_ pending: PendingAccountCandidate) {
        self.init(
            id: pending.id,
            platform: pending.platformEnum,
            platformUserId: pending.platformUserId,
            secUserId: pending.secUserId,
            uniqueID: pending.uniqueID,
            displayName: pending.displayName,
            remark: pending.remark,
            profileURLString: pending.profileURLString,
            avatarURLString: pending.avatarURLString,
            confidence: pending.confidence,
            reason: pending.reason,
            source: pending.source,
            itemID: pending.itemID
        )
    }
}

@MainActor
enum AccountLinkingService {
    static func candidates(from parsed: ParsedMedia) -> [AccountCandidate] {
        guard let author = parsed.author, !author.isEmpty else { return [] }

        let normalized = FollowSimilarity.normalizedName(author)
        let nameOnly = "name:\(normalized.isEmpty ? author : normalized)"
        let userID = parsed.authorID ?? parsed.authorUniqueID ?? nameOnly
        let isNameOnly = parsed.authorID == nil && parsed.authorUniqueID == nil
        let profile = parsed.authorProfileURL
            ?? ProfileURLBuilder.canonicalURL(for: parsed.source, userID: parsed.authorID, uniqueID: parsed.authorUniqueID)

        return [AccountCandidate(
            platform: parsed.source,
            platformUserId: userID,
            secUserId: parsed.authorID,
            uniqueID: parsed.authorUniqueID,
            displayName: author,
            profileURLString: profile?.absoluteString,
            confidence: isNameOnly ? 30 : 90,
            reason: isNameOnly ? "仅凭作者名称，未找到确定性账号 ID" : "从页面解析出作者 ID",
            source: isNameOnly ? "nameOnly" : "video"
        )]
    }

    @discardableResult
    static func autoLink(item: LibraryItem, parsed: ParsedMedia, in context: ModelContext) -> Bool {
        let candidates = candidates(from: parsed)
        for candidate in candidates where !candidate.isNameOnly {
            guard !isSuppressed(candidate: candidate, in: context) else { continue }
            if let match = exactMatch(for: candidate, in: context) {
                CreatorRepository.link(
                    item: item,
                    to: match.account,
                    confidence: match.score,
                    source: match.source,
                    in: context
                )
                clearPending(for: item.id, in: context)
                return true
            }
        }
        enqueue(candidates, itemID: item.id, in: context)
        enqueueProfileFetchCandidates(candidates, itemID: item.id, in: context)
        return false
    }

    static func exactMatch(
        for candidate: AccountCandidate,
        in context: ModelContext
    ) -> (account: FollowedAccount, score: Int, source: String)? {
        guard !candidate.isNameOnly else { return nil }
        let accounts = (try? context.fetch(FetchDescriptor<FollowedAccount>())) ?? []
        let feedbacks = activeFeedbacks(in: context)

        for account in accounts where account.platform == candidate.platform.rawValue {
            let matchedCandidate = platformCandidate(from: account, itemID: candidate.itemID)
            let isBlocked = isSuppressed(
                candidateKey: candidate.dedupeKey,
                creatorID: account.creator?.id,
                feedbacks: feedbacks
            ) || isSuppressed(
                candidateKey: matchedCandidate.dedupeKey,
                creatorID: account.creator?.id,
                feedbacks: feedbacks
            )
            guard !isBlocked else { continue }

            if account.platformUserId == candidate.platformUserId {
                return (account, 100, "exactID")
            }
            if let sec = candidate.secUserId, account.secUserId == sec {
                return (account, 100, "secUserID")
            }
            if let unique = candidate.uniqueID, account.uniqueID == unique {
                return (account, 95, "uniqueID")
            }
        }
        return nil
    }

    static func suggestions(
        for candidate: AccountCandidate,
        in context: ModelContext
    ) async -> [AccountCandidate] {
        let accounts = (try? context.fetch(FetchDescriptor<FollowedAccount>())) ?? []
        let feedbacks = activeFeedbacks(in: context)
        let probe = FollowedAccount(
            platform: candidate.platform,
            platformUserId: candidate.platformUserId,
            secUserId: candidate.secUserId,
            displayName: candidate.displayName,
            remark: candidate.remark,
            avatarURLString: candidate.avatarURLString,
            profileURLString: candidate.profileURLString,
            uniqueID: candidate.uniqueID,
            source: candidate.isFromAI ? .ai : .profile
        )

        if let avatar = candidate.avatarURLString,
           let url = URL(string: avatar),
           ["http", "https"].contains(url.scheme?.lowercased() ?? "") {
            probe.avatarPHash = await FollowSimilarity.avatarHash(from: url)
        }

        return accounts.compactMap { account in
            let suggested = platformCandidate(
                from: account,
                itemID: candidate.itemID,
                source: "localFuzzy"
            )
            let isBlocked = isSuppressed(
                candidateKey: candidate.dedupeKey,
                creatorID: account.creator?.id,
                feedbacks: feedbacks
            ) || isSuppressed(
                candidateKey: suggested.dedupeKey,
                creatorID: account.creator?.id,
                feedbacks: feedbacks
            )
            guard !isBlocked else { return nil }
            guard let pair = FollowSimilarity.similarity(a: probe, b: account) else { return nil }

            return platformCandidate(
                from: account,
                itemID: candidate.itemID,
                confidence: pair.score,
                reason: "本地相似：\(pair.reason)",
                source: "localFuzzy"
            )
        }
        .sorted { $0.confidence > $1.confidence }
        .filter { $0.confidence >= 70 }
    }

    static func isSuppressed(
        candidate: AccountCandidate,
        creatorID: UUID? = nil,
        in context: ModelContext
    ) -> Bool {
        isSuppressed(
            candidateKey: candidate.dedupeKey,
            creatorID: creatorID,
            feedbacks: activeFeedbacks(in: context)
        )
    }

    static func enqueueNameCandidate(for item: LibraryItem, in context: ModelContext) {
        guard let author = item.author, !author.isEmpty else { return }
        let normalized = FollowSimilarity.normalizedName(author)
        let candidate = AccountCandidate(
            platform: item.sourceEnum,
            platformUserId: "name:\(normalized.isEmpty ? author : normalized)",
            displayName: author,
            confidence: 30,
            reason: "来自视频/图文的作者名称，未找到确定性账号 ID",
            source: "nameOnly",
            itemID: item.id
        )
        enqueue([candidate], itemID: item.id, in: context)
    }

    private static func enqueueProfileFetchCandidates(
        _ candidates: [AccountCandidate],
        itemID: UUID?,
        in context: ModelContext
    ) {
        let existing = pending(for: nil, in: context)
        for candidate in candidates {
            guard !candidate.isNameOnly,
                  let profileString = candidate.profileURLString,
                  let profileURL = URL(string: profileString),
                  ProfileURLBuilder.isAllowed(profileURL, for: candidate.platform) else { continue }

            let pending = PendingAccountCandidate(
                platform: candidate.platform,
                platformUserId: "profileFetch::\(candidate.dedupeKey)",
                displayName: candidate.displayName,
                profileURLString: profileURL.absoluteString,
                avatarURLString: candidate.avatarURLString,
                confidence: 100,
                reason: "发现作者主页，可解析后长期保存为创作者资料",
                source: "profileFetch",
                itemID: itemID
            )
            guard !existing.contains(where: { $0.dedupeKey == pending.dedupeKey }) else { continue }
            context.insert(pending)
        }
        try? context.save()
    }

    static func enqueue(
        _ candidates: [AccountCandidate],
        itemID: UUID?,
        in context: ModelContext
    ) {
        let existing = pending(for: itemID, in: context)
        for candidate in candidates {
            guard !isSuppressed(candidate: candidate, in: context) else { continue }
            if existing.contains(where: { $0.dedupeKey == candidate.dedupeKey }) { continue }
            let pending = PendingAccountCandidate(
                platform: candidate.platform,
                platformUserId: candidate.platformUserId,
                secUserId: candidate.secUserId,
                uniqueID: candidate.uniqueID,
                displayName: candidate.displayName,
                remark: candidate.remark,
                profileURLString: candidate.profileURLString,
                avatarURLString: candidate.avatarURLString,
                confidence: candidate.confidence,
                reason: candidate.reason,
                source: candidate.source,
                itemID: itemID
            )
            context.insert(pending)
        }
        try? context.save()
    }

    static func pending(for itemID: UUID?, in context: ModelContext) -> [PendingAccountCandidate] {
        let all = (try? context.fetch(FetchDescriptor<PendingAccountCandidate>(
            sortBy: [SortDescriptor(\.createdAt, order: .reverse)]
        ))) ?? []
        return all.filter { $0.isPending && (itemID == nil || $0.itemID == itemID) }
    }

    @discardableResult
    static func link(
        candidate: AccountCandidate,
        to item: LibraryItem,
        in context: ModelContext
    ) -> FollowedAccount? {
        guard !candidate.isNameOnly else { return nil }
        let account = CreatorRepository.upsertAccount(from: candidate, in: context)
        CreatorRepository.link(
            item: item,
            to: account,
            confidence: candidate.confidence,
            source: candidate.isFromAI ? "ai" : "manual",
            in: context
        )
        resolvePending(candidate, in: context)
        return account
    }

    @discardableResult
    static func link(
        candidate: AccountCandidate,
        to account: FollowedAccount,
        item: LibraryItem,
        in context: ModelContext
    ) -> FollowedAccount {
        CreatorRepository.link(
            item: item,
            to: account,
            confidence: candidate.confidence,
            source: candidate.isFromAI ? "ai" : "manual",
            in: context
        )
        resolvePending(candidate, in: context)
        return account
    }

    @discardableResult
    static func merge(
        candidate: AccountCandidate,
        into creator: Creator,
        item: LibraryItem,
        in context: ModelContext
    ) -> Creator {
        CreatorRepository.link(
            item: item,
            to: creator,
            source: candidate.isFromAI ? "aiMerge" : "manualMerge",
            in: context
        )
        if !candidate.isNameOnly {
            let account = CreatorRepository.upsertAccount(from: candidate, in: context)
            account.creator = creator
            item.authorAccountID = account.id
            item.authorMatchConfidence = candidate.confidence
            item.authorMatchSource = candidate.isFromAI ? "aiMerge" : "manualMerge"
        }
        resolvePending(candidate, in: context)
        return creator
    }

    static func batchMerge(
        candidates: [AccountCandidate],
        into creator: Creator,
        in context: ModelContext
    ) {
        for candidate in candidates {
            let linkedItem: LibraryItem?
            if let itemID = candidate.itemID {
                linkedItem = (try? context.fetch(FetchDescriptor<LibraryItem>(
                    predicate: #Predicate { $0.id == itemID }
                )))?.first
            } else {
                linkedItem = nil
            }

            if let linkedItem {
                _ = merge(candidate: candidate, into: creator, item: linkedItem, in: context)
            } else {
                if !candidate.isNameOnly {
                    let account = CreatorRepository.upsertAccount(from: candidate, in: context)
                    account.creator = creator
                }
                resolvePending(candidate, in: context)
            }
        }
        creator.updatedAt = Date()
        try? context.save()
    }

    static func recordNotLinked(
        candidate: AccountCandidate,
        creatorID: UUID? = nil,
        reason: String = "不是同一人",
        in context: ModelContext
    ) {
        let feedback = AccountLinkFeedback(
            candidateKey: candidate.dedupeKey,
            creatorID: creatorID,
            reason: reason
        )
        context.insert(feedback)
        resolvePendingGlobally(candidate, in: context)
        try? context.save()
    }

    static func skip(candidate: AccountCandidate, in context: ModelContext) {
        resolvePending(candidate, in: context)
    }

    static func resolvePending(_ candidate: AccountCandidate, in context: ModelContext) {
        let all = (try? context.fetch(FetchDescriptor<PendingAccountCandidate>())) ?? []
        for pending in all where pending.id == candidate.id || pending.dedupeKey == candidate.dedupeKey {
            if candidate.itemID == nil || pending.itemID == candidate.itemID {
                pending.status = "resolved"
            }
        }
        try? context.save()
    }

    static func resolvePendingGlobally(_ candidate: AccountCandidate, in context: ModelContext) {
        let all = (try? context.fetch(FetchDescriptor<PendingAccountCandidate>())) ?? []
        for pending in all where pending.dedupeKey == candidate.dedupeKey {
            pending.status = "resolved"
        }
        try? context.save()
    }

    static func clearPending(for itemID: UUID, in context: ModelContext) {
        for pending in pending(for: itemID, in: context) {
            pending.status = "resolved"
        }
        try? context.save()
    }

    @discardableResult
    static func clearAllFeedback(in context: ModelContext) -> Int {
        let feedbacks = (try? context.fetch(FetchDescriptor<AccountLinkFeedback>())) ?? []
        for feedback in feedbacks {
            context.delete(feedback)
        }
        try? context.save()
        return feedbacks.count
    }

    static func purgeExpiredFeedback(in context: ModelContext) {
        let feedbacks = (try? context.fetch(FetchDescriptor<AccountLinkFeedback>())) ?? []
        for feedback in feedbacks where !feedback.isActive {
            context.delete(feedback)
        }
        try? context.save()
    }

    private static func activeFeedbacks(in context: ModelContext) -> [AccountLinkFeedback] {
        let all = (try? context.fetch(FetchDescriptor<AccountLinkFeedback>())) ?? []
        return all.filter { $0.isActive }
    }

    private static func isSuppressed(
        candidateKey: String,
        creatorID: UUID?,
        feedbacks: [AccountLinkFeedback]
    ) -> Bool {
        feedbacks.contains { feedback in
            if feedback.candidateKey == candidateKey { return true }
            guard let creatorID, let feedbackCreatorID = feedback.creatorID else { return false }
            return feedbackCreatorID == creatorID
        }
    }

    private static func platformCandidate(
        from account: FollowedAccount,
        itemID: UUID?,
        confidence: Int = 100,
        reason: String = "",
        source: String = "existing"
    ) -> AccountCandidate {
        AccountCandidate(
            platform: account.platformEnum,
            platformUserId: account.platformUserId,
            secUserId: account.secUserId,
            uniqueID: account.uniqueID,
            displayName: account.displayName,
            remark: account.remark,
            profileURLString: account.profileURLString,
            avatarURLString: account.avatarURLString,
            confidence: confidence,
            reason: reason,
            source: source,
            itemID: itemID
        )
    }
}
