import SwiftUI
import SwiftData
import UIKit

struct CreatorDetailView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss

    @Bindable var creator: Creator
    @Query(sort: \LibraryItem.createdAt, order: .reverse) private var allItems: [LibraryItem]

    @State private var editingAccount: FollowedAccount?
    @State private var splitAccount: FollowedAccount?
    @State private var showingCreatorMerge = false
    @State private var isRefreshing = false
    @State private var remarkSuggestion: RemarkSuggestion?
    @State private var toast: String?

    private struct RemarkSuggestion {
        let localNote: String
        let suggestedNote: String

        var comparison: String {
            let local = localNote.isEmpty ? "（空）" : localNote
            return "当前本地备注：\(local)\n\n建议备注：\(suggestedNote)"
        }
    }

    private var items: [LibraryItem] {
        allItems.filter { !$0.isTrashed && $0.creator?.id == creator.id }
    }

    private static var aiDisabled: Bool {
        !AISettings.accountAssistEnabled || !AISettings.allowUpload
    }

    private var noteBinding: Binding<String> {
        Binding(
            get: { creator.note ?? "" },
            set: { creator.note = $0.isEmpty ? nil : $0 }
        )
    }

    private var profileSection: some View {
        Section("资料") {
            TextField("备注", text: noteBinding)
            if !creator.aliases.isEmpty {
                LabeledContent("别名", value: creator.aliases.joined(separator: " / "))
            }
            LabeledContent("更新于", value: creator.updatedAt.formatted(date: .abbreviated, time: .shortened))
        }
    }

    private var accountsSection: some View {
        Section("平台账号（\(creator.accounts.count)）") {
            ForEach(creator.accounts) { account in
                CreatorAccountRow(
                    account: account,
                    profileURL: canonicalURL(for: account),
                    isRefreshing: isRefreshing,
                    onSplit: { splitAccount = account },
                    onEdit: { editingAccount = account },
                    onCopy: { toast = "主页链接已复制" },
                    onRefresh: { startRefresh(account) }
                )
            }
        }
    }

    private var savedItemsSection: some View {
        Section {
            if items.isEmpty {
                Text("还没有关联到视频/图文")
                    .foregroundStyle(.secondary)
            } else {
                ForEach(items) { item in
                    CreatorItemRow(item: item) { unlink(item) }
                }
            }
        } header: {
            Text("本地保存（\(items.count)）")
        }
    }

    private var organizationSection: some View {
        Section("整理") {
            Button("合并到其他创作者") { showingCreatorMerge = true }
            Button("清除不再提示记录") { clearFeedback() }
            Text("合并会转移账号与视频，并保留目标创作者的备注。拆分可在平台账号中点击“移出创作者”，单条视频可点击“取消关联”。")
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
    }

    private var aiSection: some View {
        Section("AI") {
            Button("AI 补充资料") { Task { await generateRemark() } }
                .disabled(Self.aiDisabled)
            if Self.aiDisabled {
                Text("需先在「我的」→「AI 解析设置」中开启账号识别辅助并允许上传")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var creatorMergeSheet: some View {
        var view = AccountMergeView { target in
            mergeCreator(into: target)
        }
        view.excluding = creator
        return view
    }

    private var remarkAlertBinding: Binding<Bool> {
        Binding(
            get: { remarkSuggestion != nil },
            set: { if !$0 { remarkSuggestion = nil } }
        )
    }

    @ViewBuilder
    private var remarkAlertActions: some View {
        Button("保留本地", role: .cancel) { remarkSuggestion = nil }
        Button("采用建议") { applySuggestedRemark() }
    }

    private var toastBinding: Binding<Bool> {
        Binding(
            get: { toast != nil },
            set: { if !$0 { toast = nil } }
        )
    }

    private var splitBinding: Binding<Bool> {
        Binding(
            get: { splitAccount != nil },
            set: { if !$0 { splitAccount = nil } }
        )
    }

    @ViewBuilder
    private var splitActions: some View {
        Button("移出并新建创作者", role: .destructive) { confirmSplit() }
        Button("取消", role: .cancel) { splitAccount = nil }
    }

    var body: some View {
        List {
            profileSection
            accountsSection
            savedItemsSection
            organizationSection
            aiSection
        }
        .navigationTitle(creator.name)
        .navigationDestination(for: LibraryItem.self) { item in
            ItemDetailView(item: item)
        }
        .sheet(item: $editingAccount) { account in
            AccountEditView(account: account)
        }
        .sheet(isPresented: $showingCreatorMerge) {
            creatorMergeSheet
        }
        .alert("AI 备注建议", isPresented: remarkAlertBinding) {
            remarkAlertActions
        } message: {
            Text(remarkSuggestion?.comparison ?? "")
        }
        .alert("提示", isPresented: toastBinding) {
            Button("好的", role: .cancel) {}
        } message: {
            Text(toast ?? "")
        }
        .confirmationDialog(
            "移出创作者？",
            isPresented: splitBinding,
            titleVisibility: .visible
        ) {
            splitActions
        } message: {
            Text("该账号及通过它关联的视频会移动到一个新的创作者，原账号所属创作者会保留其他账号与资料。")
        }
        .task { refreshStoredProfileURLs() }
        .onDisappear { try? modelContext.save() }
    }

    private func unlink(_ item: LibraryItem) {
        guard item.creator?.id == creator.id else { return }
        CreatorRepository.unlink(item: item, from: creator, in: modelContext)
        try? modelContext.save()
        toast = "已取消与该创作者的关联，视频/图文已保留"
    }

    private func clearFeedback() {
        let count = AccountLinkingService.clearAllFeedback(in: modelContext)
        toast = count == 0 ? "暂无不再提示记录" : "已清除 \(count) 条不再提示记录"
    }

    private func mergeCreator(into target: Creator) {
        CreatorRepository.merge(creator, into: target, in: modelContext)
        try? modelContext.save()
        dismiss()
    }

    private func confirmSplit() {
        guard let account = splitAccount else { return }
        let separated = CreatorRepository.split(account: account, from: creator, in: modelContext)
        try? modelContext.save()
        toast = "已拆分到「\(separated.name)」"
        splitAccount = nil
    }

    private func startRefresh(_ account: FollowedAccount) {
        Task { await refresh(account) }
    }

    private func canonicalURL(for account: FollowedAccount) -> URL? {
        if let url = ProfileURLBuilder.canonicalURL(
            for: account.platformEnum,
            userID: account.platformUserId,
            uniqueID: account.uniqueID
        ) {
            return url
        }
        guard let stored = account.profileURL,
              ProfileURLBuilder.isAllowed(stored, for: account.platformEnum) else { return nil }
        return stored
    }

    private func refreshStoredProfileURLs() {
        for account in creator.accounts {
            guard let url = canonicalURL(for: account),
                  account.profileURLString != url.absoluteString else { continue }
            account.profileURLString = url.absoluteString
        }
        try? modelContext.save()
    }

    private func refresh(_ account: FollowedAccount) async {
        guard let url = canonicalURL(for: account) else {
            toast = "缺少可用的主页 ID，请先编辑账号"
            return
        }
        isRefreshing = true
        defer { isRefreshing = false }
        do {
            let updated = try await FollowProfileService.ingest(url: url, in: modelContext)
            if updated.creator == nil { updated.creator = creator }
            try? modelContext.save()
            toast = "主页资料已刷新"
        } catch {
            toast = error.localizedDescription
        }
    }

    private func generateRemark() async {
        do {
            let suggestion = try await AIAccountAssistant.suggestRemark(for: creator, items: items)
            let trimmed = suggestion.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else {
                toast = "AI 没有给出建议"
                return
            }
            remarkSuggestion = RemarkSuggestion(localNote: creator.displayNote, suggestedNote: trimmed)
        } catch {
            toast = error.localizedDescription
        }
    }

    private func applySuggestedRemark() {
        guard let suggestion = remarkSuggestion else { return }
        let trimmed = suggestion.suggestedNote.trimmingCharacters(in: .whitespacesAndNewlines)
        creator.note = trimmed.isEmpty ? nil : trimmed
        creator.updatedAt = Date()
        try? modelContext.save()
        remarkSuggestion = nil
        toast = "已采用 AI 建议备注"
    }
}

private struct CreatorItemRow: View {
    let item: LibraryItem
    let onUnlink: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            NavigationLink(value: item) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(item.title)
                        .font(.subheadline)
                        .lineLimit(2)
                    Text("\(item.sourceEnum.displayName) · \(item.kindEnum.displayName)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            Button(action: onUnlink) {
                Image(systemName: "link.badge.xmark")
            }
            .buttonStyle(.borderless)
            .font(.caption)
            .accessibilityLabel("取消关联")
        }
    }
}

private struct CreatorAccountRow: View {
    let account: FollowedAccount
    let profileURL: URL?
    let isRefreshing: Bool
    let onSplit: () -> Void
    let onEdit: () -> Void
    let onCopy: () -> Void
    let onRefresh: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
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
            if let uniqueID = account.uniqueID, !uniqueID.isEmpty {
                Text("唯一号：\(uniqueID)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            if let remark = account.remark, !remark.isEmpty {
                Text("备注：\(remark)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            actions
        }
        .padding(.vertical, 3)
    }

    private var actions: some View {
        HStack(spacing: 12) {
            if let url = profileURL {
                Link("打开主页", destination: url)
                    .font(.caption)
                Button("复制") {
                    UIPasteboard.general.string = url.absoluteString
                    onCopy()
                }
                .font(.caption)
                Button("刷新", action: onRefresh)
                    .font(.caption)
                    .disabled(isRefreshing)
            }
            Button("移出创作者", action: onSplit)
                .font(.caption)
            Button("编辑", action: onEdit)
                .font(.caption)
        }
    }
}

private struct AccountEditView: View {
    @Environment(\.modelContext) private var modelContext
    @Bindable var account: FollowedAccount

    var body: some View {
        NavigationStack {
            Form {
                Section("账号") {
                    LabeledContent("平台", value: account.platformEnum.displayName)
                    TextField("名称", text: $account.displayName)
                    TextField("ID", text: $account.platformUserId)
                    TextField("唯一号", text: uniqueIDBinding)
                    TextField("主页链接", text: profileURLBinding)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                }
                Section("本地信息") {
                    TextField("备注", text: remarkBinding)
                    TextField("分组", text: groupNameBinding)
                }
            }
            .navigationTitle("编辑账号")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") {
                        try? modelContext.save()
                    }
                }
            }
        }
    }

    private var uniqueIDBinding: Binding<String> {
        Binding(
            get: { account.uniqueID ?? "" },
            set: { account.uniqueID = $0.isEmpty ? nil : $0 }
        )
    }

    private var profileURLBinding: Binding<String> {
        Binding(
            get: { account.profileURLString ?? "" },
            set: { account.profileURLString = $0.isEmpty ? nil : $0 }
        )
    }

    private var remarkBinding: Binding<String> {
        Binding(
            get: { account.remark ?? "" },
            set: { account.remark = $0.isEmpty ? nil : $0 }
        )
    }

    private var groupNameBinding: Binding<String> {
        Binding(
            get: { account.groupName ?? "" },
            set: { account.groupName = $0.isEmpty ? nil : $0 }
        )
    }
}
