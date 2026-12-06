import WidgetKit
import SwiftUI

private struct WidgetSnapshot: Decodable {
    let total: Int
    let titles: [String]
    let updatedAt: Date
}

private struct WidgetEntry: TimelineEntry {
    let date: Date
    let total: Int
    let titles: [String]
}

private struct Provider: TimelineProvider {
    func placeholder(in context: Context) -> WidgetEntry {
        WidgetEntry(date: .now, total: 0, titles: ["打开拾帧开始收藏"])
    }

    func getSnapshot(in context: Context, completion: @escaping (WidgetEntry) -> Void) {
        completion(entry())
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<WidgetEntry>) -> Void) {
        completion(Timeline(entries: [entry()], policy: .after(Date().addingTimeInterval(3600))))
    }

    private func entry() -> WidgetEntry {
        let defaults = UserDefaults(suiteName: suiteName)
        let snapshot = defaults?.data(forKey: "shorts.widget.snapshot")
            .flatMap { try? JSONDecoder().decode(WidgetSnapshot.self, from: $0) }
        return WidgetEntry(
            date: .now,
            total: snapshot?.total ?? 0,
            titles: snapshot?.titles ?? []
        )
    }

    private var suiteName: String {
        let bundleID = Bundle.main.bundleIdentifier ?? "com.leo12025.shortslibrary.widget"
        let parent = bundleID.hasSuffix(".widget")
            ? String(bundleID.dropLast(".widget".count))
            : bundleID
        return "group.\(parent).shared"
    }
}

private struct ShortsLibraryWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let entry: WidgetEntry

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Image(systemName: "square.stack.3d.up")
                    .foregroundStyle(Color.accentColor)
                Text("拾帧")
                    .font(.caption.weight(.semibold))
                Spacer()
                Text("\(entry.total) 条")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }

            if let title = entry.titles.first {
                Text(title)
                    .font(family == .systemSmall ? .caption : .subheadline.weight(.medium))
                    .lineLimit(family == .systemSmall ? 2 : 3)
                    .foregroundStyle(.primary)
            } else {
                Text("还没有收藏内容")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Spacer(minLength: 0)
            Link(destination: URL(string: "shortsaver://intent/random")!) {
                HStack(spacing: 4) {
                    Image(systemName: "shuffle")
                    Text("随机回放")
                }
                .font(.caption2.weight(.medium))
                .foregroundStyle(Color.accentColor)
            }
        }
        .containerBackground(.fill.tertiary, for: .widget)
    }
}

@main
struct ShortsLibraryWidget: Widget {
    let kind = "ShortsLibraryWidget"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: Provider()) { entry in
            ShortsLibraryWidgetView(entry: entry)
        }
        .configurationDisplayName("拾帧")
        .description("快速查看收藏数量并随机回放。")
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}
