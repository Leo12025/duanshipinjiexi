import SwiftUI
import SwiftData

struct TimelineView: View {
    @Environment(\.dismiss) private var dismiss
    @Query(sort: \LibraryItem.createdAt, order: .reverse)
    private var allItems: [LibraryItem]

    @State private var mode: TimelineMode = .timeline
    @State private var path = NavigationPath()
    @State private var randomItem: LibraryItem?

    private enum TimelineMode: String, CaseIterable, Identifiable {
        case timeline
        case random
        case onThisDay

        var id: String { rawValue }
        var displayName: String {
            switch self {
            case .timeline: return "时间线"
            case .random: return "随机回放"
            case .onThisDay: return "去年今天"
            }
        }
    }

    private var activeItems: [LibraryItem] {
        allItems.filter { !$0.isTrashed }
    }

    private var monthGroups: [(title: String, items: [LibraryItem])] {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy 年 M 月"
        return Dictionary(grouping: activeItems) { formatter.string(from: $0.createdAt) }
            .map { (title: $0.key, items: $0.value.sorted { $0.createdAt > $1.createdAt }) }
            .sorted { $0.items.first?.createdAt ?? .distantPast > $1.items.first?.createdAt ?? .distantPast }
    }

    private var onThisDayItems: [LibraryItem] {
        let calendar = Calendar.current
        let today = calendar.dateComponents([.month, .day, .year], from: Date())
        return activeItems.filter { item in
            let components = calendar.dateComponents([.month, .day, .year], from: item.createdAt)
            return components.month == today.month
                && components.day == today.day
                && components.year != today.year
        }
    }

    var body: some View {
        NavigationStack(path: $path) {
            VStack(spacing: 0) {
                Picker("模式", selection: $mode) {
                    ForEach(TimelineMode.allCases) { item in
                        Text(item.displayName).tag(item)
                    }
                }
                .pickerStyle(.segmented)
                .padding(.horizontal, 16)
                .padding(.vertical, 10)

                Group {
                    switch mode {
                    case .timeline: timelineContent
                    case .random: randomContent
                    case .onThisDay: onThisDayContent
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .background(Color(uiColor: .systemGroupedBackground))
            .navigationTitle("时间线回顾")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }
                }
            }
            .navigationDestination(for: LibraryItem.self) { item in
                ItemDetailView(item: item, path: $path)
            }
        }
    }

    private var timelineContent: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 20) {
                ForEach(monthGroups, id: \.title) { group in
                    VStack(alignment: .leading, spacing: 10) {
                        Text(group.title)
                            .font(.headline)
                            .padding(.horizontal, 16)
                        LazyVGrid(
                            columns: [GridItem(.adaptive(minimum: 130), spacing: 12)],
                            spacing: 12
                        ) {
                            ForEach(group.items) { item in
                                Button { path.append(item) } label: {
                                    ItemCard(item: item, showsDetails: true)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(.horizontal, 16)
                    }
                }
            }
            .padding(.vertical, 8)
        }
    }

    private var randomContent: some View {
        VStack(spacing: 20) {
            Spacer()
            Image(systemName: "shuffle")
                .font(.system(size: 46))
                .foregroundStyle(Color.accentColor)
            Text("从 \(activeItems.count) 条收藏中随机回放")
                .font(.subheadline)
                .foregroundStyle(.secondary)
            Button("随机一条") {
                randomItem = activeItems.randomElement()
                if let randomItem { path.append(randomItem) }
            }
            .buttonStyle(.borderedProminent)
            .disabled(activeItems.isEmpty)
            Spacer()
        }
    }

    private var onThisDayContent: some View {
        Group {
            if onThisDayItems.isEmpty {
                ContentUnavailableView(
                    "今天没有往年收藏",
                    systemImage: "calendar.badge.clock",
                    description: Text("往年同一天保存的内容会出现在这里。")
                )
            } else {
                ScrollView {
                    LazyVGrid(
                        columns: [GridItem(.adaptive(minimum: 130), spacing: 12)],
                        spacing: 12
                    ) {
                        ForEach(onThisDayItems) { item in
                            Button { path.append(item) } label: {
                                ItemCard(item: item, showsDetails: true)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(16)
                }
            }
        }
    }
}
