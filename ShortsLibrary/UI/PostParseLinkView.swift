import SwiftUI
import SwiftData

struct PostParseLinkView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss

    let candidateIDs: [UUID]
    let itemID: UUID?

    @State private var candidates: [PendingAccountCandidate] = []
    @State private var profileFetches: [PendingAccountCandidate] = []
    @State private var isFetchingProfile = false
    @State private var mergeCandidate: AccountCandidate?
    @State private var showingMerge = false
    @State private var showingBatchMerge = false
    @State private var aiResults: [AccountCandidate] = []
    @State private var localSuggestions: [LocalSuggestion] = []
    @State private var aiMessage: String?
    @State private var isThinking = false
    @State private var toast: String?

    private struct LocalSuggestion: Identifiable {
        let candidate: AccountCandidate
        let creatorID: UUID?

        var id: UUID { candidate.id }
    }

    init(candidateIDs: [UUID], itemID: UUID? = nil) {
        self.candidateIDs = candidateIDs
        self.itemID = itemID
    }

    var body: some View {
        NavigationStack {
            List {
                candidatesSection
                if !profileFetches.isEmpty {
                    profileFetchSection
                }
                if !localSuggestions.isEmpty {
                    localSuggestionsSection
                }
                if !aiResults.isEmpty {
                    aiSuggestionsSection
                }
                if aiMessage != nil {
                    aiMessageSection
                }
            }
            .navigationTitle("关联创作者")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Menu {
                        Button("合并全部到创作者") { showingBatchMerge = true }
                        Button("忽略全部", role: .destructive) { ignoreAll() }
                    } label: {
                        Label("批量", systemImage: "square.stack.3d.down.right")
                    }
                    .disabled(candidates.isEmpty && profileFetches.isEmpty)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }
                }
            }
            .sheet(isPresented: $showingMerge) {
                mergeSheet
            }
            .sheet(isPresented: $showingBatchMerge) {
                AccountMergeView { creator in
                    let all = (candidates + profileFetches).map(AccountCandidate.init)
                    AccountLinkingService.batchMerge(candidates: all, into: creator, in: modelContext)
                    showingBatchMerge = false
                    reload()
                    toast = "已合并 \(all.count) 个候选到「\(creator.name)」"
                }
            }
            .alert("提示", isPresented: toastBinding) {
                Button("好的", role: .cancel) {}
            } message: {
                Text(toast ?? "")
            }
            .task {
                reload()
                await loadLocalSuggestions()
            }
        }
    }

    private var candidatesSection: some View {
        Section {
            if candidates.isEmpty {
                Text("没有待关联的账号候选")
                    .foregroundStyle(.secondary)
            } else {
                ForEach(candidates) { pending in
                    candidateRow(AccountCandidate(pending))
                }
            }
        } header: {
            Text("账号候选")
        } footer: {
            Text("精确 ID 命中会自动关联；这里只处理名称或头像相似等需要确认的候选。")
        }
    }

    private var profileFetchSection: some View {
        Section {
            ForEach(profileFetches) { pending in
                ProfileFetchRow(
                    pending: pending,
                    isWorking: isFetchingProfile,
                    onIngest: { ingestProfile(pending) },
                    onSkip: { skipProfileFetch(pending) }
                )
            }
        } header: {
            Text("创作者主页")
        } footer: {
            Text("视频页解析到了作者主页。确认后才会解析主页并保存为长期创作者资料。")
        }
    }

    private var localSuggestionsSection: some View {
        Section {
            ForEach(localSuggestions) { suggestion in
                localSuggestionRow(suggestion)
            }
        } header: {
            Text("本地相似账号")
        } footer: {
            Text("按昵称、头像和备注在本地账号中查找，置信度达到 70% 才会列出；不会自动关联。")
        }
    }

    private var aiSuggestionsSection: some View {
        Section("AI 建议") {
            ForEach(aiResults) { candidate in
                aiSuggestionRow(candidate)
            }
        }
    }

    private var aiMessageSection: some View {
        Section {
            Text(aiMessage ?? "")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    @ViewBuilder
    private var mergeSheet: some View {
        if let mergeCandidate {
            AccountMergeView { creator in
                merge(mergeCandidate, into: creator)
                showingMerge = false
            }
        }
    }

    private var toastBinding: Binding<Bool> {
        Binding(
            get: { toast != nil },
            set: { if !$0 { toast = nil } }
        )
    }

    private var isAIDisabled: Bool {
        isThinking || !AISettings.accountAssistEnabled || !AISettings.allowUpload
    }

    @ViewBuilder
    private func candidateRow(_ candidate: AccountCandidate) -> some View {
        CandidateRow(
            candidate: candidate,
            onLink: { link(candidate) },
            onMerge: { presentMerge(candidate) },
            onAskAI: { startAI(for: candidate) },
            onNotLinked: { rejectCandidate(candidate) },
            onSkip: { skipCandidate(candidate) },
            isAIDisabled: isAIDisabled
        )
    }

    @ViewBuilder
    private func localSuggestionRow(_ suggestion: LocalSuggestion) -> some View {
        LocalSuggestionRow(
            candidate: suggestion.candidate,
            onLink: { link(suggestion.candidate) },
            onNotLinked: { rejectLocalSuggestion(suggestion) }
        )
    }

    @ViewBuilder
    private func aiSuggestionRow(_ candidate: AccountCandidate) -> some View {
        AISuggestionRow(candidate: candidate) {
            use(candidate)
        }
    }

    private func presentMerge(_ candidate: AccountCandidate) {
        mergeCandidate = candidate
        showingMerge = true
    }

    private func startAI(for candidate: AccountCandidate) {
        Task { await askAI(for: candidate) }
    }

    private func rejectCandidate(_ candidate: AccountCandidate) {
        AccountLinkingService.recordNotLinked(candidate: candidate, in: modelContext)
        reload()
    }

    private func rejectLocalSuggestion(_ suggestion: LocalSuggestion) {
        AccountLinkingService.recordNotLinked(
            candidate: suggestion.candidate,
            creatorID: suggestion.creatorID,
            in: modelContext
        )
        localSuggestions.removeAll { $0.id == suggestion.id }
    }

    private func skipCandidate(_ candidate: AccountCandidate) {
        AccountLinkingService.skip(candidate: candidate, in: modelContext)
        reload()
    }

    @MainActor
    private func ingestProfile(_ pending: PendingAccountCandidate) {
        guard !isFetchingProfile else { return }

        let candidate = AccountCandidate(pending)
        let pendingID = candidate.id
        let itemID = candidate.itemID
        let urlString = candidate.profileURLString?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard let url = URL(string: urlString),
              let parser = ProfileParserRegistry.parser(for: url),
              ProfileURLBuilder.isAllowed(url, for: parser.source) else {
            toast = "主页链接无效或暂不支持该平台"
            return
        }

        isFetchingProfile = true
        Task { @MainActor in
            defer { isFetchingProfile = false }
            do {
                let account = try await FollowProfileService.ingest(url: url, in: modelContext)

                if let itemID {
                    let items = (try? modelContext.fetch(FetchDescriptor<LibraryItem>())) ?? []
                    if let item = items.first(where: { $0.id == itemID }) {
                        CreatorRepository.link(
                            item: item,
                            to: account,
                            confidence: 100,
                            source: "profileFetch",
                            in: modelContext
                        )
                    }
                }

                let allPending = (try? modelContext.fetch(FetchDescriptor<PendingAccountCandidate>())) ?? []
                for stored in allPending where stored.id == pendingID {
                    stored.status = "resolved"
                }
                try? modelContext.save()
                reload()
                toast = "已保存主页并关联视频：\(account.displayName)"
            } catch {
                toast = error.localizedDescription
            }
        }
    }

    private func skipProfileFetch(_ pending: PendingAccountCandidate) {
        AccountLinkingService.skip(candidate: AccountCandidate(pending), in: modelContext)
        reload()
    }

    private func ignoreAll() {
        let all = (candidates + profileFetches).map(AccountCandidate.init)
        for candidate in all {
            AccountLinkingService.skip(candidate: candidate, in: modelContext)
        }
        reload()
        toast = "已忽略 \(all.count) 个候选"
    }

    private func reload() {
        let all = (try? modelContext.fetch(FetchDescriptor<PendingAccountCandidate>(
            sortBy: [SortDescriptor(\.createdAt, order: .reverse)]
        ))) ?? []
        let visible = all.filter { pending in
            guard pending.isPending else { return false }
            if !candidateIDs.isEmpty, !candidateIDs.contains(pending.id) { return false }
            if let itemID, pending.itemID != itemID { return false }
            return true
        }
        candidates = visible.filter { $0.source != "profileFetch" }
        profileFetches = visible.filter { $0.source == "profileFetch" }
    }

    private func loadLocalSuggestions() async {
        var best: [String: LocalSuggestion] = [:]
        for pending in candidates {
            let results = await AccountLinkingService.suggestions(
                for: AccountCandidate(pending),
                in: modelContext
            )
            for result in results {
                if let existing = best[result.dedupeKey], existing.candidate.confidence >= result.confidence {
                    continue
                }
                let creatorID = CreatorRepository.findAccount(for: result, in: modelContext)?.creator?.id
                best[result.dedupeKey] = LocalSuggestion(candidate: result, creatorID: creatorID)
            }
        }
        localSuggestions = best.values.sorted { $0.candidate.confidence > $1.candidate.confidence }
    }

    private func item(for candidate: AccountCandidate) -> LibraryItem? {
        guard let id = candidate.itemID else { return nil }
        let predicate = #Predicate<LibraryItem> { $0.id == id }
        return (try? modelContext.fetch(FetchDescriptor(predicate: predicate)))?.first
    }

    private func link(_ candidate: AccountCandidate) {
        guard let item = item(for: candidate) else {
            toast = "找不到对应的本地视频"
            return
        }
        guard AccountLinkingService.link(candidate: candidate, to: item, in: modelContext) != nil else {
            toast = "仅凭名称不能新建平台账号，请合并到已有创作者"
            return
        }
        reload()
        dismiss()
    }

    private func merge(_ candidate: AccountCandidate, into creator: Creator) {
        guard let item = item(for: candidate) else {
            toast = "找不到对应的本地视频"
            return
        }
        AccountLinkingService.merge(candidate: candidate, into: creator, item: item, in: modelContext)
        reload()
        dismiss()
    }

    private func use(_ candidate: AccountCandidate) {
        link(candidate)
    }

    private func askAI(for candidate: AccountCandidate) async {
        isThinking = true
        aiMessage = nil
        defer { isThinking = false }
        do {
            let creators = (try? modelContext.fetch(FetchDescriptor<Creator>())) ?? []
            let results = try await AIAccountAssistant.suggest(
                candidate: candidate,
                localCreators: creators,
                allowedUserIDs: allowedUserIDsForAI()
            )
            aiResults = results
            if results.isEmpty { aiMessage = "AI 没有找到更可靠的匹配，请手动选择。" }
        } catch {
            aiMessage = error.localizedDescription
        }
    }

    private func allowedUserIDsForAI() -> Set<String> {
        let accounts = (try? modelContext.fetch(FetchDescriptor<FollowedAccount>())) ?? []
        var ids = Set<String>()
        for account in accounts {
            if !account.platformUserId.isEmpty { ids.insert(account.platformUserId) }
            if let secUserID = account.secUserId, !secUserID.isEmpty { ids.insert(secUserID) }
            if let uniqueID = account.uniqueID, !uniqueID.isEmpty { ids.insert(uniqueID) }
        }
        return ids
    }
}

private struct ProfileFetchRow: View {
    let pending: PendingAccountCandidate
    let isWorking: Bool
    let onIngest: () -> Void
    let onSkip: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(pending.displayName)
                .font(.subheadline.weight(.semibold))
            Text(pending.profileURLString ?? "")
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
            Text(pending.reason)
                .font(.caption)
                .foregroundStyle(.secondary)
            HStack(spacing: 8) {
                Button("解析并保存主页", action: onIngest)
                    .buttonStyle(.borderedProminent)
                    .font(.caption)
                    .disabled(isWorking)
                Button("跳过", action: onSkip)
                    .font(.caption)
            }
        }
        .padding(.vertical, 4)
    }
}

private struct CandidateRow: View {
    let candidate: AccountCandidate
    let onLink: () -> Void
    let onMerge: () -> Void
    let onAskAI: () -> Void
    let onNotLinked: () -> Void
    let onSkip: () -> Void
    let isAIDisabled: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            header
            Text("\(candidate.platform.displayName) · \(candidate.platformUserId)")
                .font(.caption)
                .foregroundStyle(.secondary)
            Text(candidate.reason)
                .font(.caption)
                .foregroundStyle(.secondary)
            actions
            secondaryActions
        }
        .padding(.vertical, 4)
    }

    private var header: some View {
        HStack {
            Text(candidate.displayName)
                .font(.subheadline.weight(.semibold))
            Spacer()
            Text("\(candidate.confidence)%")
                .font(.caption)
                .foregroundStyle(.orange)
        }
    }

    @ViewBuilder
    private var actions: some View {
        HStack(spacing: 8) {
            if candidate.isNameOnly {
                Button("合并到已有创作者", action: onMerge)
                    .buttonStyle(.borderedProminent)
                    .font(.caption)
            } else {
                Button("关联到该平台账号", action: onLink)
                    .buttonStyle(.borderedProminent)
                    .font(.caption)
                Button("合并到已有创作者", action: onMerge)
                    .buttonStyle(.bordered)
                    .font(.caption)
            }
            Button("AI 判断", action: onAskAI)
                .buttonStyle(.bordered)
                .font(.caption)
                .disabled(isAIDisabled)
        }
    }

    private var secondaryActions: some View {
        HStack(spacing: 8) {
            Button("不是同一人", action: onNotLinked)
                .font(.caption)
            Button("跳过，以后再说", action: onSkip)
                .font(.caption)
        }
    }
}

private struct LocalSuggestionRow: View {
    let candidate: AccountCandidate
    let onLink: () -> Void
    let onNotLinked: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(candidate.displayName)
                .font(.subheadline.weight(.semibold))
            Text("\(candidate.platform.displayName) · \(candidate.platformUserId)")
                .font(.caption)
                .foregroundStyle(.secondary)
            Text(candidate.reason)
                .font(.caption)
                .foregroundStyle(.secondary)
            HStack(spacing: 8) {
                Button("关联到该平台账号", action: onLink)
                    .buttonStyle(.borderedProminent)
                    .font(.caption)
                Button("不是同一人", action: onNotLinked)
                    .font(.caption)
            }
        }
    }
}

private struct AISuggestionRow: View {
    let candidate: AccountCandidate
    let onUse: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(candidate.displayName)
                Spacer()
                Text("\(candidate.confidence)%")
                    .font(.caption)
                    .foregroundStyle(.orange)
            }
            Text(candidate.reason)
                .font(.caption)
                .foregroundStyle(.secondary)
            Button("采用此建议关联", action: onUse)
                .buttonStyle(.bordered)
                .font(.caption)
        }
    }
}
