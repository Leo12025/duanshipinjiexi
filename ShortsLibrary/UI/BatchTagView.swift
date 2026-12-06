import SwiftUI
import SwiftData

struct BatchTagView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss

    let items: [LibraryItem]

    @State private var tagText = ""
    @State private var message: String?

    var body: some View {
        NavigationStack {
            Form {
                Section("为 \(items.count) 项添加标签") {
                    TextField("标签，多个用空格或逗号分隔", text: $tagText)
                    Button("添加标签") { applyTags() }
                        .disabled(parsedTags.isEmpty)
                }

                Section("快捷操作") {
                    Button("标记为收藏") { setFavorite(true) }
                    Button("取消收藏") { setFavorite(false) }
                }
            }
            .navigationTitle("批量整理")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }
                }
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

    private var parsedTags: [String] {
        tagText
            .components(separatedBy: CharacterSet(charactersIn: " ,，、"))
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
    }

    private func applyTags() {
        let tags = parsedTags
        for item in items {
            for tag in tags where !item.aiTags.contains(tag) {
                item.aiTags.append(tag)
            }
            item.updatedAt = Date()
        }
        try? modelContext.save()
        message = "已为 \(items.count) 项添加 \(tags.count) 个标签"
        tagText = ""
    }

    private func setFavorite(_ value: Bool) {
        for item in items { item.isFavorite = value }
        try? modelContext.save()
        message = value ? "已收藏 \(items.count) 项" : "已取消收藏 \(items.count) 项"
    }
}
