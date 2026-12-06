import SwiftUI
import SwiftData
import UIKit

struct HomeView: View {
    @Environment(\.modelContext) private var modelContext
    @FocusState private var inputFocused: Bool

    @Binding var externalInput: URL?
    @Binding var selectedTab: Int

    @Query(sort: \LibraryItem.createdAt, order: .reverse)
    private var allItems: [LibraryItem]

    @Query(sort: \Creator.updatedAt, order: .reverse)
    private var allCreators: [Creator]

    @Query(sort: \PendingAccountCandidate.createdAt, order: .reverse)
    private var allCandidates: [PendingAccountCandidate]

    @ObservedObject private var queue = DownloadQueue.shared

    @State private var path = NavigationPath()
    @State private var inputText = ""
    @State private var parseMode: ParseMode = .auto
    @State private var recentSegment: RecentSegment = .media
    @State private var isParsing = false
    @State private var parseMessage: String?
    @State private var parseFailed = false
    @State private var existingItem: LibraryItem?
    @State private var savedProfileName: String?
    @State private var loginRequiredPlatform: PlatformLogin?
    @State private var showingQueue = false
    @State private var showingPostParse = false
    @State private var postParseIDs: [UUID] = []
    @State private var showingVerification = false
    @State private var verificationURL: URL?
    @State private var verificationInput: String?
    @State private var verificationAttempted = false

    private enum ParseMode: Equatable {
        case auto
        case profile
    }

    private enum RecentSegment: String, CaseIterable, Identifiable {
        case media
        case creators

        var id: String { rawValue }

        var title: String {
            switch self {
            case .media: return "视频/图文"
            case .creators: return "创作者"
            }
        }
    }

    private var trimmedInput: String {
        inputText.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var activeItems: [LibraryItem] {
        allItems.filter { !$0.isTrashed }
    }

    private var recentItems: [LibraryItem] {
        Array(activeItems.prefix(3))
    }

    private var recentCreators: [Creator] {
        Array(allCreators.prefix(3))
    }

    private var pendingCandidates: [PendingAccountCandidate] {
        allCandidates.filter(\.isPending)
    }

    private var pendingCandidateCount: Int {
        pendingCandidates.count
    }

    private var pendingCandidateIDs: [UUID] {
        pendingCandidates.map(\.id)
    }

    private var pendingCount: Int {
        queue.tasks.filter { $0.status == .pending || $0.status == .running }.count
    }

    private var runningTask: DownloadQueueTask? {
        queue.tasks.first { $0.status == .running }
    }

    private var detectedKind: DetectedLinkKind? {
        LinkIngestService.detectKind(in: trimmedInput)
    }

    private var canParse: Bool {
        guard !trimmedInput.isEmpty, !isParsing else { return false }
        if parseMode == .profile {
            return detectedKind?.isProfile == true
        }
        return true
    }

    private var primaryActionTitle: String {
        if parseMode == .profile {
            return detectedKind?.isProfile == true ? "解析并保存主页" : "解析创作者主页"
        }
        switch detectedKind {
        case .profile: return "解析并保存主页"
        case .media: return "解析并入队"
        case .none: return "解析链接"
        }
    }

    private var detectionText: String? {
        if trimmedInput.isEmpty { return nil }
        if parseMode == .profile {
            if let detectedKind, detectedKind.isProfile {
                return "已识别：\(detectedKind.displayName)"
            }
            return "主页模式：请粘贴创作者主页链接"
        }
        switch detectedKind {
        case .some(let kind):
            return "已识别：\(kind.displayName)"
        case .none:
            return "暂未识别到支持的链接"
        }
    }

    private var detectionIsError: Bool {
        guard !trimmedInput.isEmpty else { return false }
        if parseMode == .profile {
            return detectedKind?.isProfile != true
        }
        switch detectedKind {
        case .some: return false
        case .none: return true
        }
    }

    var body: some View {
        NavigationStack(path: $path) {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    header
                    parseCard
                    statusStrip
                    quickActions
                    recentSection
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
            }
            .background(Color(uiColor: .systemGroupedBackground))
            .toolbar(.hidden, for: .navigationBar)
            .navigationDestination(for: LibraryItem.self) { item in
                ItemDetailView(item: item, path: $path)
            }
            .navigationDestination(for: Creator.self) { creator in
                CreatorDetailView(creator: creator, path: $path)
            }
            .sheet(isPresented: $showingQueue) {
                DownloadQueueView()
            }
            .sheet(isPresented: $showingPostParse) {
                PostParseLinkView(candidateIDs: postParseIDs)
            }
            .sheet(isPresented: $showingVerification) {
                if let verificationURL {
                    VerificationWebView(
                        url: verificationURL,
                        onCancel: {
                            showingVerification = false
                            verificationAttempted = false
                        },
                        onDone: { result in
                            Task { await finishVerification(with: result) }
                        }
                    )
                }
            }
            .onAppear { consumeExternalInput() }
            .onChange(of: externalInput) { _, _ in consumeExternalInput() }
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("首页")
                .font(.largeTitle.bold())
            HStack(spacing: 6) {
                Text("视频/图文 \(activeItems.count)")
                Text("·")
                Text("创作者 \(allCreators.count)")
            }
            .font(.subheadline)
            .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.top, 8)
    }

    private var parseCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label("解析新内容", systemImage: "link.badge.plus")
                    .font(.headline)
                Spacer(minLength: 8)
                if parseMode == .profile {
                    Button("自动识别") { parseMode = .auto }
                        .font(.caption)
                }
            }

            HStack(spacing: 8) {
                Image(systemName: "link")
                    .foregroundStyle(.secondary)
                TextField(
                    parseMode == .profile
                        ? "粘贴创作者主页链接"
                        : "粘贴视频/图文或创作者主页链接",
                    text: $inputText
                )
                .textFieldStyle(.plain)
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
                .focused($inputFocused)
                .onSubmit { Task { await ingest() } }

                Button {
                    pasteFromClipboard(parseImmediately: false)
                } label: {
                    Image(systemName: "doc.on.clipboard")
                }
                .buttonStyle(.bordered)
                .accessibilityLabel("粘贴")
            }
            .padding(12)
            .background(.background, in: RoundedRectangle(cornerRadius: 12))
            .toolbar {
                ToolbarItem(placement: .keyboard) {
                    HStack {
                        Button("粘贴并解析") {
                            pasteFromClipboard(parseImmediately: true)
                        }
                        .disabled(isParsing)
                        Spacer()
                        Button("完成") { inputFocused = false }
                    }
                }
            }

            if let detectionText {
                Label(detectionText, systemImage: detectionIsError ? "questionmark.circle" : "checkmark.circle.fill")
                    .font(.caption)
                    .foregroundStyle(detectionIsError ? .orange : .green)
                    .lineLimit(2)
            }

            if let parseMessage {
                Text(parseMessage)
                    .font(.caption)
                    .foregroundStyle(parseFailed ? .red : .green)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Button {
                Task { await ingest() }
            } label: {
                HStack(spacing: 8) {
                    if isParsing {
                        ProgressView()
                            .frame(width: 18, height: 18)
                    }
                    Text(isParsing ? "解析中…" : primaryActionTitle)
                        .fontWeight(.semibold)
                }
                .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .disabled(!canParse)

            if let existingItem {
                HStack(spacing: 8) {
                    Text("这条已收藏，可重新下载最新资源")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer(minLength: 8)
                    Button("重新下载") {
                        LinkIngestService.redownload(item: existingItem, in: modelContext)
                        self.existingItem = nil
                        parseMessage = "已重新加入下载队列"
                        parseFailed = false
                    }
                    .buttonStyle(.bordered)
                    .font(.caption)
                }
            }

            if let savedProfileName {
                Button {
                    selectedTab = 2
                } label: {
                    HStack {
                        Label("已保存创作者：\(savedProfileName)", systemImage: "person.2.circle")
                        Spacer(minLength: 8)
                        Image(systemName: "chevron.right")
                            .font(.caption)
                            .foregroundStyle(.tertiary)
                    }
                    .font(.caption)
                }
                .buttonStyle(.plain)
            }

            if let platform = loginRequiredPlatform {
                Button("去登录 \(platform.displayName)") {
                    NotificationCenter.default.post(name: .openPlatformLogin, object: platform)
                    loginRequiredPlatform = nil
                }
                .buttonStyle(.bordered)
                .font(.caption)
            }
        }
        .padding(16)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18))
    }

    private var statusStrip: some View {
        HStack(spacing: 10) {
            Button {
                showingQueue = true
            } label: {
                HomeStatusTile(
                    title: "下载队列",
                    value: pendingCount > 0 ? "\(pendingCount) 项进行中" : "空闲",
                    systemImage: "arrow.down.circle",
                    tint: pendingCount > 0 ? .blue : .secondary,
                    progress: runningTask?.progress
                )
            }
            .buttonStyle(.plain)

            Button {
                openPendingCandidates()
            } label: {
                HomeStatusTile(
                    title: "待确认关联",
                    value: pendingCandidateCount > 0 ? "\(pendingCandidateCount) 项待确认" : "暂无待确认",
                    systemImage: "person.2",
                    tint: pendingCandidateCount > 0 ? .orange : .secondary
                )
            }
            .buttonStyle(.plain)
        }
    }

    private var quickActions: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("快捷入口")
                .font(.headline)

            HStack(spacing: 10) {
                HomeCompactAction(
                    title: "创作者主页",
                    systemImage: "person.2.circle",
                    tint: .purple
                ) {
                    parseMode = .profile
                    inputFocused = true
                }

                HomeCompactAction(
                    title: "平台登录",
                    systemImage: "person.badge.key",
                    tint: .orange
                ) {
                    selectedTab = 3
                }

                HomeCompactAction(
                    title: "数据备份",
                    systemImage: "externaldrive",
                    tint: .teal
                ) {
                    selectedTab = 3
                }
            }
        }
    }

    private var recentSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("最近")
                    .font(.title3.bold())
                Spacer(minLength: 8)
                Button {
                    selectedTab = recentSegment == .media ? 1 : 2
                } label: {
                    Text("查看全部")
                        .font(.subheadline)
                }
            }

            Picker("最近类型", selection: $recentSegment) {
                ForEach(RecentSegment.allCases) { segment in
                    Text(segment.title).tag(segment)
                }
            }
            .pickerStyle(.segmented)

            switch recentSegment {
            case .media:
                recentMediaContent
            case .creators:
                recentCreatorsContent
            }
        }
    }

    @ViewBuilder
    private var recentMediaContent: some View {
        if recentItems.isEmpty {
            HomeCompactEmptyState(
                systemImage: "sparkles.rectangle.stack",
                title: "还没有视频/图文",
                message: "粘贴一条分享链接，解析后会显示在这里。",
                buttonTitle: "去解析"
            ) {
                parseMode = .auto
                inputFocused = true
            }
        } else {
            VStack(spacing: 8) {
                ForEach(recentItems) { item in
                    Button {
                        path.append(item)
                    } label: {
                        HomeRecentMediaRow(item: item)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    @ViewBuilder
    private var recentCreatorsContent: some View {
        if recentCreators.isEmpty {
            HomeCompactEmptyState(
                systemImage: "person.2.circle",
                title: "还没有创作者",
                message: "解析创作者主页后，会在这里显示最近保存的创作者。",
                buttonTitle: "解析主页"
            ) {
                parseMode = .profile
                inputFocused = true
            }
        } else {
            VStack(spacing: 8) {
                ForEach(recentCreators) { creator in
                    Button {
                        path.append(creator)
                    } label: {
                        HomeRecentCreatorRow(creator: creator)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private func consumeExternalInput() {
        guard let url = externalInput else { return }
        externalInput = nil
        parseMode = .auto
        inputText = url.absoluteString
        Task { await ingest(text: url.absoluteString) }
    }

    private func pasteFromClipboard(parseImmediately: Bool) {
        guard let pasted = UIPasteboard.general.string, !pasted.isEmpty else {
            parseMessage = "剪贴板没有可解析的文本"
            parseFailed = true
            return
        }
        inputText = pasted
        inputFocused = false
        if parseImmediately {
            Task { await ingest(text: pasted) }
        }
    }

    private func openPendingCandidates() {
        let ids = pendingCandidateIDs
        guard !ids.isEmpty else {
            selectedTab = 2
            return
        }
        postParseIDs = ids
        showingPostParse = true
    }

    @MainActor
    private func ingest(text override: String? = nil) async {
        let textToParse = override ?? trimmedInput
        guard !textToParse.isEmpty else { return }
        verificationAttempted = false
        if let url = LinkExtractor.firstURL(in: textToParse) {
            await LinkIngestService.clearFailureCache(for: url)
        }

        if let url = LinkExtractor.firstURL(in: textToParse),
           Self.needsInAppVerification(url),
           parseMode == .profile || LinkIngestService.detectKind(url: url)?.isProfile == true {
            verificationAttempted = true
            verificationURL = url
            verificationInput = textToParse
            showingVerification = true
            parseMessage = "请在内置页面完成验证后点击「完成并抓取」"
            parseFailed = false
            return
        }

        isParsing = true
        parseMessage = "正在解析链接…"
        parseFailed = false
        existingItem = nil
        savedProfileName = nil
        loginRequiredPlatform = nil
        defer { isParsing = false }

        do {
            if parseMode == .profile {
                guard let detectedKind, detectedKind.isProfile else {
                    throw AppError.invalidLink
                }
                guard let url = LinkExtractor.firstURL(in: textToParse) else {
                    throw AppError.invalidLink
                }
                parseMessage = "正在解析创作者主页…"
                let account = try await FollowProfileService.ingest(url: url, in: modelContext)
                savedProfileName = account.displayName
                parseMessage = "已保存创作者主页：\(account.displayName)"
                postParseIDs = []
                showingPostParse = false
                inputText = ""
            } else if let detectedKind, detectedKind.isProfile {
                guard let url = LinkExtractor.firstURL(in: textToParse) else {
                    throw AppError.invalidLink
                }
                parseMessage = "正在解析创作者主页…"
                let account = try await FollowProfileService.ingest(url: url, in: modelContext)
                savedProfileName = account.displayName
                parseMessage = "已保存创作者主页：\(account.displayName)"
                postParseIDs = []
                showingPostParse = false
                inputText = ""
            } else {
                let outcome = try await LinkIngestService.ingest(
                    text: textToParse,
                    modelContext: modelContext,
                    onStage: { parseMessage = $0 }
                )
                parseMessage = outcome.message
                existingItem = outcome.isNew ? nil : outcome.item
                postParseIDs = outcome.pendingCandidateIDs
                showingPostParse = !postParseIDs.isEmpty
                inputText = ""
            }
        } catch {
            if AppError.isVerificationRelated(error),
               !verificationAttempted,
               let url = LinkExtractor.firstURL(in: textToParse) {
                verificationAttempted = true
                if parseMode == .profile || detectedKind?.isProfile == true {
                    verificationURL = url
                    verificationInput = textToParse
                    showingVerification = true
                    parseMessage = "页面需要验证，请在应用内完成后自动重试"
                } else {
                    VerificationCoordinator.shared.present(url: url, doneTitle: "完成并重试") { _ in
                        Task {
                            await LinkIngestService.clearFailureCache(for: url)
                            await self.ingest(text: textToParse)
                        }
                    }
                    parseMessage = "已打开内置浏览器，请在页面中完成验证后点击「完成并重试」"
                }
                parseFailed = false
                return
            }
            parseFailed = true
            parseMessage = error.localizedDescription
            if case AppError.loginRequired(let name) = error,
               let platform = PlatformLogin.allCases.first(where: { $0.displayName == name }) {
                loginRequiredPlatform = platform
            }
        }
    }

    private static func needsInAppVerification(_ url: URL) -> Bool {
        let host = url.host()?.lowercased() ?? ""
        return host.contains("xiaohongshu") || host.contains("xhslink")
            || host.contains("douyin") || host.contains("iesdouyin")
    }

    private func finishVerification(with result: WebViewRenderResult) async {
        showingVerification = false
        let text = verificationInput
        verificationURL = nil
        verificationInput = nil
        guard let text,
              let originalURL = LinkExtractor.firstURL(in: text) else { return }

        let parseURL: URL
        if ProfileParserRegistry.parser(for: result.url) != nil {
            parseURL = result.url
        } else if ProfileParserRegistry.parser(for: originalURL) != nil {
            parseURL = originalURL
        } else {
            parseFailed = true
            parseMessage = "主页链接无效，无法抓取"
            return
        }

        isParsing = true
        parseMessage = "正在解析创作者主页…"
        parseFailed = false
        defer { isParsing = false }
        do {
            let account = try await FollowProfileService.ingest(
                url: parseURL,
                html: result.html,
                capturedJSON: result.capturedJSON,
                in: modelContext
            )
            savedProfileName = account.displayName
            parseMessage = "已保存创作者主页：\(account.displayName)"
            postParseIDs = []
            showingPostParse = false
            inputText = ""
        } catch {
            parseFailed = true
            parseMessage = error.localizedDescription
        }
    }
}

private struct HomeStatusTile: View {
    let title: String
    let value: String
    let systemImage: String
    let tint: Color
    var progress: Double? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Label(title, systemImage: systemImage)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(tint)
                    .lineLimit(1)
                Spacer(minLength: 0)
                Image(systemName: "chevron.right")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            }
            Text(value)
                .font(.subheadline.weight(.medium))
                .foregroundStyle(.primary)
                .lineLimit(1)
            if let progress {
                ProgressView(value: progress)
                    .tint(tint)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14))
    }
}

private struct HomeCompactAction: View {
    let title: String
    let systemImage: String
    let tint: Color
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 8) {
                Image(systemName: systemImage)
                    .font(.title3)
                    .foregroundStyle(tint)
                Text(title)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, minHeight: 76, alignment: .leading)
            .padding(12)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14))
        }
        .buttonStyle(.plain)
    }
}

private struct HomeRecentMediaRow: View {
    let item: LibraryItem

    var body: some View {
        HStack(spacing: 12) {
            Color.clear
                .frame(width: 56, height: 56)
                .overlay {
                    MediaThumbnail(item: item)
                }
                .clipShape(RoundedRectangle(cornerRadius: 10))

            VStack(alignment: .leading, spacing: 4) {
                Text(item.title)
                    .font(.subheadline.weight(.medium))
                    .lineLimit(1)
                HStack(spacing: 8) {
                    PlatformBadge(source: item.sourceEnum)
                    Text(ItemCard.typeBadgeText(for: item))
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                    Spacer(minLength: 0)
                    Text(Self.relativeDate(item.createdAt))
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(10)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14))
    }

    private static func relativeDate(_ date: Date) -> String {
        let formatter = RelativeDateTimeFormatter()
        formatter.unitsStyle = .abbreviated
        return formatter.localizedString(for: date, relativeTo: Date())
    }
}

private struct HomeRecentCreatorRow: View {
    let creator: Creator

    private var subtitle: String {
        creator.accounts.first?.displayName ?? (creator.displayNote.isEmpty ? "暂无平台账号" : creator.displayNote)
    }

    var body: some View {
        HStack(spacing: 12) {
            CreatorAvatarView(
                name: creator.name,
                avatarURLString: creator.preferredAvatarURLString
            )
            .frame(width: 44, height: 44)

            VStack(alignment: .leading, spacing: 4) {
                Text(creator.name)
                    .font(.subheadline.weight(.medium))
                    .lineLimit(1)
                Text(subtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
            Image(systemName: "chevron.right")
                .font(.caption)
                .foregroundStyle(.tertiary)
        }
        .padding(10)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14))
    }
}

private struct HomeCompactEmptyState: View {
    let systemImage: String
    let title: String
    let message: String
    let buttonTitle: String
    let action: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(title, systemImage: systemImage)
                .font(.subheadline.weight(.semibold))
            Text(message)
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Button(buttonTitle, action: action)
                .font(.caption)
                .buttonStyle(.bordered)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14))
    }
}
