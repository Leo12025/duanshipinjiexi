import SwiftUI

struct ParserHealthView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var events = ParserHealthStore.all()
    @State private var summaries = ParserHealthStore.summaries()

    var body: some View {
        NavigationStack {
            List {
                Section("解析成功率") {
                    if summaries.isEmpty {
                        Text("暂无解析记录")
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(summaries) { summary in
                            HStack {
                                Text(MediaSource(rawValue: summary.platform)?.displayName ?? summary.platform)
                                Spacer()
                                Text("\(Int(summary.successRate * 100))% · \(summary.total) 次")
                                    .font(.caption)
                                    .foregroundStyle(summary.successRate < 0.5 ? .red : .secondary)
                            }
                        }
                    }
                }

                Section("最近失败") {
                    let failures = Array(events.filter { !$0.succeeded }.reversed().prefix(30))
                    if failures.isEmpty {
                        Text("最近没有解析失败")
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(failures) { event in
                            VStack(alignment: .leading, spacing: 4) {
                                HStack {
                                    Text(MediaSource(rawValue: event.platform)?.displayName ?? event.platform)
                                    Spacer()
                                    Text(event.category)
                                        .font(.caption2)
                                        .foregroundStyle(.orange)
                                }
                                Text(event.detail)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(2)
                                Text(event.date.formatted(date: .abbreviated, time: .shortened))
                                    .font(.caption2)
                                    .foregroundStyle(.tertiary)
                            }
                        }
                    }
                }

                Section {
                    Button("清除诊断记录", role: .destructive) {
                        ParserHealthStore.clear()
                        refresh()
                    }
                }
            }
            .navigationTitle("解析器健康")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }
                }
            }
            .onAppear(perform: refresh)
        }
    }

    private func refresh() {
        events = ParserHealthStore.all()
        summaries = ParserHealthStore.summaries()
    }
}
