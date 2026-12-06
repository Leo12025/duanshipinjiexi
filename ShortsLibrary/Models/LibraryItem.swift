import Foundation
import SwiftData

@Model
final class LibraryItem {
    var id: UUID = UUID()
    var source: String
    var sourceId: String
    var kind: String
    var title: String
    var author: String?
    var caption: String?
    var pageURLString: String
    var createdAt: Date
    var updatedAt: Date
    var isFavorite: Bool
    var isTrashed: Bool
    var trashedAt: Date?
    var duration: Double?
    var resolution: String?
    var byteSize: Int64?
    var sourceVideoURLString: String?
    var sourceVideoFallbackURLStrings: [String] = []
    var sourceAudioURLString: String?
    var sourceCoverURLString: String?
    var sourceImageURLStrings: [String]
    var sourceLivePhotoVideoURLStrings: [String] = []
    var downloadFailed: Bool
    var lastDownloadError: String?
    var needsAudioMux: Bool

    var aiSummary: String = ""
    var aiHighlights: [String] = []
    var aiTags: [String] = []
    var aiContentType: String?
    var aiTone: String?
    var aiTranscript: String?
    var aiProviderID: String?
    var aiModel: String?
    var aiStatus: String = "idle"
    var aiError: String?
    var aiUpdatedAt: Date?

    var visualPHash: String?
    var contentFingerprint: String?
    var duplicateGroupID: UUID?

    var authorAccountID: UUID?
    var authorMatchConfidence: Int?
    var authorMatchSource: String?

    var creator: Creator?

    @Relationship(deleteRule: .cascade)
    var files: [MediaFile] = []

    init(
        source: MediaSource,
        sourceId: String,
        kind: MediaKind,
        title: String,
        author: String?,
        caption: String?,
        pageURL: URL
    ) {
        self.source = source.rawValue
        self.sourceId = sourceId
        self.kind = kind.rawValue
        self.title = title
        self.author = author
        self.caption = caption
        self.pageURLString = pageURL.absoluteString
        self.createdAt = Date()
        self.updatedAt = Date()
        self.isFavorite = false
        self.isTrashed = false
        self.trashedAt = nil
        self.sourceVideoURLString = nil
        self.sourceVideoFallbackURLStrings = []
        self.sourceAudioURLString = nil
        self.sourceCoverURLString = nil
        self.sourceImageURLStrings = []
        self.sourceLivePhotoVideoURLStrings = []
        self.downloadFailed = false
        self.lastDownloadError = nil
        self.needsAudioMux = false
        self.aiSummary = ""
        self.aiHighlights = []
        self.aiTags = []
        self.aiContentType = nil
        self.aiTone = nil
        self.aiTranscript = nil
        self.aiProviderID = nil
        self.aiModel = nil
        self.aiStatus = "idle"
        self.aiError = nil
        self.aiUpdatedAt = nil
        self.visualPHash = nil
        self.contentFingerprint = nil
        self.duplicateGroupID = nil
    }

    var sourceEnum: MediaSource {
        MediaSource(rawValue: source) ?? .douyin
    }

    var kindEnum: MediaKind {
        MediaKind(rawValue: kind) ?? .video
    }

    var pageURL: URL? {
        URL(string: pageURLString)
    }

    var coverFile: MediaFile? {
        files.first { $0.role == FileRole.cover.rawValue }
            ?? files.first { $0.role == FileRole.image.rawValue }
    }

    var videoFile: MediaFile? {
        files.first { $0.role == FileRole.video.rawValue }
    }

    var audioFile: MediaFile? {
        files.first { $0.role == FileRole.audio.rawValue }
    }

    var imageFiles: [MediaFile] {
        files
            .filter { [FileRole.image.rawValue, FileRole.imageSegment.rawValue].contains($0.role) }
            .sorted { $0.orderIndex < $1.orderIndex }
    }

    var imageOriginalFiles: [MediaFile] {
        files.filter { $0.role == FileRole.imageOriginal.rawValue }
    }

    var animatedImageFiles: [MediaFile] {
        imageFiles.filter { $0.isAnimated }
    }

    var livePhotoVideoFiles: [MediaFile] {
        files
            .filter { $0.role == FileRole.livePhotoVideo.rawValue }
            .sorted { $0.orderIndex < $1.orderIndex }
    }

    func livePhotoVideoFile(orderIndex: Int) -> MediaFile? {
        files.first {
            $0.role == FileRole.livePhotoVideo.rawValue && $0.orderIndex == orderIndex
        }
    }

    var needsRetry: Bool {
        if downloadFailed { return true }
        if kindEnum == .video, sourceVideoURLString != nil, videoFile?.existsOnDisk != true { return true }
        if kindEnum == .video, needsAudioMux { return true }
        if kindEnum == .audio, sourceAudioURLString != nil, audioFile?.existsOnDisk != true { return true }
        if [.image, .imageText, .dynamic].contains(kindEnum) {
            if !sourceImageURLStrings.isEmpty,
               !imageFiles.contains(where: { $0.existsOnDisk }) { return true }
            for (index, string) in sourceLivePhotoVideoURLStrings.enumerated() where !string.isEmpty {
                if livePhotoVideoFile(orderIndex: index)?.existsOnDisk != true { return true }
            }
        }
        return false
    }
}

extension LibraryItem: Hashable {
    static func == (lhs: LibraryItem, rhs: LibraryItem) -> Bool {
        lhs.id == rhs.id
    }

    func hash(into hasher: inout Hasher) {
        hasher.combine(id)
    }
}
