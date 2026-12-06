import SwiftUI
import SwiftData
import UniformTypeIdentifiers

struct FollowListView: View {
    @Environment(\.modelContext) private var modelContext

    @Query(sort: \FollowedAccount.syncedAt, order: .reverse)
    private var accounts: [FollowedAccount]

    @Query(sort: \Creator.updatedAt, order: .reverse)
    private var creators: [Creator]

    @Query(sort: \PendingAccountCandidate.createdAt, order: .reverse)
    private var pendingCandidates: [PendingAccountCandidate]

    @State private var path = NavigationPath()
    @State private var searchText = ""
    @State private var platformFilter: MediaSource?
    @State private var showingDuplicates = false
    @State private var showingImport = false
    @State private var showingProfileImport = false
    @State private var showingCandidates = false
    @State private var message: String?
    @State private var isSyncing = false
    @State private var duplicatePairs: [DuplicatePair] = []

    private var pendingCount: Int {
        pendingCandidates.filter(\.isPending).count
    }

    private var duplicateTitle: String {
        if duplicatePairs.isEmpty { return "平台账号查重" }
        return "平台账号查重（\(duplicatePairs.count)）"
    }

    private var filteredCreators: [Creator] {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return creators.filter { creator in
            if let platformFilter,
               !creator.accounts.contains(where: { $0.platformEnum == platformFilter }) { return false }
            guard !query.isEmpty else { return true }
            let accountText = creator.accounts.map { account in
                [account.platformUserId, account.secUserId ?? "", account.displayName,
                 account.remark ?? "", account.groupName ?? "", account.uniqueID ?? ""]
                    .joined(separator: " ")
            }.joined(separator: " ")
            return ([creator.name, creator.note ?? ""] + creator.aliases + [accountText])
                .joined(separator: " ")
                .lowercased()
                .contains(query)
        }
    }

    private func refreshDuplicates() {
        duplicatePairs = FollowSimilarity.detect(among: accounts)
    }

    var body: some View {
        NavigationStack(path: $path) {
            List {
                Section("同步") {
                    ForEach([MediaSource.bilibili, .douyin, .kuaishou]) { platform in
                        Button {
                            Task { await sync(platform) }
                        } label: {
                            HStack {
                                Label("同步\(platform.displayName)关注", systemImage: platform == .bilibili ? "tv" : platform == .douyin ? "music.note" : "bolt")
                                Spacer()
                                if isSyncing { ProgressView() }
                            }
                        }
                        .disabled(isSyncing)
                    }
                    Text("小红书网页端无正式平台账号同步，请使用手动导入。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Section {
                    Picker("平台", selection: $platformFilter) {
                        Text("全部").tag(nil as MediaSource?)
                        ForEach(MediaSource.allCases) { platform in
                            Text(platform.displayName).tag(platform as MediaSource?)
                        }
                    }
                    Button {
                        showingProfileImport = true
                    } label: {
                        Label("解析主页并添加平台账号", systemImage: "link.badge.plus")
                    }
                    Button {
                        showingImport = true
                    } label: {
                        Label("手动导入 / 添加", systemImage: "plus.square.on.square")
                    }
                    Button {
                        refreshDuplicates()
                        showingDuplicates = true
                    } label: {
                        Label(duplicateTitle, systemImage: "person.2.badge.gearshape")
                    }
                    if pendingCount > 0 {
                        Button {
                            showingCandidates = true
                        } label: {
                            Label("待处理账号候选（\(pendingCount)）", systemImage: "tray.and.arrow.down")
                        }
                    }
                }

                Section("创作者（\(filteredCreators.count)）") {
                    ForEach(filteredCreators) { creator in
                        Button {
                            path.append(creator)
                        } label: {
                            CreatorRow(creator: creator)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .navigationTitle("平台账号")
            .searchable(text: $searchText, prompt: "搜索名称、ID、账号备注、本地备注、分组、别名")
            .navigationDestination(for: Creator.self) { creator in
                CreatorDetailView(creator: creator, path: $path)
            }
            .sheet(isPresented: $showingDuplicates) {
                DuplicateListView(pairs: duplicatePairs)
            }
            .sheet(isPresented: $showingImport) {
                FollowImportView()
            }
            .sheet(isPresented: $showingProfileImport) {
                ProfileImportView()
            }
            .sheet(isPresented: $showingCandidates) {
                PostParseLinkView(candidateIDs: [])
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

    private func sync(_ platform: MediaSource) async {
        isSyncing = true
        defer { isSyncing = false }
        do {
            message = try await FollowListService.collect(platform: platform, in: modelContext)
        } catch {
            message = error.localizedDescription
        }
    }
}

private struct FollowAccountRow: View {
    let account: FollowedAccount

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(account.displayName)
                    .font(.subheadline.weight(.medium))
                Spacer()
                Text(account.platformEnum.displayName)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Text("ID：\(account.platformUserId)")
                .font(.caption)
                .foregroundStyle(.secondary)
            if let remark = account.remark, !remark.isEmpty {
                Text("账号备注：\(remark)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            if let group = account.groupName, !group.isEmpty {
                Text("分组：\(group)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }
}

private struct CreatorRow: View {
    let creator: Creator

    var body: some View {
        HStack(spacing: 10) {
            CreatorAvatarView(
                name: creator.name,
                avatarURLString: creator.preferredAvatarURLString
            )
            .frame(width: 40, height: 40)

            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text(creator.name)
                        .font(.subheadline.weight(.medium))
                    Spacer()
                    Text(creator.accounts.map(\.platformEnum.displayName).joined(separator: " / "))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                if let note = creator.note, !note.isEmpty {
                    Text("本地备注：\(note)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Text("\(creator.accounts.count) 个平台账号 · \(creator.items.count) 条视频/图文")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
            }
        }
    }
}

private struct ProfileImportView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss

    @State private var urlText = ""
    @State private var isWorking = false
    @State private var message: String?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("粘贴用户主页链接", text: $urlText)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                } footer: {
                    Text("支持抖音、快手、小红书、B站、视频号主页；解析后会按 UID 生成规范主页链接。")
                }
                if isWorking {
                    Section { ProgressView("正在解析主页…") }
                }
            }
            .navigationTitle("解析主页")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("添加") { Task { await addProfile() } }
                        .disabled(isWorking)
                }
            }
            .alert("提示", isPresented: Binding(
                get: { message != nil },
                set: { if !$0 { message = nil } }
            )) {
                Button("好的", role: .cancel) {
                    if message?.hasPrefix("已添加") == true { dismiss() }
                }
            } message: {
                Text(message ?? "")
            }
        }
    }

    private func addProfile() async {
        guard let url = LinkExtractor.firstURL(in: urlText),
              let parser = ProfileParserRegistry.parser(for: url),
              ProfileURLBuilder.isAllowed(url, for: parser.source) else {
            message = "请输入有效的创作者主页链接"
            return
        }
        isWorking = true
        defer { isWorking = false }
        do {
            let account = try await FollowProfileService.ingest(url: url, in: modelContext)
            message = "已添加 \(account.displayName)"
        } catch {
            message = error.localizedDescription
        }
    }
}

private struct FollowAccountEditView: View {
    @Environment(\.modelContext) private var modelContext
    @Bindable var account: FollowedAccount

    var body: some View {
        Form {
            Section("账号") {
                LabeledContent("平台", value: account.platformEnum.displayName)
                LabeledContent("ID", value: account.platformUserId)
                if let sec = account.secUserId {
                    LabeledContent("secID", value: sec)
                }
                TextField("名称", text: $account.displayName)
            }
            Section("账号信息") {
                TextField("账号备注", text: Binding(
                    get: { account.remark ?? "" },
                    set: { account.remark = $0.isEmpty ? nil : $0 }
                ))
                TextField("分组", text: Binding(
                    get: { account.groupName ?? "" },
                    set: { account.groupName = $0.isEmpty ? nil : $0 }
                ))
            }
            Section {
                Text("来源：\(account.sourceEnum.displayName)")
                Text("同步时间：\(account.syncedAt.formatted(date: .abbreviated, time: .shortened))")
            } header: {
                Text("元信息")
            }
        }
        .navigationTitle(account.displayName)
        .onDisappear { try? modelContext.save() }
    }
}

private struct DuplicateListView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    let pairs: [DuplicatePair]

    @State private var selectedIDs: Set<UUID> = []
    @State private var showingMerge = false

    var body: some View {
        NavigationStack {
            List {
                if pairs.isEmpty {
                    Text("未发现重复或相似平台账号")
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(pairs) { pair in
                        HStack(alignment: .top, spacing: 10) {
                            Button {
                                if selectedIDs.contains(pair.id) {
                                    selectedIDs.remove(pair.id)
                                } else {
                                    selectedIDs.insert(pair.id)
                                }
                            } label: {
                                Image(systemName: selectedIDs.contains(pair.id) ? "checkmark.square.fill" : "square")
                                    .foregroundStyle(selectedIDs.contains(pair.id) ? Color.accentColor : .secondary)
                            }
                            .buttonStyle(.borderless)

                            VStack(alignment: .leading, spacing: 6) {
                                HStack {
                                    Text(pair.first.displayName)
                                    Text("↔")
                                        .foregroundStyle(.secondary)
                                    Text(pair.second.displayName)
                                    Spacer()
                                    Text("\(pair.score)%")
                                        .font(.caption)
                                        .foregroundStyle(.orange)
                                }
                                Text("\(pair.first.platformEnum.displayName) · \(pair.first.platformUserId) / \(pair.second.platformEnum.displayName) · \(pair.second.platformUserId)")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                Text(pair.reason)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .contentShape(Rectangle())
                        .onTapGesture {
                            if selectedIDs.contains(pair.id) { selectedIDs.remove(pair.id) }
                            else { selectedIDs.insert(pair.id) }
                        }
                    }
                }
            }
            .navigationTitle("重复 / 相似")
            .sheet(isPresented: $showingMerge) {
                AccountMergeView(onSelect: mergeSelected)
            }
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("批量合并") { showingMerge = true }
                        .disabled(selectedIDs.isEmpty)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }
                }
            }
        }
    }

    private func mergeSelected(into target: Creator) {
        let selected = pairs.filter { selectedIDs.contains($0.id) }
        var sourceCreators: Set<Creator> = []
        for pair in selected {
            if let creator = pair.first.creator, creator.id != target.id { sourceCreators.insert(creator) }
            if let creator = pair.second.creator, creator.id != target.id { sourceCreators.insert(creator) }
            if pair.first.creator == nil { pair.first.creator = target }
            if pair.second.creator == nil { pair.second.creator = target }
        }
        for source in sourceCreators {
            _ = CreatorRepository.merge(source, into: target, in: modelContext)
        }
        try? modelContext.save()
        selectedIDs.removeAll()
        showingMerge = false
    }
}

private struct FollowImportView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss

    @State private var platform: MediaSource = .xiaohongshu
    @State private var text = ""
    @State private var message: String?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("平台", selection: $platform) {
                        ForEach(MediaSource.allCases) { item in
                            Text(item.displayName).tag(item)
                        }
                    }
                    TextEditor(text: $text)
                        .frame(minHeight: 120)
                    Text("每行一个平台账号，格式：ID,名称,账号备注（账号备注可省略）")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .navigationTitle("手动导入")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("导入") { Task { await importAccounts() } }
                }
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
            }
            .alert("提示", isPresented: Binding(
                get: { message != nil },
                set: { if !$0 { message = nil } }
            )) {
                Button("好的", role: .cancel) {
                    if message?.hasPrefix("已导入") == true { dismiss() }
                }
            } message: {
                Text(message ?? "")
            }
        }
    }

    private func importAccounts() async {
        let lines = text.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        let drafts: [FollowedAccountDraft] = lines.compactMap { line in
            let parts = line.split(separator: ",", omittingEmptySubsequences: false).map {
                $0.trimmingCharacters(in: .whitespacesAndNewlines)
            }
            guard let id = parts.first, !id.isEmpty, let name = parts.dropFirst().first, !name.isEmpty else { return nil }
            let remark = parts.count > 2 ? parts[2] : nil
            return FollowedAccountDraft(
                platformUserId: id,
                secUserId: nil,
                displayName: name,
                remark: remark,
                groupName: nil,
                avatarURLString: nil
            )
        }
        guard !drafts.isEmpty else {
            message = "没有可导入的平台账号"
            return
        }
        let count = await FollowListRepository.upsert(drafts: drafts, platform: platform, source: .manual, in: modelContext)
        message = "已导入 \(count) 个平台账号"
    }
}
