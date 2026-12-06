import Foundation
import SwiftData

struct WidgetSnapshot: Codable {
    let total: Int
    let titles: [String]
    let updatedAt: Date
}

enum WidgetSnapshotStore {
    private static let key = "shorts.widget.snapshot"

    static func update(items: [LibraryItem]) {
        let active = items.filter { !$0.isTrashed }
        let snapshot = WidgetSnapshot(
            total: active.count,
            titles: Array(active.prefix(12).map(\.title)),
            updatedAt: Date()
        )
        guard let data = try? JSONEncoder().encode(snapshot) else { return }
        defaults?.set(data, forKey: key)
    }

    private static var defaults: UserDefaults? {
        let bundleID = Bundle.main.bundleIdentifier ?? "com.leo12025.shortslibrary"
        return UserDefaults(suiteName: "group.\(bundleID).shared")
    }
}
