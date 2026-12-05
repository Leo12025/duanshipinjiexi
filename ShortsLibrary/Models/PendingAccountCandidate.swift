import Foundation
import SwiftData

@Model
final class PendingAccountCandidate {
    var id: UUID = UUID()
    var platform: String
    var platformUserId: String
    var secUserId: String?
    var uniqueID: String?
    var displayName: String
    var remark: String?
    var profileURLString: String?
    var avatarURLString: String?
    var confidence: Int = 0
    var reason: String = ""
    var source: String = "video"
    var itemID: UUID?
    var status: String = "pending"
    var createdAt: Date = Date()

    init(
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
        self.platform = platform.rawValue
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

    var platformEnum: MediaSource {
        MediaSource(rawValue: platform) ?? .douyin
    }

    var isPending: Bool { status == "pending" }

    var dedupeKey: String {
        "\(platform)::\(platformUserId)"
    }
}

extension PendingAccountCandidate: Hashable {
    static func == (lhs: PendingAccountCandidate, rhs: PendingAccountCandidate) -> Bool { lhs.id == rhs.id }
    func hash(into hasher: inout Hasher) { hasher.combine(id) }
}
