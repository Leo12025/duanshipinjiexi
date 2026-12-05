import Foundation

enum SharedLinkStore {
    private struct Entry: Codable {
        let id: UUID
        let text: String
        let timestamp: TimeInterval
    }

    private static let queueKey = "shorts.pendingShareQueue"
    private static let legacyTextKey = "shorts.pendingShareText"
    private static let legacyTimeKey = "shorts.pendingShareTime"
    private static let maxSlots = 20
    private static let lock = NSLock()

    private static var suiteName: String {
        let identifier = Bundle.main.bundleIdentifier ?? "com.leo12025.shortslibrary"
        let parent = identifier.hasSuffix(".share")
            ? String(identifier.dropLast(".share".count))
            : identifier
        return "group.\(parent).shared"
    }

    /// 最多保留 20 条待处理分享，超出后丢弃最早的一条。
    static func enqueue(_ text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let defaults = UserDefaults(suiteName: suiteName) else { return }

        lock.lock()
        defer { lock.unlock() }

        var entries = decodeEntries(from: defaults)
        entries.append(Entry(id: UUID(), text: trimmed, timestamp: Date().timeIntervalSince1970))
        if entries.count > maxSlots {
            entries.removeFirst(entries.count - maxSlots)
        }
        guard let data = try? JSONEncoder().encode(entries) else { return }
        defaults.set(data, forKey: queueKey)
    }

    /// 一次性取走全部待处理分享（按入队时间排序），兼容旧版单槽位数据。
    static func consumeAll() -> [String] {
        guard let defaults = UserDefaults(suiteName: suiteName) else { return [] }

        lock.lock()
        defer { lock.unlock() }

        var entries = decodeEntries(from: defaults)
        if let legacy = defaults.string(forKey: legacyTextKey), !legacy.isEmpty {
            entries.append(
                Entry(id: UUID(), text: legacy, timestamp: defaults.double(forKey: legacyTimeKey))
            )
        }
        defaults.removeObject(forKey: queueKey)
        defaults.removeObject(forKey: legacyTextKey)
        defaults.removeObject(forKey: legacyTimeKey)
        return entries
            .sorted { $0.timestamp < $1.timestamp }
            .map(\.text)
    }

    static func clear() {
        guard let defaults = UserDefaults(suiteName: suiteName) else { return }
        lock.lock()
        defer { lock.unlock() }
        defaults.removeObject(forKey: queueKey)
        defaults.removeObject(forKey: legacyTextKey)
        defaults.removeObject(forKey: legacyTimeKey)
    }

    private static func decodeEntries(from defaults: UserDefaults) -> [Entry] {
        guard let data = defaults.data(forKey: queueKey),
              let entries = try? JSONDecoder().decode([Entry].self, from: data) else { return [] }
        return entries
    }
}
