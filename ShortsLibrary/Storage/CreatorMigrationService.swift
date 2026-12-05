import Foundation
import SwiftData

@MainActor
enum CreatorMigrationService {
    private static let migrationKey = "shorts.creator.migration.v1Done"

    static func runIfNeeded(in context: ModelContext) {
        guard !UserDefaults.standard.bool(forKey: migrationKey) else { return }
        defer { UserDefaults.standard.set(true, forKey: migrationKey) }

        let predicate = #Predicate<LibraryItem> { item in
            !item.isTrashed && item.creator == nil && item.author != nil
        }
        let items = (try? context.fetch(FetchDescriptor(predicate: predicate))) ?? []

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
}
