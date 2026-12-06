import Foundation
import SwiftData

@Model
final class FollowedAccount {
    var id: UUID = UUID()
    var platform: String
    var platformUserId: String
    var secUserId: String?
    var displayName: String
    var remark: String?
    var bio: String?
    var groupName: String?
    var avatarURLString: String?
    var avatarPHash: String?
    var profileURLString: String?
    var uniqueID: String?
    var lastCheckedAt: Date?
    var source: String
    var syncedAt: Date
    var createdAt: Date

    var creator: Creator?

    init(
        platform: MediaSource,
        platformUserId: String,
        secUserId: String? = nil,
        displayName: String,
        remark: String? = nil,
        bio: String? = nil,
        groupName: String? = nil,
        avatarURLString: String? = nil,
        profileURLString: String? = nil,
        uniqueID: String? = nil,
        lastCheckedAt: Date? = nil,
        source: FollowSource = .manual,
        creator: Creator? = nil
    ) {
        self.platform = platform.rawValue
        self.platformUserId = platformUserId
        self.secUserId = secUserId
        self.displayName = displayName
        self.remark = remark
        self.bio = bio
        self.groupName = groupName
        self.avatarURLString = avatarURLString
        self.profileURLString = profileURLString
        self.uniqueID = uniqueID
        self.lastCheckedAt = lastCheckedAt
        self.source = source.rawValue
        self.syncedAt = Date()
        self.createdAt = Date()
        self.creator = creator
    }

    var platformEnum: MediaSource {
        MediaSource(rawValue: platform) ?? .douyin
    }

    var sourceEnum: FollowSource {
        FollowSource(rawValue: source) ?? .manual
    }

    var profileURL: URL? {
        guard let profileURLString else { return nil }
        return URL(string: profileURLString)
    }

    var stableKey: String {
        "\(platform)::\(platformUserId)"
    }
}

enum FollowSource: String, CaseIterable, Identifiable {
    case api
    case webview
    case manual
    case profile
    case ai

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .api: return "平台接口"
        case .webview: return "页面读取"
        case .manual: return "手动录入"
        case .profile: return "主页解析"
        case .ai: return "AI 识别"
        }
    }
}

extension FollowedAccount: Hashable {
    static func == (lhs: FollowedAccount, rhs: FollowedAccount) -> Bool { lhs.id == rhs.id }
    func hash(into hasher: inout Hasher) { hasher.combine(id) }
}
