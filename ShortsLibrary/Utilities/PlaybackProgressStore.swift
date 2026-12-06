import Foundation

enum PlaybackProgressStore {
    private static let prefix = "shorts.playback.progress."

    static func save(itemID: UUID?, seconds: Double, duration: Double) {
        guard let itemID, duration.isFinite, duration > 0 else { return }
        guard seconds > 0, seconds < duration * 0.95 else { return }
        let value: [String: Double] = [
            "seconds": seconds,
            "duration": duration,
            "updatedAt": Date().timeIntervalSince1970
        ]
        UserDefaults.standard.set(value, forKey: key(for: itemID))
    }

    static func resumeTime(for itemID: UUID?) -> Double? {
        guard let itemID,
              let value = UserDefaults.standard.dictionary(forKey: key(for: itemID)) as? [String: Double],
              let seconds = value["seconds"],
              let duration = value["duration"],
              duration > 0,
              seconds > 1,
              seconds < duration * 0.95 else { return nil }
        return seconds
    }

    static func clear(itemID: UUID?) {
        guard let itemID else { return }
        UserDefaults.standard.removeObject(forKey: key(for: itemID))
    }

    private static func key(for itemID: UUID) -> String {
        prefix + itemID.uuidString
    }
}
