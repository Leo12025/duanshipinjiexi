import Foundation
import AVFoundation
import SwiftData

enum TranscriptionService {
    private static let maxAudioBytes = 24 * 1024 * 1024

    @discardableResult
    static func transcribe(item: LibraryItem, in context: ModelContext) async throws -> String {
        guard AISettings.allowUpload, AISettings.transcriptionEnabled else {
            throw AppError.aiNotConfigured
        }
        let config = try AISettings.resolved()
        let audio = try await audioData(for: item)

        var transcript = try await OpenAICompatibleClient.shared.transcribe(
            baseURL: config.baseURL,
            apiKey: config.apiKey,
            model: AISettings.transcriptionModel,
            audioData: audio.data,
            filename: audio.filename,
            mimeType: audio.mimeType,
            language: languageCode(),
            verbose: true
        )
        if transcript.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            transcript = try await OpenAICompatibleClient.shared.transcribe(
                baseURL: config.baseURL,
                apiKey: config.apiKey,
                model: AISettings.transcriptionModel,
                audioData: audio.data,
                filename: audio.filename,
                mimeType: audio.mimeType,
                language: languageCode(),
                verbose: false
            )
        }

        item.aiTranscript = transcript
        item.aiUpdatedAt = Date()
        item.updatedAt = Date()
        try? context.save()
        return transcript
    }

    private static func audioData(for item: LibraryItem) async throws -> (data: Data, filename: String, mimeType: String) {
        if let audio = item.audioFile, audio.existsOnDisk {
            let data = try Data(contentsOf: audio.fileURL)
            guard data.count <= maxAudioBytes else { throw AppError.aiNoMedia }
            return (data, audio.fileURL.lastPathComponent, audio.mimeType)
        }

        guard let video = item.videoFile, video.existsOnDisk else {
            throw AppError.aiNoMedia
        }
        let asset = AVURLAsset(url: video.fileURL)
        guard let exporter = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetAppleM4A) else {
            throw AppError.aiNoMedia
        }
        let temporary = FileManager.default.temporaryDirectory
            .appendingPathComponent("transcription-\(UUID().uuidString).m4a")
        defer { try? FileManager.default.removeItem(at: temporary) }

        exporter.outputURL = temporary
        exporter.outputFileType = .m4a
        await exporter.export()
        guard exporter.status == .completed else { throw AppError.aiNoMedia }

        let data = try Data(contentsOf: temporary)
        guard data.count <= maxAudioBytes else { throw AppError.aiNoMedia }
        return (data, "audio.m4a", "audio/m4a")
    }

    private static func languageCode() -> String? {
        switch AISettings.summaryLanguage {
        case "简体中文": return "zh"
        case "English": return "en"
        case "日本語": return "ja"
        default: return nil
        }
    }
}
