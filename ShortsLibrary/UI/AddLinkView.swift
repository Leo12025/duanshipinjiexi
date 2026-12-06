import SwiftUI
import SwiftData

struct AddLinkView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss

    let initialURL: URL?

    @FocusState private var inputFocused: Bool

    @State private var text = ""
    @State private var isWorking = false
    @State private var stageMessage: String?
    @State private var errorMessage: String?

    private var detectedKind: DetectedLinkKind? {
        LinkIngestService.detectKind(in: text)
    }

    private var detectedPlatform: String? {
        detectedKind?.displayName
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextEditor(text: $text)
                        .frame(minHeight: 90)
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                        .focused($inputFocused)
                        .toolbar {
                            ToolbarItem(placement: .keyboard) {
                                Button("完成") { inputFocused = false }
                            }
                        }
                } header: {
                    Text("分享文案或链接")
                } footer: {
                    if let detectedKind {
                        Text(detectedKind.isProfile
                             ? "已识别：\(detectedKind.displayName)。解析后会保存到创作者存档。"
                             : "已识别：\(detectedKind.displayName)。解析后任务会进入下载队列。")
                            .foregroundStyle(.green)
                    } else {
                        Text("支持抖音、快手、小红书、B站。粘贴视频链接或创作者主页链接即可自动识别。")
                    }
                }

                if isWorking {
                    Section {
                        HStack {
                            ProgressView()
                            Text(stageMessage ?? "正在解析公开页面…")
                        }
                    }
                }
            }
            .navigationTitle("添加链接")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(detectedKind?.isProfile == true ? "解析主页" : "解析并入队") {
                        Task { await submit() }
                    }
                    .disabled(isWorking)
                }
            }
            .safeAreaInset(edge: .bottom) {
                if let errorMessage {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(errorMessage)
                            .font(.caption)
                            .foregroundStyle(.red)
                            .fixedSize(horizontal: false, vertical: true)
                        Button("知道了") { self.errorMessage = nil }
                            .font(.caption)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(12)
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
                    .padding(.horizontal, 16)
                    .padding(.bottom, 8)
                }
            }
            .onAppear {
                if let initialURL {
                    text = initialURL.absoluteString
                }
            }
        }
    }

    @MainActor
    private func submit() async {
        isWorking = true
        stageMessage = "正在解析链接…"
        errorMessage = nil
        if let url = LinkExtractor.firstURL(in: text) {
            await LinkIngestService.clearFailureCache(for: url)
        }
        defer {
            isWorking = false
            stageMessage = nil
        }

        do {
            guard let kind = LinkIngestService.detectKind(in: text) else {
                errorMessage = "无法识别链接，请粘贴视频链接或创作者主页链接"
                return
            }
            if kind.isProfile {
                guard let url = LinkExtractor.firstURL(in: text) else {
                    errorMessage = "无法识别链接"
                    return
                }
                stageMessage = "正在解析创作者主页…"
                _ = try await FollowProfileService.ingest(url: url, in: modelContext)
            } else {
                try await LinkIngestService.ingest(
                    text: text,
                    modelContext: modelContext,
                    onStage: { stageMessage = $0 }
                )
            }
            dismiss()
        } catch {
            if AppError.isVerificationRelated(error), let url = LinkExtractor.firstURL(in: text) {
                VerificationCoordinator.shared.present(url: url, doneTitle: "完成并重试") { _ in
                    Task {
                        await LinkIngestService.clearFailureCache(for: url)
                        await self.submit()
                    }
                }
                errorMessage = "已打开内置浏览器，请在页面中完成验证后点击「完成并重试」"
            } else {
                errorMessage = error.localizedDescription
            }
        }
    }
}
