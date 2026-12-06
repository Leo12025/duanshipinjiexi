import SwiftUI
import SwiftData

struct StorageView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss

    @Query(sort: \LibraryItem.createdAt, order: .reverse)
    private var allItems: [LibraryItem]

    @State private var selectedIDs: Set<UUID> = []
    @State private var showingConfirm = false
    @State private var message: String?

    private var platformRows: [StorageUsageRow] { StorageUsageService.byPlatform(allItems) }
    private var monthRows: [StorageUsageRow] { StorageUsageService.byMonth(allItems) }
    private var candidates: [StorageCleanupCandidate] { StorageUsageService.cleanupCandidates(allItems) }
    private var totalBytes: Int64 { StorageUsageService.totalBytes(allItems) }

    var body: some View {
        NavigationStack {
            List {
                Section("占用") {
                    LabeledContent("媒体文件", value: formatted(totalBytes))
                    LabeledContent("条目", value: "\(allItems.filter { !$0.isTrashed }.count)")
                }

                Section("按平台") {
                    ForEach(platformRows) { row in
                        usageRow(row)
                    }
                }

                Section("按月份") {
                    ForEach(monthRows.prefix(12)) { row in
                        usageRow(row)
                    }
                }

                Section {
                    if candidates.isEmpty {
                        Text("暂无可清理内容")
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(candidates) { candidate in
                            HStack(alignment: .top, spacing: 10) {
                                Button {
                                    if selectedIDs.contains(candidate.id) {
                                        selectedIDs.remove(candidate.id)
                                    } else {
                                        selectedIDs.insert(candidate.id)
                                    }
                                } label: {
                                    Image(systemName: selectedIDs.contains(candidate.id) ? "checkmark.square.fill" : "square")
                                        .foregroundStyle(selectedIDs.contains(candidate.id) ? Color.accentColor : .secondary)
                                }
                                .buttonStyle(.borderless)

                                VStack(alignment: .leading, spacing: 4) {
                                    Text(candidate.item.title)
                                        .font(.subheadline)
                                    Text(candidate.reason)
                                        .font(.caption)
                                        .foregroundStyle(.orange)
                                    Text(formatted(candidate.bytes))
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                }
                            }
                        }
                        Button("清理选中项", role: .destructive) { showingConfirm = true }
                            .disabled(selectedIDs.isEmpty)
                    }
                } header: {
                    Text("可清理内容")
                } footer: {
                    Text("清理会直接删除本地媒体和元数据，无法从最近删除恢复。重要内容请先导出完整归档。")
                }
            }
            .navigationTitle("存储用量")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }
                }
            }
            .alert("确认清理", isPresented: $showingConfirm) {
                Button("取消", role: .cancel) {}
                Button("彻底删除", role: .destructive) { performCleanup() }
            } message: {
                Text("将永久删除 \(selectedIDs.count) 项内容及其媒体文件，此操作不可撤销。")
            }
            .alert("提示", isPresented: Binding(
                get: { message != nil },
                set: { if !$0 { message = nil } }
            )) {
                Button("好的", role: .cancel) {}
            } message: {
                Text(message ?? "")
            }
        }
    }

    private func usageRow(_ row: StorageUsageRow) -> some View {
        HStack {
            Text(row.label)
            Spacer()
            Text("\(row.count) 项 · \(formatted(row.bytes))")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private func formatted(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }

    private func performCleanup() {
        let targets = allItems.filter { selectedIDs.contains($0.id) }
        let freed = targets.reduce(Int64(0)) { $0 + StorageUsageService.totalBytes([$1]) }
        for item in targets {
            try? LibraryRepository.shared.deletePermanently(item: item, in: modelContext)
        }
        message = "已清理 \(targets.count) 项，释放 \(formatted(freed))"
        selectedIDs.removeAll()
    }
}
