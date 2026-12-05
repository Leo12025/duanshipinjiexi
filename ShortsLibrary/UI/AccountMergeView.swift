import SwiftUI
import SwiftData

struct AccountMergeView: View {
    @Environment(\.dismiss) private var dismiss
    @Query(sort: \Creator.updatedAt, order: .reverse) private var creators: [Creator]

    var excluding: Creator?
    let onSelect: (Creator) -> Void

    @State private var searchText = ""

    init(excluding: Creator? = nil, onSelect: @escaping (Creator) -> Void) {
        self.excluding = excluding
        self.onSelect = onSelect
    }

    private var filtered: [Creator] {
        let candidates = creators.filter { $0.id != excluding?.id }
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !query.isEmpty else { return candidates }
        return candidates.filter { creator in
            ([creator.name] + creator.aliases + [creator.note ?? ""])
                .joined(separator: " ")
                .lowercased()
                .contains(query)
        }
    }

    var body: some View {
        NavigationStack {
            List(filtered) { creator in
                Button {
                    onSelect(creator)
                    dismiss()
                } label: {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(creator.name)
                            .font(.subheadline.weight(.medium))
                        Text(creator.accounts.map(\.platformEnum.displayName).joined(separator: " · "))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        if let note = creator.note, !note.isEmpty {
                            Text(note)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
                .buttonStyle(.plain)
            }
            .navigationTitle("合并到已有创作者")
            .navigationBarTitleDisplayMode(.inline)
            .searchable(text: $searchText, prompt: "搜索创作者")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
            }
            .overlay {
                if filtered.isEmpty {
                    ContentUnavailableView("还没有创作者", systemImage: "person.2")
                }
            }
        }
    }
}
