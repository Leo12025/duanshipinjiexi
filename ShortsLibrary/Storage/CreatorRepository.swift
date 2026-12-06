import Foundation
import SwiftData

@MainActor
enum CreatorRepository {
    @discardableResult
    static func ensure(for account: FollowedAccount, in context: ModelContext) -> Creator {
        if let creator = account.creator { return creator }

        if let existing = find(name: account.displayName, note: account.remark, in: context) {
            account.creator = existing
            existing.updatedAt = Date()
            return existing
        }

        let creator = Creator(name: account.displayName, note: nil)
        context.insert(creator)
        account.creator = creator
        return creator
    }

    static func find(name: String, note: String? = nil, in context: ModelContext) -> Creator? {
        let accounts = (try? context.fetch(FetchDescriptor<FollowedAccount>())) ?? []
        let normalized = FollowSimilarity.normalizedName(name)
        if let matchedAccount = accounts.first(where: {
            FollowSimilarity.normalizedName($0.displayName) == normalized && !normalized.isEmpty
        }), let creator = matchedAccount.creator {
            return creator
        }

        let creators = (try? context.fetch(FetchDescriptor<Creator>())) ?? []
        if let exact = creators.first(where: {
            FollowSimilarity.normalizedName($0.name) == normalized && !normalized.isEmpty
        }) {
            return exact
        }
        if let note, !note.isEmpty,
           let byNote = creators.first(where: { ($0.note ?? "") == note }) {
            return byNote
        }
        return creators.first {
            $0.aliases.contains(where: { FollowSimilarity.normalizedName($0) == normalized && !normalized.isEmpty })
        }
    }

    @discardableResult
    static func createAccount(
        from candidate: AccountCandidate,
        in context: ModelContext,
        source: FollowSource? = nil
    ) -> FollowedAccount {
        let sourceValue = source ?? (candidate.source == "ai" ? .ai : .profile)
        let profileURL = URL(string: candidate.profileURLString ?? "")
            ?? ProfileURLBuilder.canonicalURL(
                for: candidate.platform,
                userID: candidate.platformUserId,
                uniqueID: candidate.uniqueID
            )
        let account = FollowedAccount(
            platform: candidate.platform,
            platformUserId: candidate.platformUserId,
            secUserId: candidate.secUserId,
            displayName: candidate.displayName,
            remark: candidate.remark,
            profileURLString: profileURL?.absoluteString,
            uniqueID: candidate.uniqueID,
            lastCheckedAt: Date(),
            source: sourceValue
        )
        context.insert(account)
        ensure(for: account, in: context)
        return account
    }

    @discardableResult
    static func upsertAccount(
        from candidate: AccountCandidate,
        in context: ModelContext,
        source: FollowSource? = nil
    ) -> FollowedAccount {
        if let existing = findAccount(for: candidate, in: context) {
            if existing.displayName != candidate.displayName {
                existing.creator?.addAlias(existing.displayName)
            }
            existing.displayName = candidate.displayName
            if let secUserID = candidate.secUserId, !secUserID.isEmpty {
                existing.secUserId = secUserID
            }
            if let avatar = candidate.avatarURLString?.trimmingCharacters(in: .whitespacesAndNewlines),
               !avatar.isEmpty {
                existing.avatarURLString = avatar
            }
            existing.uniqueID = candidate.uniqueID ?? existing.uniqueID
            existing.lastCheckedAt = Date()
            if let url = URL(string: candidate.profileURLString ?? "")
                ?? ProfileURLBuilder.canonicalURL(
                    for: candidate.platform,
                    userID: candidate.platformUserId,
                    uniqueID: candidate.uniqueID
                ) {
                existing.profileURLString = url.absoluteString
            }
            ensure(for: existing, in: context)
            return existing
        }
        return createAccount(from: candidate, in: context, source: source)
    }

    static func findAccount(for candidate: AccountCandidate, in context: ModelContext) -> FollowedAccount? {
        let accounts = (try? context.fetch(FetchDescriptor<FollowedAccount>())) ?? []
        return accounts.first { account in
            guard account.platform == candidate.platform.rawValue else { return false }
            if account.platformUserId == candidate.platformUserId { return true }
            if let sec = candidate.secUserId, account.secUserId == sec { return true }
            if let unique = candidate.uniqueID, account.uniqueID == unique { return true }
            return false
        }
    }

    @discardableResult
    static func link(
        item: LibraryItem,
        to account: FollowedAccount,
        confidence: Int = 100,
        source: String = "exactID",
        in context: ModelContext
    ) -> Creator {
        let creator = ensure(for: account, in: context)
        item.creator = creator
        item.authorAccountID = account.id
        item.authorMatchConfidence = confidence
        item.authorMatchSource = source
        item.updatedAt = Date()
        return creator
    }

    @discardableResult
    static func link(
        item: LibraryItem,
        to creator: Creator,
        source: String = "manual",
        in context: ModelContext
    ) -> Creator {
        item.creator = creator
        item.authorAccountID = nil
        item.authorMatchConfidence = nil
        item.authorMatchSource = source
        item.updatedAt = Date()
        return creator
    }

    @discardableResult
    static func merge(_ source: Creator, into target: Creator, in context: ModelContext) -> Creator {
        guard source.id != target.id else { return target }
        target.addAlias(source.name)
        for alias in source.aliases { target.addAlias(alias) }

        let accounts = source.accounts
        let items = source.items
        for account in accounts { account.creator = target }
        for item in items { item.creator = target }
        target.updatedAt = Date()
        context.delete(source)
        return target
    }

    @discardableResult
    static func split(account: FollowedAccount, from creator: Creator, in context: ModelContext) -> Creator {
        guard account.creator?.id == creator.id else { return account.creator ?? creator }
        let separated = Creator(name: account.displayName, note: nil)
        context.insert(separated)
        account.creator = separated
        separated.updatedAt = Date()
        creator.updatedAt = Date()

        let items = (try? context.fetch(FetchDescriptor<LibraryItem>())) ?? []
        for item in items where item.authorAccountID == account.id {
            item.creator = separated
            item.updatedAt = Date()
        }
        return separated
    }

    static func unlink(item: LibraryItem, from creator: Creator, in context: ModelContext) {
        guard item.creator?.id == creator.id else { return }
        item.creator = nil
        item.authorAccountID = nil
        item.authorMatchConfidence = nil
        item.authorMatchSource = "unlinked"
        item.updatedAt = Date()
        creator.updatedAt = Date()
    }
}
