import Foundation
import SwiftData

@MainActor
enum CreatorMigrationService {
    private static let explicitlyHandledSources: Set<String> = [
        "unlinked",
        "unlink",
        "notlinked",
        "skipped",
        "skip",
        "ignored",
        "dismissed"
    ]

    static func runIfNeeded(in context: ModelContext) {
        let accounts = (try? context.fetch(FetchDescriptor<FollowedAccount>())) ?? []
        for account in accounts {
            if account.creator == nil {
                CreatorRepository.ensure(for: account, in: context)
            }
            if (account.profileURLString ?? "").isEmpty {
                account.profileURLString = ProfileURLBuilder.canonicalURL(
                    for: account.platformEnum,
                    userID: account.platformUserId,
                    uniqueID: account.uniqueID
                )?.absoluteString
            }
        }

        let predicate = #Predicate<LibraryItem> { item in
            !item.isTrashed && item.creator == nil && item.author != nil
        }
        let items = ((try? context.fetch(FetchDescriptor(predicate: predicate))) ?? [])
            .filter { !isExplicitlyHandled($0) }

        for item in items {
            guard let author = item.author?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !author.isEmpty else { continue }

            let creator: Creator
            if let existing = CreatorRepository.find(name: author, in: context) {
                creator = existing
            } else {
                creator = Creator(name: author)
                context.insert(creator)
            }
            CreatorRepository.link(item: item, to: creator, source: "migration", in: context)
        }

        try? context.save()
    }

    private static func isExplicitlyHandled(_ item: LibraryItem) -> Bool {
        guard let raw = item.authorMatchSource?
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased(),
            !raw.isEmpty else { return false }

        if explicitlyHandledSources.contains(raw) { return true }
        return raw.hasPrefix("manual")
            || raw.hasPrefix("user")
            || raw.hasPrefix("unlink")
            || raw.hasPrefix("notlinked")
            || raw.hasPrefix("skip")
            || raw.hasPrefix("ignored")
            || raw.hasPrefix("dismissed")
    }
}
