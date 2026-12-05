import Foundation
import SwiftData

@Model
final class AccountLinkFeedback {
    var id: UUID = UUID()
    var itemID: UUID?
    var candidateKey: String
    var creatorID: UUID?
    var reason: String
    var createdAt: Date = Date()
    var expiresAt: Date = Date().addingTimeInterval(3 * 24 * 60 * 60)

    static let ttl: TimeInterval = 3 * 24 * 60 * 60

    init(
        itemID: UUID? = nil,
        candidateKey: String,
        creatorID: UUID? = nil,
        reason: String = "不是同一人",
        expiresAt: Date? = nil
    ) {
        self.itemID = itemID
        self.candidateKey = candidateKey
        self.creatorID = creatorID
        self.reason = reason
        self.expiresAt = expiresAt ?? Date().addingTimeInterval(Self.ttl)
    }

    var isActive: Bool { expiresAt > Date() }
}

extension AccountLinkFeedback: Hashable {
    static func == (lhs: AccountLinkFeedback, rhs: AccountLinkFeedback) -> Bool { lhs.id == rhs.id }
    func hash(into hasher: inout Hasher) { hasher.combine(id) }
}
