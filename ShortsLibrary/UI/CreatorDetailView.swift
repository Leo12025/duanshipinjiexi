import SwiftUI
import SwiftData
import UIKit

struct CreatorDetailView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss

    @Bindable var creator: Creator
    @Binding var path: NavigationPath
    @Query(sort: \LibraryItem.createdAt, order: .reverse) private var allItems: [LibraryItem]

    @State private var editingAccount: FollowedAccount?
    @State private var splitAccount: FollowedAccount?
    @State private var showingCreatorMerge = false
    @State private var isRefreshing = false
    @State private var isSyncingWorks = false
    @State private var remarkSuggestion: RemarkSuggestion?
    @State private var verificationRequest: VerificationRequest?
    @State private var verificationAttempted = false
    @State private var previewURL: URL?
    @State private var toast: String?

    private struct VerificationRequest: Identifiable {
        let id = UUID()
        let url: URL
        let accountID: UUID
    }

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

    private var profileHeader: some View {
        VStack(spacing: 10) {
            ZStack(alignment: .bottomLeading) {
                if let cover = creator.selectedCoverItem {
                    MediaThumbnail(item: cover)
                        .opacity(0.62)
                } else {
                    LinearGradient(
                        colors: [Color.accentColor.opacity(0.34), Color.accentColor.opacity(0.08)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                }
                LinearGradient(
                    colors: [Color.clear, Color.black.opacity(0.42)],
                    startPoint: .center,
                    endPoint: .bottom
                )
                VStack(alignment: .leading, spacing: 6) {
                    Text(creator.name)
                        .font(.title2.weight(.bold))
                        .foregroundStyle(.white)
                        .shadow(radius: 2)
                    if !creator.displayNote.isEmpty {
                        Text(creator.displayNote)
                            .font(.caption)
                            .foregroundStyle(.white.opacity(0.82))
                            .lineLimit(2)
                    }
                    HStack(spacing: 8) {
                        ForEach(creator.accounts.prefix(4)) { account in
                            PlatformBadge(source: account.platformEnum)
                        }
                        Text("\(creator.accounts.count) 平台 · \(items.count) 作品")
                            .font(.caption2.weight(.medium))
                            .foregroundStyle(.white.opacity(0.9))
                    }
                }
                .padding(14)
            }
            .frame(height: 164)
            .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay(alignment: .topTrailing) {
                CreatorAvatarView(
                    name: creator.name,
                    avatarURLString: creator.preferredAvatarURLString
                )
                .frame(width: 58, height: 58)
                .overlay {
                    Circle().stroke(Color.white.opacity(0.75), lineWidth: 2)
                }
                .shadow(radius: 4)
                .padding(12)
            }
        }
        .listRowInsets(EdgeInsets(top: 8, leading: 12, bottom: 8, trailing: 12))
        .listRowBackground(Color.clear)
    }

    private var profileSection: some View {
        Section("资料") {
            TextField("备注", text: noteBinding)
            coverMenu
            if !creator.aliases.isEmpty {
                LabeledContent("别名", value: creator.aliases.joined(separator: " / "))
            }
            LabeledContent("更新于", value: creator.updatedAt.formatted(date: .abbreviated, time: .shortened))
        }
    }

    private var coverMenu: some View {
        Menu {
            Button {
                clearCover()
            } label: {
                Label("显示头像", systemImage: creator.coverItemID == nil ? "checkmark" : "person.crop.circle")
            }
            ForEach(items) { item in
                Button {
                    setCover(item)
                } label: {
                    Label(item.title, systemImage: creator.coverItemID == item.id ? "checkmark" : "photo")
                }
            }
        } label: {
            HStack {
                Text("封面")
                Spacer()
                Text(coverLabel)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                Image(systemName: "chevron.up.chevron.down")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var coverLabel: String {
        creator.selectedCoverItem?.title ?? "头像"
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
                    onOpenInApp: { previewURL = canonicalURL(for: account) },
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
                LazyVGrid(
                    columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)],
                    spacing: 12
                ) {
                    ForEach(items) { item in
                        Button {
                            path.append(item)
                        } label: {
                            CreatorWorkCard(item: item, isCover: creator.coverItemID == item.id)
                        }
                        .buttonStyle(.plain)
                        .contextMenu {
                            Button {
                                setCover(item)
                            } label: {
                                Label("设为封面", systemImage: "photo")
                            }
                            Button("取消关联", role: .destructive) { unlink(item) }
                        }
                    }
                }
            }
        } header: {
            HStack {
                Text("本地保存（\(items.count)）")
                Spacer()
                Button {
                    Task { await syncWorks() }
                } label: {
                    if isSyncingWorks {
                        ProgressView()
                            .controlSize(.small)
                    } else {
                        Label("同步作品", systemImage: "arrow.triangle.2.circlepath")
                    }
                }
                .buttonStyle(.borderless)
                .font(.caption)
                .disabled(isSyncingWorks)
            }
        }
    }

    private var organizationSection: some View {
        Section("整理") {
            Button("合并到其他创作者") { showingCreatorMerge = true }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .tint(.primary)
            Button("清除不再提示记录") { clearFeedback() }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .tint(.primary)
            Text("合并会转移账号与视频，并保留目标创作者的备注。拆分可在平台账号中点击“移出创作者”，单条视频可点击“取消关联”。")
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
    }

    private var aiSection: some View {
        Section("AI") {
            Button("AI 补充资料") { Task { await generateRemark() } }
                .disabled(Self.aiDisabled)
                .buttonStyle(.bordered)
                .controlSize(.small)
                .tint(.primary)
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
            profileHeader
            profileSection
            accountsSection
            savedItemsSection
            organizationSection
            aiSection
        }
        .navigationTitle(creator.name)
            .navigationDestination(for: LibraryItem.self) { item in
                ItemDetailView(item: item, path: $path)
            }
        .sheet(item: $editingAccount) { account in
            AccountEditView(account: account)
        }
        .sheet(isPresented: $showingCreatorMerge) {
            creatorMergeSheet
        }
        .sheet(item: $verificationRequest) { request in
            VerificationWebView(
                url: request.url,
                onCancel: {
                    verificationRequest = nil
                    verificationAttempted = false
                },
                onDone: { finishVerification(with: $0, request: request) }
            )
        }
        .sheet(isPresented: Binding(
            get: { previewURL != nil },
            set: { if !$0 { previewURL = nil } }
        )) {
            if let previewURL {
                VerificationWebView(
                    url: previewURL,
                    onCancel: { self.previewURL = nil },
                    onDone: { _ in self.previewURL = nil },
                    title: "网页预览",
                    doneTitle: "完成"
                )
            }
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
        if creator.coverItemID == item.id { creator.coverItemID = nil }
        CreatorRepository.unlink(item: item, from: creator, in: modelContext)
        try? modelContext.save()
        toast = "已取消与该创作者的关联，视频/图文已保留"
    }

    private func setCover(_ item: LibraryItem) {
        guard item.creator?.id == creator.id else { return }
        creator.coverItemID = item.id
        creator.updatedAt = Date()
        try? modelContext.save()
        toast = "已将「\(item.title)」设为封面"
    }

    private func clearCover() {
        guard creator.coverItemID != nil else { return }
        creator.coverItemID = nil
        creator.updatedAt = Date()
        try? modelContext.save()
        toast = "已恢复显示创作者头像"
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

    @MainActor
    private func syncWorks() async {
        guard let account = creator.accounts.first(where: { $0.platformEnum != .wechatChannels }) else {
            toast = "请先添加可同步的平台账号"
            return
        }
        isSyncingWorks = true
        defer { isSyncingWorks = false }
        do {
            toast = try await AccountWorksService.sync(account: account, in: modelContext)
        } catch {
            toast = error.localizedDescription
        }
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
        if let coverItemID = creator.coverItemID,
           !items.contains(where: { $0.id == coverItemID && !$0.isTrashed }) {
            creator.coverItemID = nil
        }
        for account in creator.accounts {
            guard let url = canonicalURL(for: account),
                  account.profileURLString != url.absoluteString else { continue }
            account.profileURLString = url.absoluteString
        }
        try? modelContext.save()
    }

    @MainActor
    private func refresh(_ account: FollowedAccount) async {
        guard let url = canonicalURL(for: account) else {
            toast = "缺少可用的主页 ID，请先编辑账号"
            return
        }
        verificationAttempted = false
        if Self.needsInAppVerification(url) {
            verificationAttempted = true
            verificationRequest = VerificationRequest(url: url, accountID: account.id)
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
            if case AppError.verificationRequired = error, !verificationAttempted {
                verificationAttempted = true
                verificationRequest = VerificationRequest(url: url, accountID: account.id)
            } else {
                toast = error.localizedDescription
            }
        }
    }

    private static func needsInAppVerification(_ url: URL) -> Bool {
        let host = url.host()?.lowercased() ?? ""
        return host.contains("xiaohongshu") || host.contains("xhslink")
            || host.contains("douyin") || host.contains("iesdouyin")
    }

    @MainActor
    private func finishVerification(with result: WebViewRenderResult, request: VerificationRequest) {
        verificationRequest = nil
        verificationAttempted = false
        guard creator.accounts.contains(where: { $0.id == request.accountID }) else {
            toast = "账号已不存在，无法重试刷新"
            return
        }

        let parseURL: URL
        if ProfileParserRegistry.parser(for: result.url) != nil {
            parseURL = result.url
        } else if ProfileParserRegistry.parser(for: request.url) != nil {
            parseURL = request.url
        } else {
            toast = "主页链接无效，无法抓取"
            return
        }

        isRefreshing = true
        Task {
            defer { isRefreshing = false }
            do {
                let updated = try await FollowProfileService.ingest(
                    url: parseURL,
                    html: result.html,
                    capturedJSON: result.capturedJSON,
                    in: modelContext
                )
                if updated.creator == nil { updated.creator = creator }
                try? modelContext.save()
                toast = "主页资料已刷新"
            } catch {
                toast = error.localizedDescription
            }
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

private struct CreatorWorkCard: View {
    let item: LibraryItem
    let isCover: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ZStack(alignment: .topTrailing) {
                MediaThumbnail(item: item)
                if isCover {
                    Image(systemName: "star.fill")
                        .font(.caption)
                        .foregroundStyle(.yellow)
                        .padding(5)
                        .background(.black.opacity(0.45), in: Circle())
                        .padding(6)
                }
            }
            .frame(height: 92)
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))

            Text(item.title)
                .font(.caption.weight(.medium))
                .foregroundStyle(.primary)
                .lineLimit(2)
                .multilineTextAlignment(.leading)

            HStack(spacing: 6) {
                PlatformBadge(source: item.sourceEnum)
                Text(item.kindEnum.displayName)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                Spacer(minLength: 0)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(8)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
}

private struct CreatorAccountRow: View {
    let account: FollowedAccount
    let profileURL: URL?
    let isRefreshing: Bool
    let onSplit: () -> Void
    let onEdit: () -> Void
    let onCopy: () -> Void
    let onOpenInApp: () -> Void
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
            if let bio = account.bio, !bio.isEmpty {
                Text("简介：\(bio)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(3)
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
        LazyVGrid(
            columns: [GridItem(.adaptive(minimum: 72), spacing: 8, alignment: .leading)],
            alignment: .leading,
            spacing: 8
        ) {
            if let url = profileURL {
                Button("打开主页", action: onOpenInApp)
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
        .buttonStyle(.bordered)
        .controlSize(.small)
        .tint(.primary)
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
