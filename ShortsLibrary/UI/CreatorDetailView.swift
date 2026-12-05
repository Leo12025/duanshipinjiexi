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
    @State private var aiRemark: String?
    @State private var toast: String?

    private var items: [LibraryItem] {
        allItems.filter { !$0.isTrashed && $0.creator?.id == creator.id }
    }

    private var savedItemsSection: some View {
        Section {
            if items.isEmpty {
                Text("还没有关联到本地内容")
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

    private func unlink(_ item: LibraryItem) {
        guard item.creator?.id == creator.id else { return }
        CreatorRepository.unlink(item: item, from: creator, in: modelContext)
        try? modelContext.save()
        toast = "已取消与该创作者的关联，本地内容已保留"
    }

    private var creatorMergeSheet: some View {
        var view = AccountMergeView { target in
            mergeCreator(into: target)
        }
        view.excluding = creator
        return view
    }

    private func mergeCreator(into target: Creator) {
        CreatorRepository.merge(creator, into: target, in: modelContext)
        try? modelContext.save()
        dismiss()
    }

    var body: some View {
        List {
            Section("资料") {
                TextField("备注", text: Binding(
                    get: { creator.note ?? "" },
                    set: { creator.note = $0.isEmpty ? nil : $0 }
                ))
                if !creator.aliases.isEmpty {
                    LabeledContent("别名", value: creator.aliases.joined(separator: " / "))
                }
                LabeledContent("更新于", value: creator.updatedAt.formatted(date: .abbreviated, time: .shortened))
            }

            Section("平台账号（\(creator.accounts.count)）") {
                ForEach(creator.accounts) { account in
                    CreatorAccountRow(
                        account: account,
                        profileURL: canonicalURL(for: account),
                        isRefreshing: isRefreshing,
                        onSplit: { splitAccount = account },
                        onEdit: { editingAccount = account },
                        onCopy: { toast = "主页链接已复制" },
                        onRefresh: { Task { await refresh(account) } }
                    )
                }
            }

            savedItemsSection

            Section("整理") {
                Button("合并到其他创作者") { showingCreatorMerge = true }
                Text("合并会转移账号与视频，并保留目标创作者的备注。拆分可在平台账号中点击“移出创作者”，单条视频可点击“取消关联”。")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }

            Section("AI") {
                Button("AI 补充备注") {
                    Task { await generateRemark() }
                }
                .disabled(!AISettings.accountAssistEnabled || !AISettings.allowUpload)
                if !AISettings.accountAssistEnabled || !AISettings.allowUpload {
                    Text("需先在「我的」→「AI 解析设置」中开启账号识别辅助并允许上传")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .navigationTitle(creator.name)
        .navigationDestination(for: LibraryItem.self) { item in
            ItemDetailView(item: item)
        }
        .sheet(item: $editingAccount) { account in
            AccountEditView(account: account)
        }
        .sheet(isPresented: $showingCreatorMerge) { creatorMergeSheet }
        .alert("AI 备注建议", isPresented: Binding(
            get: { aiRemark != nil },
            set: { if !$0 { aiRemark = nil } }
        )) {
            Button("取消", role: .cancel) {}
            Button("采用") {
                if let aiRemark {
                    creator.note = aiRemark
                    creator.updatedAt = Date()
                }
            }
        } message: {
            Text(aiRemark ?? "")
        }
        .alert("提示", isPresented: Binding(
            get: { toast != nil },
            set: { if !$0 { toast = nil } }
        )) {
            Button("好的", role: .cancel) {}
        } message: {
            Text(toast ?? "")
        }
        .confirmationDialog("移出创作者？", isPresented: Binding(
            get: { splitAccount != nil },
            set: { if !$0 { splitAccount = nil } }
        ), titleVisibility: .visible) {
            Button("移出并新建创作者", role: .destructive) {
                if let splitAccount {
                    let separated = CreatorRepository.split(account: splitAccount, from: creator, in: modelContext)
                    try? modelContext.save()
                    toast = "已拆分到「\(separated.name)」"
                    self.splitAccount = nil
                }
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("该账号及通过它关联的视频会移动到一个新的创作者，原创作者会保留其他账号与资料。")
        }
        .task { refreshStoredProfileURLs() }
        .onDisappear { try? modelContext.save() }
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
            if suggestion.isEmpty {
                toast = "AI 没有给出建议"
            } else {
                aiRemark = suggestion
            }
        } catch {
            toast = error.localizedDescription
        }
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
                    TextField("唯一号", text: Binding(
                        get: { account.uniqueID ?? "" },
                        set: { account.uniqueID = $0.isEmpty ? nil : $0 }
                    ))
                    TextField("主页链接", text: Binding(
                        get: { account.profileURLString ?? "" },
                        set: { account.profileURLString = $0.isEmpty ? nil : $0 }
                    ))
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                }
                Section("本地信息") {
                    TextField("备注", text: Binding(
                        get: { account.remark ?? "" },
                        set: { account.remark = $0.isEmpty ? nil : $0 }
                    ))
                    TextField("分组", text: Binding(
                        get: { account.groupName ?? "" },
                        set: { account.groupName = $0.isEmpty ? nil : $0 }
                    ))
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
}
