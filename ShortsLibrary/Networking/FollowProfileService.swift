import Foundation
import SwiftData

@MainActor
enum FollowProfileService {
    static func ingest(url: URL, in context: ModelContext) async throws -> FollowedAccount {
        let profile = try await ProfileService.parse(url: url)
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
