import Foundation
import SwiftData

@Model
final class Creator {
    var id: UUID = UUID()
    var name: String
    var note: String?
    var aliases: [String] = []
    var avatarPHash: String?
    var coverItemID: UUID?
    var createdAt: Date = Date()
    var updatedAt: Date = Date()

    @Relationship(deleteRule: .nullify, inverse: \FollowedAccount.creator)
    var accounts: [FollowedAccount] = []

    @Relationship(deleteRule: .nullify, inverse: \LibraryItem.creator)
    var items: [LibraryItem] = []

    init(name: String, note: String? = nil) {
        self.name = name
        self.note = note
    }

    var displayNote: String {
        (note ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var preferredAvatarURLString: String? {
        for account in accounts {
            guard let raw = account.avatarURLString?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !raw.isEmpty,
                  let url = URL(string: raw),
                  ["http", "https"].contains(url.scheme?.lowercased() ?? "") else { continue }
            return raw
        }
        return nil
    }

    var selectedCoverItem: LibraryItem? {
        guard let coverItemID else { return nil }
        return items.first { $0.id == coverItemID && !$0.isTrashed }
    }

    func addAlias(_ value: String?) {
        guard let value else { return }
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed != name, !aliases.contains(trimmed) else { return }
        aliases.append(trimmed)
        updatedAt = Date()
    }
}

extension Creator: Hashable {
    static func == (lhs: Creator, rhs: Creator) -> Bool { lhs.id == rhs.id }
    func hash(into hasher: inout Hasher) { hasher.combine(id) }
}
