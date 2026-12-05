import SwiftUI
import SwiftData

struct PostParseLinkView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss

    let candidateIDs: [UUID]
    let itemID: UUID?

    @State private var candidates: [PendingAccountCandidate] = []
    @State private var mergeCandidate: AccountCandidate?
    @State private var showingMerge = false
    @State private var aiResults: [AccountCandidate] = []
    @State private var localSuggestions: [AccountCandidate] = []
    @State private var aiMessage: String?
    @State private var isThinking = false
    @State private var toast: String?

    init(candidateIDs: [UUID], itemID: UUID? = nil) {
        self.candidateIDs = candidateIDs
        self.itemID = itemID
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    if candidates.isEmpty {
                        Text("没有待关联的账号候选")
                            .foregroundStyle(.secondary)
                    }
                    ForEach(candidates) { pending in
                        candidateRow(AccountCandidate(pending))
                    }
                } header: {
                    Text("作者候选")
                } footer: {
                    Text("精确 ID 命中会自动关联；这里只处理名称或头像相似等需要确认的候选。")
                }

                if !localSuggestions.isEmpty {
                    Section {
                        ForEach(localSuggestions) { candidate in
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
                                    Button("关联到此账号") { link(candidate) }
                                        .buttonStyle(.borderedProminent)
                                        .font(.caption)
                                    Button("不是同一人") {
                                        AccountLinkingService.recordNotLinked(candidate: candidate, in: modelContext)
                                        localSuggestions.removeAll { $0.dedupeKey == candidate.dedupeKey }
                                    }
                                    .font(.caption)
                                }
                            }
                        }
                    } header: {
                        Text("本地相似账号")
                    } footer: {
                        Text("按昵称、头像和备注在本地账号中查找，置信度达到 70% 才会列出；不会自动关联。")
                    }
                }

                if !aiResults.isEmpty {
                    Section("AI 建议") {
                        ForEach(aiResults) { candidate in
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
                                Button("使用此建议关联") { use(candidate) }
                                    .buttonStyle(.bordered)
                                    .font(.caption)
                            }
                        }
                    }
                }

                if let aiMessage {
                    Section {
                        Text(aiMessage)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .navigationTitle("关联创作者")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }
                }
            }
            .sheet(isPresented: $showingMerge) {
                if let mergeCandidate {
                    AccountMergeView { creator in
                        merge(mergeCandidate, into: creator)
                        showingMerge = false
                    }
                }
            }
            .alert("提示", isPresented: Binding(
                get: { toast != nil },
                set: { if !$0 { toast = nil } }
            )) {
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

    @ViewBuilder
    private func candidateRow(_ candidate: AccountCandidate) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(candidate.displayName)
                    .font(.subheadline.weight(.semibold))
                Spacer()
                Text("\(candidate.confidence)%")
                    .font(.caption)
                    .foregroundStyle(.orange)
            }
            Text("\(candidate.platform.displayName) · \(candidate.platformUserId)")
                .font(.caption)
                .foregroundStyle(.secondary)
            Text(candidate.reason)
                .font(.caption)
                .foregroundStyle(.secondary)

            HStack(spacing: 8) {
                if candidate.isNameOnly {
                    Button("合并到已有用户") {
                        mergeCandidate = candidate
                        showingMerge = true
                    }
                    .buttonStyle(.borderedProminent)
                    .font(.caption)
                } else {
                    Button("关联") { link(candidate) }
                        .buttonStyle(.borderedProminent)
                        .font(.caption)
                    Button("合并到已有用户") {
                        mergeCandidate = candidate
                        showingMerge = true
                    }
                    .buttonStyle(.bordered)
                    .font(.caption)
                }
                Button("AI 判断") {
                    Task { await askAI(for: candidate) }
                }
                .buttonStyle(.bordered)
                .font(.caption)
                .disabled(isThinking || !AISettings.accountAssistEnabled || !AISettings.allowUpload)
            }
            HStack(spacing: 8) {
                Button("不是同一人") {
                    AccountLinkingService.recordNotLinked(candidate: candidate, in: modelContext)
                    reload()
                }
                .font(.caption)
                Button("跳过") {
                    AccountLinkingService.skip(candidate: candidate, in: modelContext)
                    reload()
                }
                .font(.caption)
            }
        }
        .padding(.vertical, 4)
    }

    private func reload() {
        let all = (try? modelContext.fetch(FetchDescriptor<PendingAccountCandidate>(
            sortBy: [SortDescriptor(\.createdAt, order: .reverse)]
        ))) ?? []
        candidates = all.filter { pending in
            guard pending.isPending else { return false }
            if !candidateIDs.isEmpty, !candidateIDs.contains(pending.id) { return false }
            if let itemID, pending.itemID != itemID { return false }
            return true
        }
    }

    private func loadLocalSuggestions() async {
        var best: [String: AccountCandidate] = [:]
        for pending in candidates {
            let results = await AccountLinkingService.suggestions(
                for: AccountCandidate(pending),
                in: modelContext
            )
            for result in results {
                let key = result.dedupeKey
                if let existing = best[key], existing.confidence >= result.confidence { continue }
                best[key] = result
            }
        }
        localSuggestions = best.values.sorted { $0.confidence > $1.confidence }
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
            toast = "仅凭名称不能新建平台账号，请合并到已有用户"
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
            let results = try await AIAccountAssistant.suggest(candidate: candidate, localCreators: creators)
            aiResults = results
            if results.isEmpty { aiMessage = "AI 没有找到更可靠的匹配，请手动选择。" }
        } catch {
            aiMessage = error.localizedDescription
        }
    }
}
