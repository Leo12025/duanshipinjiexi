import Foundation

struct ParserHealthEvent: Codable, Identifiable {
    let id: UUID
    let date: Date
    let platform: String
    let succeeded: Bool
    let category: String
    let detail: String

    init(
        id: UUID = UUID(),
        date: Date = Date(),
        platform: String,
        succeeded: Bool,
        category: String,
        detail: String = ""
    ) {
        self.id = id
        self.date = date
        self.platform = platform
        self.succeeded = succeeded
        self.category = category
        self.detail = String(detail.prefix(300))
    }
}

struct ParserHealthSummary: Identifiable {
    var id: String { platform }
    let platform: String
    let total: Int
    let succeeded: Int

    var successRate: Double {
        guard total > 0 else { return 0 }
        return Double(succeeded) / Double(total)
    }
}

enum ParserHealthStore {
    private static let key = "shorts.parser.health"
    private static let maxEvents = 200

    static func record(platform: MediaSource, succeeded: Bool, error: Error? = nil) {
        let event = ParserHealthEvent(
            platform: platform.rawValue,
            succeeded: succeeded,
            category: succeeded ? "success" : category(for: error),
            detail: error?.localizedDescription ?? ""
        )
        var events = all()
        events.append(event)
        if events.count > maxEvents {
            events = Array(events.suffix(maxEvents))
        }
        save(events)
    }

    static func all() -> [ParserHealthEvent] {
        guard let data = UserDefaults.standard.data(forKey: key),
              let events = try? JSONDecoder().decode([ParserHealthEvent].self, from: data) else { return [] }
        return events
    }

    static func summaries() -> [ParserHealthSummary] {
        Dictionary(grouping: all()) { $0.platform }
            .map { platform, events in
                ParserHealthSummary(
                    platform: platform,
                    total: events.count,
                    succeeded: events.filter(\.succeeded).count
                )
            }
            .sorted { $0.successRate < $1.successRate }
    }

    static func failures(limit: Int = 30) -> [ParserHealthEvent] {
        Array(all().filter { !$0.succeeded }.reversed().prefix(limit))
    }

    static func clear() {
        UserDefaults.standard.removeObject(forKey: key)
    }

    private static func save(_ events: [ParserHealthEvent]) {
        guard let data = try? JSONEncoder().encode(events) else { return }
        UserDefaults.standard.set(data, forKey: key)
    }

    private static func category(for error: Error?) -> String {
        guard let error else { return "unknown" }
        switch error {
        case AppError.loginRequired: return "loginRequired"
        case AppError.rateLimited: return "rateLimited"
        case AppError.platformChanged, AppError.verificationRequired: return "platformChanged"
        case AppError.parsingFailed: return "parsingFailed"
        case AppError.badStatus: return "http"
        default: return "network"
        }
    }
}
