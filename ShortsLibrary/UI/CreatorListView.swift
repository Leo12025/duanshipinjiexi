import SwiftUI
import SwiftData

private enum CreatorSort: String, CaseIterable, Identifiable {
    case updated
    case name
    case videos

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .updated: return "最近更新"
        case .name: return "名称"
        case .videos: return "视频/图文数量"
        }
    }
}

struct CreatorListView: View {
    @Environment(\.modelContext) private var modelContext

    @Query(sort: \Creator.updatedAt, order: .reverse)
    private var creators: [Creator]

    @State private var path = NavigationPath()
    @State private var searchText = ""
    @State private var sort: CreatorSort = .updated
    @State private var showingFollows = false
    @State private var showingNewCreator = false
    @State private var toast: String?

    private var filtered: [Creator] {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let result = creators.filter { creator in
            guard !query.isEmpty else { return true }
            let accountText = creator.accounts.map { account in
                [account.displayName, account.platformUserId, account.uniqueID ?? ""]
                    .joined(separator: " ")
            }.joined(separator: " ")
            return ([creator.name] + creator.aliases + [creator.note ?? "", accountText])
                .joined(separator: " ")
                .lowercased()
                .contains(query)
        }
        switch sort {
        case .updated:
            return result.sorted { $0.updatedAt > $1.updatedAt }
        case .name:
            return result.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        case .videos:
            return result.sorted { $0.activeItems.count > $1.activeItems.count }
        }
    }

    var body: some View {
        NavigationStack(path: $path) {
            Group {
                if filtered.isEmpty {
                    EmptyStateView(
                        systemImage: "person.2",
                        title: creators.isEmpty ? "还没有创作者" : "没有匹配的创作者",
                        message: creators.isEmpty
                            ? "解析主页、关联视频/图文或手动添加后，创作者会出现在这里。"
                            : "试试其他关键词，或新建一个创作者。",
                        buttonTitle: "新建创作者",
                        action: { showingNewCreator = true }
                    )
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    ScrollView {
                        LazyVGrid(
                            columns: [GridItem(.adaptive(minimum: 170), spacing: 12)],
                            spacing: 12
                        ) {
                            ForEach(filtered) { creator in
                                Button {
                                    path.append(creator)
                                } label: {
                                    CreatorCard(creator: creator)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(12)
                    }
                }
            }
            .background(Color(uiColor: .systemGroupedBackground))
            .navigationTitle("创作者")
            .searchable(text: $searchText, prompt: "搜索名称、别名、本地备注、ID")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        Picker("排序", selection: $sort) {
                            ForEach(CreatorSort.allCases) { option in
                                Text(option.displayName).tag(option)
                            }
                        }
                    } label: {
                        Image(systemName: "arrow.down.circle.dotted")
                            .accessibilityLabel("排序")
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        showingFollows = true
                    } label: {
                        Image(systemName: "person.2.badge.gearshape")
                            .accessibilityLabel("创作者")
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        clearFeedbackRecords()
                    } label: {
                        Image(systemName: "bell.slash")
                            .accessibilityLabel("清除不再提示记录")
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        showingNewCreator = true
                    } label: {
                        Image(systemName: "plus")
                            .accessibilityLabel("新建创作者")
                    }
                }
            }
            .sheet(isPresented: $showingFollows) {
                FollowListView()
            }
            .sheet(isPresented: $showingNewCreator) {
                CreatorNameSheet(title: "新建创作者", buttonTitle: "创建") { name in
                    createCreator(named: name)
                }
            }
            .navigationDestination(for: Creator.self) { creator in
                CreatorDetailView(creator: creator, path: $path)
            }
            .alert("提示", isPresented: Binding(
                get: { toast != nil },
                set: { if !$0 { toast = nil } }
            )) {
                Button("好的", role: .cancel) {}
            } message: {
                Text(toast ?? "")
            }
        }
    }

    private func createCreator(named raw: String) {
        let name = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        if let existing = CreatorRepository.find(name: name, in: modelContext) {
            toast = "已存在创作者「\(existing.name)」"
            return
        }
        let creator = Creator(name: name)
        modelContext.insert(creator)
        try? modelContext.save()
        toast = "已创建创作者「\(name)」"
    }

    private func clearFeedbackRecords() {
        AccountLinkingService.clearAllFeedback(in: modelContext)
        try? modelContext.save()
        toast = "已清除不再提示记录"
    }
}

private struct CreatorCard: View {
    let creator: Creator

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ZStack(alignment: .bottomLeading) {
                LinearGradient(
                    colors: [.accentColor.opacity(0.28), .accentColor.opacity(0.08)],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
                if let cover = creator.selectedCoverItem {
                    MediaThumbnail(item: cover)
                        .opacity(0.52)
                }
                CreatorAvatarView(
                    name: creator.name,
                    avatarURLString: creator.preferredAvatarURLString
                )
                .frame(width: 58, height: 58)
                .overlay {
                    Circle().stroke(Color.white.opacity(0.72), lineWidth: 2)
                }
                .shadow(radius: 3)
                .frame(maxWidth: .infinity, maxHeight: .infinity)

                HStack(spacing: 4) {
                    ForEach(creator.accounts.prefix(3)) { account in
                        PlatformBadge(source: account.platformEnum)
                    }
                }
                .padding(6)
            }
            .frame(height: 118)
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))

            Text(creator.name)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.primary)
                .lineLimit(1)

            if let note = creator.displayNote.nonEmpty {
                Text(note)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }

            HStack(spacing: 12) {
                Label("\(creator.accounts.count) 平台", systemImage: "link")
                Label("\(creator.activeItems.count) 视频/图文", systemImage: "play.rectangle")
            }
            .font(.caption2)
            .foregroundStyle(.tertiary)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
    }
}

struct CreatorNameSheet: View {
    @Environment(\.dismiss) private var dismiss

    let title: String
    let buttonTitle: String
    let onCreate: (String) -> Void

    @State private var name = ""

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("创作者名称", text: $name)
                        .textInputAutocapitalization(.words)
                } footer: {
                    Text("创建后可以在详情页合并平台账号、拆分平台账号或调整关联的视频/图文。")
                }
            }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(buttonTitle) {
                        onCreate(name)
                        dismiss()
                    }
                    .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
    }
}

struct CreatorPickerView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext

    @Query(sort: \Creator.updatedAt, order: .reverse)
    private var creators: [Creator]

    let itemID: UUID

    @State private var searchText = ""
    @State private var showingNewCreator = false

    private var filtered: [Creator] {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !query.isEmpty else { return creators }
        return creators.filter { creator in
            ([creator.name] + creator.aliases + [creator.note ?? ""])
                .joined(separator: " ")
                .lowercased()
                .contains(query)
        }
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Button {
                        showingNewCreator = true
                    } label: {
                        Label("新建创作者并关联", systemImage: "person.badge.plus")
                    }
                } header: {
                    Text("新建")
                }

                Section {
                    ForEach(filtered) { creator in
                        Button {
                            link(to: creator)
                        } label: {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(creator.name)
                                    .font(.subheadline.weight(.medium))
                                Text("\(creator.accounts.count) 个平台账号 · \(creator.activeItems.count) 条视频/图文")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                if let note = creator.displayNote.nonEmpty {
                                    Text(note)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                            }
                        }
                        .buttonStyle(.plain)
                    }
                } header: {
                    Text("已有创作者")
                }
            }
            .navigationTitle("关联到创作者")
            .navigationBarTitleDisplayMode(.inline)
            .searchable(text: $searchText, prompt: "搜索创作者")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
            }
            .sheet(isPresented: $showingNewCreator) {
                CreatorNameSheet(title: "新建创作者", buttonTitle: "创建并关联") { name in
                    createAndLink(named: name)
                }
            }
        }
    }

    private func item() -> LibraryItem? {
        let id = itemID
        let predicate = #Predicate<LibraryItem> { $0.id == id }
        return (try? modelContext.fetch(FetchDescriptor(predicate: predicate)))?.first
    }

    private func link(to creator: Creator) {
        guard let item = item() else { return }
        CreatorRepository.link(item: item, to: creator, source: "manual", in: modelContext)
        try? modelContext.save()
        dismiss()
    }

    private func createAndLink(named raw: String) {
        let name = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, let item = item() else { return }
        let creator = CreatorRepository.find(name: name, in: modelContext) ?? {
            let value = Creator(name: name)
            modelContext.insert(value)
            return value
        }()
        CreatorRepository.link(item: item, to: creator, source: "manual", in: modelContext)
        try? modelContext.save()
        dismiss()
    }
}

private extension String {
    var nonEmpty: String? { isEmpty ? nil : self }
}

private extension Creator {
    var activeItems: [LibraryItem] { items.filter { !$0.isTrashed } }
}
