import SwiftUI
import SwiftData
import Photos

struct ItemDetailView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss

    @Bindable var item: LibraryItem
    @Binding var path: NavigationPath

    @State private var showingActivity = false
    @State private var showingTextLinkShare = false
    @State private var exportedURL: URL?
    @State private var showingDelete = false
    @State private var toast: String?
    @State private var isSaving = false
    @State private var showingFullScreenImages = false
    @State private var fullScreenIndex = 0
    @State private var showingFullScreenVideo = false
    @State private var isSummarizing = false
    @State private var isTranscribing = false
    @State private var showingCreatorPicker = false

    @AppStorage(AISettingsKey.allowUpload) private var aiUploadAllowed = false
    @AppStorage("shorts.playbackRate") private var playbackRate = 1.0

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                mediaSection
                playbackControls

                VStack(alignment: .leading, spacing: 8) {
                    headerSection

                    creatorSection

                    if let caption = item.caption, !caption.isEmpty {
                        Text(caption)
                            .font(.body)
                            .textSelection(.enabled)
                    }

                    aiSummarySection
                    transcriptSection

                    if let resolution = item.resolution {
                        Text("画质：\(resolution)")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }

                    if item.needsAudioMux {
                        Label("音轨尚未合成，可重新下载修复", systemImage: "exclamationmark.triangle")
                            .font(.caption)
                            .foregroundStyle(.orange)
                    }

                    if let pageURL = item.pageURL {
                        Link("打开原始链接", destination: pageURL)
                            .font(.footnote)
                    }
                }

                Divider()

                VStack(spacing: 10) {
                    shareTextLinkButton
                    shareMediaButton
                    saveToPhotosButton
                    retrySection
                    reparseSection
                    deleteButton
                }
            }
            .padding()
        }
        .navigationTitle(item.title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    item.isFavorite.toggle()
                    try? modelContext.save()
                } label: {
                    Image(systemName: item.isFavorite ? "star.fill" : "star")
                }
            }
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    ForEach(ExportFormat.allCases) { format in
                        Button("导出 \(format.displayName)") { exportItem(format: format) }
                    }
                } label: {
                    Image(systemName: "square.and.arrow.up.on.square")
                        .accessibilityLabel("导出详情")
                }
            }
        }
        .sheet(isPresented: $showingActivity) {
            ActivityView(items: shareItems)
        }
        .sheet(isPresented: $showingTextLinkShare) {
            ActivityView(items: SharePayload.textAndLinkItems(for: item))
        }
        .sheet(isPresented: Binding(
            get: { exportedURL != nil },
            set: { if !$0 { exportedURL = nil } }
        )) {
            if let exportedURL { ActivityView(items: [exportedURL]) }
        }
        .navigationDestination(for: Creator.self) { creator in
            CreatorDetailView(creator: creator, path: $path)
        }
        .sheet(isPresented: $showingCreatorPicker) {
            CreatorPickerView(itemID: item.id)
        }
        .alert("确认删除", isPresented: $showingDelete) {
            Button("取消", role: .cancel) {}
            Button("删除", role: .destructive) { deleteItem() }
        } message: {
            Text("条目会移到“最近删除”，30 天后自动清理。")
        }
        .alert("提示", isPresented: Binding(
            get: { toast != nil },
            set: { if !$0 { toast = nil } }
        )) {
            Button("好的", role: .cancel) {}
        } message: {
            Text(toast ?? "")
        }
        .fullScreenCover(isPresented: $showingFullScreenImages) {
            let files = item.imageFiles.filter { $0.existsOnDisk }
            let videos = item.livePhotoVideoFiles
                .filter { $0.existsOnDisk }
                .reduce(into: [:]) { $0[$1.orderIndex] = $1 }
            FullScreenMediaViewer(
                files: files,
                livePhotoVideos: videos,
                initialIndex: fullScreenIndex,
                isPresented: $showingFullScreenImages
            )
        }
        .fullScreenCover(isPresented: $showingFullScreenVideo) {
            NavigationStack {
                Group {
                    if let video = item.videoFile, video.existsOnDisk {
                        VideoPlayerView(url: video.fileURL, itemID: item.id, rate: playbackRate)
                    }
                }
                .ignoresSafeArea()
                .toolbar {
                    ToolbarItem(placement: .topBarLeading) {
                        Button("关闭") { showingFullScreenVideo = false }
                    }
                }
            }
        }
    }

    private var headerSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(item.title)
                .font(.title3.weight(.semibold))

            HStack(spacing: 8) {
                Label(item.sourceEnum.displayName, systemImage: item.sourceEnum.icon)
                Text(Self.typeLabel(for: item))
                    .font(.caption.weight(.semibold))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(Color.accentColor.opacity(0.14), in: Capsule())
                    .foregroundStyle(Color.accentColor)
                if let author = item.author {
                    Text("作者：\(author)")
                }
            }
            .font(.caption)
            .foregroundStyle(.secondary)
        }
    }

    @ViewBuilder
    private var creatorSection: some View {
        if let creator = item.creator {
            HStack(spacing: 12) {
                NavigationLink(value: creator) {
                    Label("创作者：\(creator.name)", systemImage: "person")
                }
                .buttonStyle(.plain)
                .foregroundStyle(Color.accentColor)
                Button("更正关联") { showingCreatorPicker = true }
                    .buttonStyle(.bordered)
                Button("取消关联") { unlinkCreator(creator) }
                    .buttonStyle(.bordered)
            }
            .font(.caption)
        } else {
            Button {
                showingCreatorPicker = true
            } label: {
                Label("关联到创作者", systemImage: "person.badge.plus")
            }
            .font(.caption)
            .buttonStyle(.bordered)
        }
    }

    private func unlinkCreator(_ creator: Creator) {
        CreatorRepository.unlink(item: item, from: creator, in: modelContext)
        try? modelContext.save()
        toast = "视频/图文已保留"
    }

    private var shareTextLinkButton: some View {
        Button {
            showingTextLinkShare = true
        } label: {
            Label("分享文字 + 链接", systemImage: "square.and.arrow.up.on.square")
                .frame(maxWidth: .infinity)
        }
        .buttonStyle(.borderedProminent)
    }

    private var shareMediaButton: some View {
        Button {
            showingActivity = true
        } label: {
            Label("分享媒体文件 / 导出到备忘录", systemImage: "square.and.arrow.up")
                .frame(maxWidth: .infinity)
        }
        .buttonStyle(.bordered)
    }

    private var saveToPhotosButton: some View {
        Button {
            Task { await performSaveToPhotos() }
        } label: {
            saveToPhotosLabel
        }
        .buttonStyle(.bordered)
        .disabled(isSaving)
    }

    @ViewBuilder
    private var saveToPhotosLabel: some View {
        if isSaving {
            ProgressView()
                .frame(maxWidth: .infinity)
        } else {
            Label("保存到相册", systemImage: "photo")
                .frame(maxWidth: .infinity)
        }
    }

    private func performSaveToPhotos() async {
        isSaving = true
        defer { isSaving = false }
        await saveToPhotos()
    }

    @ViewBuilder
    private var retrySection: some View {
        if item.needsRetry {
            Button {
                retryMedia()
            } label: {
                Label(
                    item.needsAudioMux ? "修复无声" : "重试下载",
                    systemImage: "arrow.triangle.2.circlepath"
                )
                .frame(maxWidth: .infinity)
            }
            .buttonStyle(.bordered)

            downloadErrorSection
        }
    }

    @ViewBuilder
    private var reparseSection: some View {
        if item.kindEnum == .video, let pageURL = item.pageURL {
            Button {
                Task { await reparse(pageURL: pageURL) }
            } label: {
                Label("重新解析并修复", systemImage: "arrow.triangle.2.circlepath.circle")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.bordered)
        }
    }

    private var deleteButton: some View {
        Button(role: .destructive) {
            showingDelete = true
        } label: {
            Label("删除", systemImage: "trash")
                .frame(maxWidth: .infinity)
        }
        .buttonStyle(.bordered)
    }

    @ViewBuilder
    private var downloadErrorSection: some View {
        if let error = item.lastDownloadError, !error.isEmpty {
            Text(verbatim: error)
                .font(.caption)
                .foregroundStyle(.red)
        }
    }

    @ViewBuilder
    private var aiSummarySection: some View {
        VStack(alignment: .leading, spacing: 8) {
            if item.aiStatus == "processing" {
                HStack(spacing: 8) {
                    ProgressView()
                    Text("AI 正在分析画面与文案…")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            } else if !item.aiSummary.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 6) {
                        Label("AI 总结", systemImage: "sparkles")
                            .font(.caption.weight(.semibold))
                        Spacer()
                        if let provider = item.aiProviderID, let aiModel = item.aiModel {
                            Text("\(provider) · \(aiModel)")
                                .font(.caption2)
                                .foregroundStyle(.tertiary)
                                .lineLimit(1)
                        }
                    }

                    Text(item.aiSummary)
                        .font(.body)
                        .textSelection(.enabled)

                    if !item.aiHighlights.isEmpty {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("关键看点")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.secondary)
                            ForEach(item.aiHighlights, id: \.self) { text in
                                Label(text, systemImage: "checkmark.circle")
                                    .font(.caption)
                            }
                        }
                    }

                    if !item.aiTags.isEmpty {
                        HStack(spacing: 6) {
                            ForEach(item.aiTags, id: \.self) { tag in
                                Text(tag)
                                    .font(.caption2)
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 4)
                                    .background(Color.accentColor.opacity(0.12), in: Capsule())
                            }
                        }
                    }

                    if let contentType = item.aiContentType, !contentType.isEmpty {
                        Text("类型：\(contentType)　基调：\(item.aiTone ?? "—")")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }

                    if let updated = item.aiUpdatedAt {
                        Text("更新于 \(updated.formatted(date: .abbreviated, time: .shortened))")
                            .font(.caption2)
                            .foregroundStyle(.tertiary)
                    }
                }
                .padding(12)
                .background(.quaternary.opacity(0.35), in: RoundedRectangle(cornerRadius: 10))
            } else if item.aiStatus == "failed" {
                Text(item.aiError ?? "AI 总结失败")
                    .font(.caption)
                    .foregroundStyle(.red)
            }

            Button {
                Task { await summarize() }
            } label: {
                Label(
                    item.aiSummary.isEmpty ? "生成 AI 总结" : "重新生成 AI 总结",
                    systemImage: "sparkles"
                )
                .frame(maxWidth: .infinity)
            }
            .buttonStyle(.bordered)
            .disabled(isSummarizing || !aiUploadAllowed)

            if !aiUploadAllowed {
                Text("需先在「我的」→「AI 解析设置」中允许上传画面与文案")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
    }

    @ViewBuilder
    private var transcriptSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Label("音频转写", systemImage: "waveform")
                    .font(.caption.weight(.semibold))
                Spacer()
                Button {
                    Task { await transcribe() }
                } label: {
                    if isTranscribing {
                        ProgressView()
                            .controlSize(.small)
                    } else {
                        Label(item.aiTranscript == nil ? "转写" : "重新转写", systemImage: "arrow.triangle.2.circlepath")
                    }
                }
                .buttonStyle(.borderless)
                .font(.caption)
                .disabled(isTranscribing || !aiUploadAllowed)
            }

            if let transcript = item.aiTranscript, !transcript.isEmpty {
                Text(transcript)
                    .font(.caption)
                    .textSelection(.enabled)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(10)
                    .background(.quaternary.opacity(0.25), in: RoundedRectangle(cornerRadius: 8))
            } else if !isTranscribing {
                Text("开启语音转写后，可生成带时间戳的逐字稿，并用于改进 AI 总结。")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            }
        }
    }

    @ViewBuilder
    private var playbackControls: some View {
        if item.videoFile?.existsOnDisk == true || item.audioFile?.existsOnDisk == true {
            HStack(spacing: 10) {
                Text("播放速度")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Picker("播放速度", selection: $playbackRate) {
                    ForEach([0.5, 0.75, 1.0, 1.25, 1.5, 2.0], id: \.self) { value in
                        Text(String(format: "%.2g×", value)).tag(value)
                    }
                }
                .pickerStyle(.segmented)
                Spacer()
                Button("从头播放") {
                    PlaybackProgressStore.clear(itemID: item.id)
                }
                .font(.caption)
                .buttonStyle(.borderless)
            }
        }
    }

    @ViewBuilder
    private var mediaSection: some View {
        if item.kindEnum == .video, let video = item.videoFile, video.existsOnDisk {
            Button {
                showingFullScreenVideo = true
            } label: {
                VideoPlayerView(url: video.fileURL, itemID: item.id, rate: playbackRate)
                    .frame(height: 260)
                    .clipShape(RoundedRectangle(cornerRadius: 12))
                    .overlay(alignment: .bottomTrailing) {
                        Image(systemName: "arrow.up.left.and.arrow.down.right")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(.white)
                            .padding(6)
                            .background(.black.opacity(0.5), in: Circle())
                            .padding(8)
                    }
            }
            .buttonStyle(.plain)
        } else if item.kindEnum == .audio, let audio = item.audioFile, audio.existsOnDisk {
            AudioPlayerView(url: audio.fileURL, itemID: item.id, rate: playbackRate)
                .frame(height: 120)
                .clipShape(RoundedRectangle(cornerRadius: 12))
        } else if [.image, .imageText, .dynamic].contains(item.kindEnum),
                  !item.imageFiles.filter({ $0.existsOnDisk }).isEmpty {
            let files = item.imageFiles.filter { $0.existsOnDisk }
            let videos = item.livePhotoVideoFiles
                .filter { $0.existsOnDisk }
                .reduce(into: [:]) { $0[$1.orderIndex] = $1 }
            ImageViewerView(
                files: files,
                livePhotoVideos: videos,
                onTap: { index in
                    fullScreenIndex = index
                    showingFullScreenImages = true
                }
            )
                .frame(height: 320)
                .clipShape(RoundedRectangle(cornerRadius: 12))
        } else if let cover = item.coverFile, cover.existsOnDisk {
            LocalImageView(url: cover.fileURL, animated: cover.isAnimated)
                .frame(maxHeight: 300)
                .clipShape(RoundedRectangle(cornerRadius: 12))
        } else {
            Rectangle()
                .fill(.quaternary)
                .frame(height: 220)
                .overlay {
                    Image(systemName: "photo")
                        .font(.largeTitle)
                        .foregroundStyle(.secondary)
                }
                .clipShape(RoundedRectangle(cornerRadius: 12))
        }
    }

    private static func typeLabel(for item: LibraryItem) -> String {
        switch item.kindEnum {
        case .imageText, .dynamic:
            return "\(item.kindEnum.displayName) · \(item.sourceImageURLStrings.count)张"
        default:
            return item.kindEnum.displayName
        }
    }

    private var shareItems: [Any] {
        var lines: [String] = [item.title]
        if let author = item.author { lines.append("作者：\(author)") }
        if let caption = item.caption, !caption.isEmpty { lines.append("") ; lines.append(caption) }
        if let pageURL = item.pageURL { lines.append("") ; lines.append("来源：\(pageURL.absoluteString)") }

        var items: [Any] = [lines.joined(separator: "\n")]
        for file in item.files where file.existsOnDisk {
            items.append(file.fileURL)
        }
        return items
    }

    private func saveToPhotos() async {
        if item.kindEnum == .audio {
            toast = "音频不支持保存到相册"
            return
        }

        do {
            if item.kindEnum == .video,
               let video = item.videoFile,
               video.existsOnDisk {
                try await PhotoSaver.saveVideo(video.fileURL)
            } else {
                var pairs: [(image: URL, video: URL)] = []
                var plainImages: [URL] = []
                for file in item.imageFiles.filter({ $0.existsOnDisk }) {
                    if let video = item.livePhotoVideoFile(orderIndex: file.orderIndex),
                       video.existsOnDisk {
                        pairs.append((file.fileURL, video.fileURL))
                    } else {
                        plainImages.append(file.fileURL)
                    }
                }
                if pairs.isEmpty && plainImages.isEmpty {
                    toast = "没有可保存的图片或视频"
                    return
                }
                try await PhotoSaver.saveImages(plainImages)
                try await PhotoSaver.saveLivePhotos(pairs)
            }
            toast = "已保存到相册"
        } catch {
            toast = error.localizedDescription
        }
    }

    private func deleteItem() {
        LibraryRepository.shared.trash(item: item, in: modelContext)
        dismiss()
    }

    @MainActor
    private func reparse(pageURL: URL) async {
        do {
            let loggedIn = await LoginSessionManager.shared.isLoggedIn(for: pageURL)
            ParseCache.clear(for: pageURL, loggedIn: loggedIn)
            try await LinkIngestService.ingest(url: pageURL, modelContext: modelContext)
            LinkIngestService.redownload(item: item, in: modelContext)
            toast = "已重新解析，正在重新下载"
        } catch {
            if AppError.isVerificationRelated(error) {
                VerificationCoordinator.shared.present(url: pageURL, doneTitle: "完成并重试") { _ in
                    Task { await self.reparse(pageURL: pageURL) }
                }
                toast = "已打开内置浏览器，请在页面中完成验证后点击「完成并重试」"
            } else {
                toast = error.localizedDescription
            }
        }
    }

    private func retryMedia() {
        let isAudioRepair = item.needsAudioMux
        MediaRetryService.enqueueRetry(item: item, in: modelContext)
        toast = isAudioRepair ? "已开始修复音轨" : "已加入下载队列"
    }

    private func summarize() async {
        guard aiUploadAllowed else {
            toast = "请先允许上传画面与文案"
            return
        }
        isSummarizing = true
        defer { isSummarizing = false }
        do {
            try await AISummaryService.shared.summarize(item: item, modelContext: modelContext, force: true)
            toast = "AI 总结已更新"
        } catch {
            toast = error.localizedDescription
        }
    }

    private func transcribe() async {
        guard aiUploadAllowed else {
            toast = "请先允许上传画面与文案"
            return
        }
        isTranscribing = true
        defer { isTranscribing = false }
        do {
            try await TranscriptionService.transcribe(item: item, in: modelContext)
            toast = "音频转写已更新"
        } catch {
            toast = error.localizedDescription
        }
    }

    private func exportItem(format: ExportFormat) {
        do {
            exportedURL = try ExportService.export(items: [item], format: format)
        } catch {
            toast = error.localizedDescription
        }
    }
}

extension MediaSource {
    var icon: String {
        switch self {
        case .douyin: return "music.note"
        case .kuaishou: return "bolt"
        case .xiaohongshu: return "book"
        case .bilibili: return "tv"
        case .wechatChannels: return "play.tv"
        }
    }
}
