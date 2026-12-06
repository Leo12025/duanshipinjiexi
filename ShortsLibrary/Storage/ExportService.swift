import Foundation

enum ExportFormat: String, CaseIterable, Identifiable {
    case markdown
    case html
    case csv

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .markdown: return "Markdown"
        case .html: return "HTML"
        case .csv: return "CSV"
        }
    }

    var fileExtension: String {
        switch self {
        case .markdown: return "md"
        case .html: return "html"
        case .csv: return "csv"
        }
    }
}

enum ExportService {
    static func export(items: [LibraryItem], format: ExportFormat) throws -> URL {
        let content: String
        switch format {
        case .markdown: content = markdown(items)
        case .html: content = html(items)
        case .csv: content = csv(items)
        }

        let formatter = DateFormatter()
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        let filename = "shortslibrary-\(formatter.string(from: Date())).\(format.fileExtension)"
        let url = AppPaths.root.appendingPathComponent(filename)
        try content.data(using: .utf8)?.write(to: url, options: .atomic)
        return url
    }

    private static func markdown(_ items: [LibraryItem]) -> String {
        var lines = ["# 拾帧导出", "", "共 \(items.count) 条", ""]
        for item in items {
            lines.append("## \(item.title)")
            lines.append("")
            lines.append("- 平台：\(item.sourceEnum.displayName)")
            lines.append("- 类型：\(item.kindEnum.displayName)")
            lines.append("- 作者：\(item.author ?? "—")")
            lines.append("- 保存时间：\(item.createdAt.formatted(date: .abbreviated, time: .shortened))")
            if let creator = item.creator { lines.append("- 创作者：\(creator.name)") }
            if !item.aiTags.isEmpty { lines.append("- 标签：\(item.aiTags.joined(separator: "、"))") }
            if let caption = item.caption, !caption.isEmpty {
                lines.append("")
                lines.append(caption)
            }
            if !item.aiSummary.isEmpty {
                lines.append("")
                lines.append("### AI 摘要")
                lines.append(item.aiSummary)
            }
            if !item.aiHighlights.isEmpty {
                lines.append("")
                lines.append("### 关键看点")
                for highlight in item.aiHighlights { lines.append("- \(highlight)") }
            }
            if let transcript = item.aiTranscript, !transcript.isEmpty {
                lines.append("")
                lines.append("### 音频转写")
                lines.append(transcript)
            }
            if let pageURL = item.pageURL {
                lines.append("")
                lines.append("[打开原始链接](\(pageURL.absoluteString))")
            }
            lines.append("")
        }
        return lines.joined(separator: "\n")
    }

    private static func html(_ items: [LibraryItem]) -> String {
        let body = items.map { item in
            let tags = item.aiTags.isEmpty ? "" : "<p class=\"tags\">\(item.aiTags.map(escaped).joined(separator: " · "))</p>"
            let caption = item.caption.map { "<p>\(escaped($0))</p>" } ?? ""
            let summary = item.aiSummary.isEmpty ? "" : "<h3>AI 摘要</h3><p>\(escaped(item.aiSummary))</p>"
            let transcript = item.aiTranscript.map { "<h3>音频转写</h3><pre>\(escaped($0))</pre>" } ?? ""
            let link = item.pageURL.map { "<p><a href=\"\(escaped($0.absoluteString))\">打开原始链接</a></p>" } ?? ""
            return """
            <article>
              <h2>\(escaped(item.title))</h2>
              <p class="meta">\(escaped(item.sourceEnum.displayName)) · \(escaped(item.kindEnum.displayName)) · \(escaped(item.author ?? "—"))</p>
              \(tags)
              \(caption)
              \(summary)
              \(transcript)
              \(link)
            </article>
            """
        }.joined(separator: "\n")
        return """
        <!doctype html>
        <html lang="zh-Hans">
        <head>
          <meta charset="utf-8">
          <title>拾帧导出</title>
          <style>
            body { font-family: -apple-system, BlinkMacSystemFont, "PingFang SC", sans-serif; max-width: 760px; margin: 40px auto; padding: 0 20px; line-height: 1.6; }
            article { border-bottom: 1px solid #ddd; padding-bottom: 24px; margin-bottom: 24px; }
            .meta, .tags { color: #666; font-size: 14px; }
            pre { white-space: pre-wrap; }
          </style>
        </head>
        <body>
          <h1>拾帧导出</h1>
          <p>共 \(items.count) 条</p>
          \(body)
        </body>
        </html>
        """
    }

    private static func csv(_ items: [LibraryItem]) -> String {
        var rows = ["标题,平台,类型,作者,创作者,标签,摘要,原始链接,保存时间"]
        for item in items {
            rows.append([
                item.title,
                item.sourceEnum.displayName,
                item.kindEnum.displayName,
                item.author ?? "",
                item.creator?.name ?? "",
                item.aiTags.joined(separator: " "),
                item.aiSummary,
                item.pageURLString,
                ISO8601DateFormatter().string(from: item.createdAt)
            ].map(csvField).joined(separator: ","))
        }
        return rows.joined(separator: "\n")
    }

    private static func csvField(_ value: String) -> String {
        let escaped = value.replacingOccurrences(of: "\"", with: "\"\"")
        return "\"\(escaped)\""
    }

    private static func escaped(_ value: String) -> String {
        value
            .replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
    }
}
