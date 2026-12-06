import Foundation

struct AIContentPart: Codable {
    let type: String
    let text: String?
    let imageURL: AIImageURL?

    enum CodingKeys: String, CodingKey {
        case type
        case text
        case imageURL = "image_url"
    }

    init(type: String, text: String?, imageURL: AIImageURL?) {
        self.type = type
        self.text = text
        self.imageURL = imageURL
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        type = try container.decode(String.self, forKey: .type)
        text = try container.decodeIfPresent(String.self, forKey: .text)
        imageURL = try container.decodeIfPresent(AIImageURL.self, forKey: .imageURL)
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(type, forKey: .type)
        try container.encodeIfPresent(text, forKey: .text)
        try container.encodeIfPresent(imageURL, forKey: .imageURL)
    }

    static func text(_ value: String) -> AIContentPart {
        AIContentPart(type: "text", text: value, imageURL: nil)
    }

    static func imageBase64(_ data: Data) -> AIContentPart {
        AIContentPart(
            type: "image_url",
            text: nil,
            imageURL: AIImageURL(url: "data:image/jpeg;base64,\(data.base64EncodedString())")
        )
    }
}

struct AIImageURL: Codable {
    let url: String
}

struct AIChatMessage: Codable {
    let role: String
    let content: [AIContentPart]
}

private struct AIChatRequest: Codable {
    let model: String
    let messages: [AIChatMessage]
    let temperature: Double
    let stream: Bool
}

private struct AIChatResponse: Decodable {
    let choices: [AIChoice]
}

private struct AIChoice: Decodable {
    let message: AIResponseMessage
}

private struct AIResponseMessage: Decodable {
    let content: String

    enum CodingKeys: String, CodingKey {
        case content
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        if let text = try? container.decode(String.self, forKey: .content) {
            content = text
        } else if let parts = try? container.decode([AIContentPart].self, forKey: .content) {
            content = parts.compactMap { $0.text }.joined()
        } else {
            content = ""
        }
    }
}

private struct AIErrorEnvelope: Decodable {
    let error: AIErrorDetail?
}

private struct AIErrorDetail: Decodable {
    let message: String?
}

final class OpenAICompatibleClient {
    static let shared = OpenAICompatibleClient()

    private let session: URLSession = {
        let configuration = URLSessionConfiguration.default
        configuration.timeoutIntervalForRequest = 120
        configuration.timeoutIntervalForResource = 300
        return URLSession(configuration: configuration)
    }()

    func chat(
        baseURL: String,
        apiKey: String,
        model: String,
        messages: [AIChatMessage]
    ) async throws -> String {
        let endpoint = URL(string: baseURL)?.appendingPathComponent("chat/completions")
        guard let endpoint else { throw AppError.aiNotConfigured }

        var request = URLRequest(url: endpoint)
        request.httpMethod = "POST"
        request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")

        let body = AIChatRequest(model: model, messages: messages, temperature: 0.2, stream: false)
        request.httpBody = try JSONEncoder().encode(body)

        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw AppError.aiInvalidResponse
        }
        guard (200...299).contains(http.statusCode) else {
            let detail = (try? JSONDecoder().decode(AIErrorEnvelope.self, from: data))?.error?.message
                ?? String(data: data, encoding: .utf8)
                ?? "无错误详情"
            throw AppError.aiHTTP(http.statusCode, detail)
        }

        guard let decoded = try? JSONDecoder().decode(AIChatResponse.self, from: data),
              let content = decoded.choices.first?.message.content,
              !content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw AppError.aiInvalidResponse
        }
        return content
    }

    func transcribe(
        baseURL: String,
        apiKey: String,
        model: String,
        audioData: Data,
        filename: String,
        mimeType: String,
        language: String?,
        verbose: Bool
    ) async throws -> String {
        guard let endpoint = URL(string: baseURL)?.appendingPathComponent("audio/transcriptions") else {
            throw AppError.aiNotConfigured
        }

        let boundary = "Boundary-\(UUID().uuidString)"
        var body = Data()
        body.appendMultipartField(name: "model", value: model, boundary: boundary)
        body.appendMultipartField(name: "response_format", value: verbose ? "verbose_json" : "json", boundary: boundary)
        if let language, !language.isEmpty {
            body.appendMultipartField(name: "language", value: language, boundary: boundary)
        }
        body.appendMultipartFile(
            name: "file",
            filename: filename,
            mimeType: mimeType,
            data: audioData,
            boundary: boundary
        )
        body.append("--\(boundary)--\r\n".data(using: .utf8) ?? Data())

        var request = URLRequest(url: endpoint)
        request.httpMethod = "POST"
        request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        request.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        request.httpBody = body

        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw AppError.aiInvalidResponse }
        guard (200...299).contains(http.statusCode) else {
            let detail = (try? JSONDecoder().decode(AIErrorEnvelope.self, from: data))?.error?.message
                ?? String(data: data, encoding: .utf8)
                ?? "无错误详情"
            throw AppError.aiHTTP(http.statusCode, detail)
        }

        let decoder = JSONDecoder()
        if verbose,
           let decoded = try? decoder.decode(AITranscriptionResponse.self, from: data) {
            let segments = decoded.segments ?? []
            if !segments.isEmpty {
                return segments.map { segment in
                    let start = Self.timestamp(segment.start ?? 0)
                    return "[\(start)] \(segment.text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "")"
                }.joined(separator: "\n")
            }
        }
        guard let decoded = try? decoder.decode(AITranscriptionResponse.self, from: data),
              let text = decoded.text, !text.isEmpty else {
            throw AppError.aiInvalidResponse
        }
        return text
    }

    private static func timestamp(_ seconds: Double) -> String {
        let total = max(0, Int(seconds))
        return String(format: "%02d:%02d", total / 60, total % 60)
    }
}

private struct AITranscriptionResponse: Decodable {
    let text: String?
    let segments: [AITranscriptionSegment]?
}

private struct AITranscriptionSegment: Decodable {
    let start: Double?
    let end: Double?
    let text: String?
}

private extension Data {
    mutating func appendMultipartField(name: String, value: String, boundary: String) {
        append("--\(boundary)\r\n".data(using: .utf8) ?? Data())
        append("Content-Disposition: form-data; name=\"\(name)\"\r\n\r\n".data(using: .utf8) ?? Data())
        append(value.data(using: .utf8) ?? Data())
        append("\r\n".data(using: .utf8) ?? Data())
    }

    mutating func appendMultipartFile(
        name: String,
        filename: String,
        mimeType: String,
        data fileData: Data,
        boundary: String
    ) {
        append("--\(boundary)\r\n".data(using: .utf8) ?? Data())
        append(
            "Content-Disposition: form-data; name=\"\(name)\"; filename=\"\(filename)\"\r\n"
                .data(using: .utf8) ?? Data()
        )
        append("Content-Type: \(mimeType)\r\n\r\n".data(using: .utf8) ?? Data())
        append(fileData)
        append("\r\n".data(using: .utf8) ?? Data())
    }
}
