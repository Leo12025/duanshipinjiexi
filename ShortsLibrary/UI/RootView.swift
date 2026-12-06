import SwiftUI
import SwiftData
import UIKit

struct RootView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.scenePhase) private var scenePhase

    @AppStorage("shorts.lastClipboardChangeCount") private var lastClipboardChangeCount = 0
    @AppStorage("shorts.lastPromptedLink") private var lastPromptedLink = ""
    @AppStorage("shorts.resumeDownloadsOnLaunch") private var resumeDownloadsOnLaunch = false

    @ObservedObject private var login = LoginSessionManager.shared
    @ObservedObject private var verification = VerificationCoordinator.shared

    @State private var selectedTab = 0
    @State private var homeInput: URL?
    @State private var homeResetID = UUID()
    @State private var loginPlatform: PlatformLogin?
    @State private var alertMessage: String?
    @State private var toastMessage: String?
    @State private var ingestStage: String?
    @State private var detectedLink: URL?
    @State private var detectedPlatform = ""
    @State private var detectedLinkIsProfile = false
    @State private var shortcutItem: LibraryItem?

    var body: some View {
        TabView(selection: $selectedTab) {
            HomeView(externalInput: $homeInput, selectedTab: $selectedTab)
                .id(homeResetID)
                .tabItem {
                    Label("首页", systemImage: "house")
                }
                .tag(0)

            LibraryListView()
                .tabItem {
                    Label("资源库", systemImage: "square.stack.3d.up")
                }
                .tag(1)

            CreatorListView()
                .tabItem {
                    Label("创作者", systemImage: "person.2")
                }
                .tag(2)

            ProfileView()
                .tabItem {
                    Label("我的", systemImage: "person.crop.circle")
                }
                .tag(3)
        }
        .tint(.accentColor)
        .overlay(alignment: .top) {
            if let ingestStage {
                HStack(spacing: 8) {
                    ProgressView()
                    Text(ingestStage)
                        .font(.subheadline.weight(.medium))
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .background(.regularMaterial, in: Capsule())
                .padding(.top, 8)
                .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
        .overlay(alignment: .bottom) {
            if let toastMessage {
                Text(toastMessage)
                    .font(.subheadline.weight(.medium))
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                    .background(.black.opacity(0.78), in: Capsule())
                    .foregroundStyle(.white)
                    .padding(.horizontal, 24)
                    .padding(.bottom, 78)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(.easeInOut(duration: 0.2), value: ingestStage)
        .animation(.easeInOut(duration: 0.2), value: toastMessage)
        .task(id: toastMessage) {
            guard toastMessage != nil else { return }
            try? await Task.sleep(nanoseconds: 2_600_000_000)
            guard !Task.isCancelled else { return }
            await MainActor.run { toastMessage = nil }
        }
        .sheet(item: $loginPlatform) { platform in
            PlatformLoginView(platform: platform)
        }
        .sheet(item: $verification.request) { request in
            VerificationWebView(
                url: request.url,
                onCancel: { verification.dismiss() },
                onDone: { result in
                    let completion = request.onComplete
                    verification.dismiss()
                    completion(result)
                },
                title: request.title,
                doneTitle: request.doneTitle
            )
        }
        .sheet(item: $shortcutItem) { item in
            NavigationStack {
                ItemDetailView(item: item, path: .constant(NavigationPath()))
            }
        }
        .alert("提示", isPresented: Binding(
            get: { alertMessage != nil },
            set: { if !$0 { alertMessage = nil } }
        )) {
            Button("好的", role: .cancel) {}
        } message: {
            Text(alertMessage ?? "")
        }
        .alert(detectedLinkIsProfile ? "检测到\(detectedPlatform)" : "检测到\(detectedPlatform)链接", isPresented: Binding(
            get: { detectedLink != nil },
            set: { if !$0 { detectedLink = nil } }
        )) {
            Button("忽略", role: .cancel) {
                lastPromptedLink = ""
            }
            Button(detectedLinkIsProfile ? "解析主页" : "去解析") {
                guard let link = detectedLink else { return }
                let isProfile = detectedLinkIsProfile
                detectedLink = nil
                selectedTab = 0
                Task {
                    if isProfile {
                        await ingestProfileDirectly(url: link)
                    } else {
                        await ingestDirectly(url: link)
                    }
                }
            }
        } message: {
            Text(detectedLink?.absoluteString ?? "")
        }
        .task {
            LibraryRepository.shared.purgeExpiredTrash(in: modelContext)
            AccountLinkingService.purgeExpiredFeedback(in: modelContext)
            CreatorMigrationService.runIfNeeded(in: modelContext)
            let retryCandidates = (try? modelContext.fetch(FetchDescriptor<LibraryItem>())) ?? []
            if resumeDownloadsOnLaunch {
                for item in retryCandidates where item.needsRetry {
                    MediaRetryService.enqueueRetry(item: item, in: modelContext)
                }
            }
            WidgetSnapshotStore.update(items: retryCandidates)
            ContentFingerprintService.refreshAll(in: modelContext)
            await NotificationService.shared.requestAuthorization()
            await login.refresh()
            checkClipboard()
            await checkPendingShare()
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active {
                Task {
                    await login.refresh()
                    checkClipboard()
                    await checkPendingShare()
                }
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .openPlatformLogin)) { output in
            if let platform = output.object as? PlatformLogin {
                loginPlatform = platform
            }
        }
        .onOpenURL { url in
            if url.host() == "intent" {
                handleIntent(url)
                return
            }
            if let target = Self.extractURL(from: url),
               let kind = LinkIngestService.detectKind(url: target) {
                selectedTab = 0
                Task {
                    if kind.isProfile {
                        await ingestProfileDirectly(url: target)
                    } else {
                        await ingestDirectly(url: target)
                    }
                }
            } else {
                alertMessage = "无法识别打开的链接"
            }
        }
    }

    @MainActor
    private func handleIntent(_ url: URL) {
        switch url.path {
        case "/random":
            let items = (try? modelContext.fetch(FetchDescriptor<LibraryItem>(
                predicate: #Predicate { $0.isTrashed == false }
            ))) ?? []
            shortcutItem = items.randomElement()
        case "/recent":
            var descriptor = FetchDescriptor<LibraryItem>(
                predicate: #Predicate { $0.isTrashed == false },
                sortBy: [SortDescriptor(\.createdAt, order: .reverse)]
            )
            descriptor.fetchLimit = 1
            shortcutItem = try? modelContext.fetch(descriptor).first
        case "/parse-clipboard":
            lastPromptedLink = ""
            selectedTab = 0
            checkClipboard()
        case "/library":
            selectedTab = 1
        default:
            alertMessage = "未知快捷指令"
        }
    }

    @MainActor
    private func ingestDirectly(url: URL) async {
        await LinkIngestService.clearFailureCache(for: url)
        ingestStage = "正在解析链接…"
        do {
            let outcome = try await LinkIngestService.ingest(
                url: url,
                modelContext: modelContext,
                onStage: { ingestStage = $0 }
            )
            ingestStage = nil
            toastMessage = outcome.message
        } catch {
            ingestStage = nil
            if AppError.isVerificationRelated(error) {
                verification.present(url: url, doneTitle: "完成并重试") { _ in
                    Task {
                        await LinkIngestService.clearFailureCache(for: url)
                        await self.ingestDirectly(url: url)
                    }
                }
                toastMessage = "已打开内置浏览器，请在页面中完成验证后点击「完成并重试」"
            } else {
                toastMessage = error.localizedDescription
            }
        }
    }

    @MainActor
    private func ingestProfileDirectly(url: URL) async {
        ingestStage = "正在解析创作者主页…"
        do {
            let account = try await FollowProfileService.ingest(url: url, in: modelContext)
            ingestStage = nil
            toastMessage = "已保存创作者主页：\(account.displayName)"
        } catch {
            ingestStage = nil
            if AppError.isVerificationRelated(error) {
                verification.present(url: url, doneTitle: "完成并重试") { _ in
                    Task { await self.ingestProfileDirectly(url: url) }
                }
                toastMessage = "已打开内置浏览器，请在页面中完成验证后点击「完成并重试」"
            } else {
                toastMessage = error.localizedDescription
            }
        }
    }

    private func checkPendingShare() async {
        let pending = SharedLinkStore.consumeAll()
        guard !pending.isEmpty else { return }

        var failures: [String] = []
        for text in pending {
            guard let url = LinkExtractor.firstURL(in: text) else {
                failures.append("无法识别分享的链接：\(Self.preview(text))")
                continue
            }
            guard let kind = LinkIngestService.detectKind(url: url) else {
                failures.append("暂不支持的链接：\(url.absoluteString)")
                continue
            }
            lastPromptedLink = url.absoluteString
            selectedTab = 0
            if kind.isProfile {
                await ingestProfileDirectly(url: url)
            } else {
                await ingestDirectly(url: url)
            }
        }
        if !failures.isEmpty {
            alertMessage = failures.joined(separator: "\n")
        }
    }

    private static func preview(_ text: String) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.count > 60 ? String(trimmed.prefix(60)) + "…" : trimmed
    }

    private func checkClipboard() {
        let pasteboard = UIPasteboard.general
        guard pasteboard.changeCount != lastClipboardChangeCount else { return }
        lastClipboardChangeCount = pasteboard.changeCount

        guard let text = pasteboard.string,
              let url = LinkExtractor.firstURL(in: text),
              let kind = LinkIngestService.detectKind(url: url),
              url.absoluteString != lastPromptedLink else { return }

        detectedLink = url
        detectedPlatform = kind.displayName
        detectedLinkIsProfile = kind.isProfile
        lastPromptedLink = url.absoluteString
    }

    private static func extractURL(from url: URL) -> URL? {
        if url.scheme?.lowercased() == "shortsaver" {
            let components = URLComponents(url: url, resolvingAgainstBaseURL: false)
            guard let value = components?.queryItems?.first(where: { $0.name == "url" })?.value,
                  let target = URL(string: value),
                  ["http", "https"].contains(target.scheme?.lowercased() ?? "") else {
                return nil
            }
            return target
        }
        if ["http", "https"].contains(url.scheme?.lowercased() ?? "") {
            return url
        }
        return nil
    }
}
