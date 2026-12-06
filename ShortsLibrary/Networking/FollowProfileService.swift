import Foundation
import SwiftData

@MainActor
enum FollowProfileService {
    static func ingest(url: URL, in context: ModelContext) async throws -> FollowedAccount {
        let profile = try await ProfileService.parse(url: url)
        return try await persist(profile, in: context)
    }

    static func ingest(
        url: URL,
        html: String,
        capturedJSON: [String],
        in context: ModelContext
    ) async throws -> FollowedAccount {
        let profile = try ProfileService.parse(url: url, html: html, capturedJSON: capturedJSON)
        return try await persist(profile, in: context)
    }

    private static func persist(_ profile: ParsedProfile, in context: ModelContext) async throws -> FollowedAccount {
        let candidate = AccountCandidate(
            platform: profile.platform,
            platformUserId: profile.platformUserId,
            secUserId: profile.secUserId,
            uniqueID: profile.uniqueID,
            displayName: profile.displayName,
            profileURLString: profile.profileURL.absoluteString,
            avatarURLString: profile.avatarURLString,
            confidence: profile.confidence,
            reason: "主页解析 \(profile.rawSource)",
            source: "profile"
        )
        let account = CreatorRepository.upsertAccount(from: candidate, in: context, source: .profile)
        if let bio = profile.bio, !bio.isEmpty {
            account.bio = bio
        }

        if let avatar = profile.avatarURLString,
           let avatarURL = URL(string: avatar),
           ["http", "https"].contains(avatarURL.scheme?.lowercased() ?? ""),
           let hash = await FollowSimilarity.avatarHash(from: avatarURL) {
            account.avatarPHash = hash
        }
        account.lastCheckedAt = Date()
        account.syncedAt = Date()
        try? context.save()
        return account
    }
}
