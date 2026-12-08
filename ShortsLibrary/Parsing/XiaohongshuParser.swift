import Foundation

struct XiaohongshuParser: PlatformParser {
    let source: MediaSource = .xiaohongshu
    let supportedHosts = ["xiaohongshu.com", "xhslink.com", "xhslink.cn"]

    func parse(url: URL) async throws -> ParsedMedia {
        let loaded: (String, URL)
        if let captured = try? await PublicPageLoader.loadXiaohongshuWithCapture(url: url),
           captured.0.localizedCaseInsensitiveContains("sns-webpic")
                || captured.0.localizedCaseInsensitiveContains("noteDetailMap")
                || captured.0.localizedCaseInsensitiveContains("sns-video") {
            loaded = captured
        } else {
            loaded = try await PublicPageLoader.load(url: url)
        }
        let (html, finalURL) = loaded
        let metadata = HTMLMetadataExtractor.extract(html: html, finalURL: finalURL)
        let page = extractPageData(from: html)

        guard let sourceId = extractSourceID(from: finalURL, html: html) else {
            throw AppError.parsingFailed("无法提取小红书笔记 ID")
        }

        return try makeParsedMedia(
            metadata: metadata,
            page: page,
            html: html,
            finalURL: finalURL,
            sourceId: sourceId
        )
    }

    func makeParsedMedia(
        metadata: PageMetadata,
        page: PageData,
        html: String,
        finalURL: URL,
        sourceId: String
    ) throws -> ParsedMedia {
        let authorIdentity = AuthorExtractor.extract(platform: .xiaohongshu, html: html, url: finalURL)
        let metadataAssets = metadata.imageURLs.compactMap { url -> ImageAsset? in
            let host = url.host()?.lowercased() ?? ""
            guard host.contains("sns-webpic") else { return nil }
            guard !["mp4", "m3u8", "mov", "webm"].contains(url.pathExtension.lowercased()) else { return nil }
            guard let fileID = fileID(from: url.absoluteString),
                  let original = originalImageURL(fileID: fileID) else { return nil }
            return ImageAsset(url: original, livePhotoVideo: nil)
        }

        var orderedAssets: [ImageAsset] = []
        var seenImage = Set<String>()
        for asset in metadataAssets + page.assets {
            let key = asset.url.mediaDedupeKey
            guard seenImage.insert(key).inserted else {
                if asset.livePhotoVideo != nil,
                   let index = orderedAssets.firstIndex(where: {
                       $0.url.mediaDedupeKey == key && $0.livePhotoVideo == nil
                   }) {
                    orderedAssets[index] = asset
                }
                continue
            }
            orderedAssets.append(asset)
        }

        let videos = videoCandidates(metadata: metadata, page: page, html: html)
        let images = MediaQualityHeuristic.sortedImages(orderedAssets.map(\.url))
        let livePhotoVideos = orderedAssets.map(\.livePhotoVideo)
        let hasLivePhoto = livePhotoVideos.contains { $0 != nil }
        let kind = MediaKindResolver.resolve(
            videos: videos.count,
            images: images.count,
            audios: 0,
            isDynamic: hasLivePhoto
        )

        guard !videos.isEmpty || !images.isEmpty else {
            throw AppError.noMedia
        }

        return ParsedMedia(
            source: .xiaohongshu,
            sourceId: sourceId,
            kind: kind,
            title: metadata.title ?? page.title ?? "小红书笔记 \(sourceId)",
            author: metadata.author,
            caption: metadata.description ?? page.desc,
            pageURL: finalURL,
            coverURL: metadata.image ?? MediaQualityHeuristic.bestCover(from: images),
            images: images,
            livePhotoVideos: livePhotoVideos,
            videos: videos,
            audioURL: nil,
            needsAudioMux: false,
            authorID: authorIdentity.userID,
            authorUniqueID: authorIdentity.uniqueID,
            authorProfileURL: authorIdentity.profileURL
        )
    }

    struct ImageAsset {
        let url: URL
        let livePhotoVideo: URL?
    }

    struct PageData {
        var title: String?
        var desc: String?
        var assets: [ImageAsset] = []
        var videos: [URL] = []
        var noWatermarkVideos: Set<URL> = []

        var images: [URL] { assets.map(\.url) }
        var livePhotoVideos: [URL?] { assets.map(\.livePhotoVideo) }
    }

    func videoCandidates(metadata: PageMetadata, page: PageData, html: String) -> [VideoCandidate] {
        var videoURLs = metadata.videoURLs + page.videos
        videoURLs = unique(videoURLs)
        let noWatermarkKeys = Set(page.noWatermarkVideos.map(\.mediaDedupeKey))
        let qualityHints = videoQualityHints(from: html)

        return videoURLs.map { url in
            let noWatermark = noWatermarkKeys.contains(url.mediaDedupeKey)
            return MediaQualityHeuristic.videoCandidate(
                for: url,
                hint: qualityHints[url]
                    ?? qualityHints[baseURL(from: url) ?? url]
                    ?? metadata.videoQualityHints[url],
                sourceField: noWatermark ? "originVideoKey" : "sns-video",
                prefersNoWatermark: noWatermark,
                isWatermarked: !noWatermark
            )
        }
    }

    func extractPageData(from html: String) -> PageData {
        var result = PageData()

        result.title = firstCapture(
            pattern: #"<meta[^>]+(?:name|property)=["']og:title["'][^>]+content=["']([^"']+)["'][^>]*>"#,
            in: html
        ).map(decode)

        result.desc = firstCapture(
            pattern: #""desc"\s*:\s*"((?:[^"\\]|\\.)*)""#,
            in: html
        ).map(decode)

        result.assets = extractImageAssets(from: html)

        if result.assets.isEmpty {
            let imagePattern = #"content=["'](https?://sns-webpic-[^"']+)["']"#
            for raw in captures(pattern: imagePattern, in: html) {
                guard let url = makeURL(from: raw),
                      let fileID = fileID(from: url.absoluteString),
                      let original = originalImageURL(fileID: fileID),
                      !result.assets.contains(where: { $0.url == original }) else { continue }
                result.assets.append(ImageAsset(url: original, livePhotoVideo: nil))
            }
        }

        // originVideoKey 指向原始 CDN 文件（无水印），og:video 的 sns-video 地址是带水印的播放流。
        // 优先把无水印地址放在候选列表最前面，并在标记中保留该信息供排序使用。
        for key in ["originVideoKey", "origin_video_key"] {
            let pattern = #""\#(key)"\s*:\s*"((?:[^"\\]|\\.)*)""#
            guard let raw = firstCapture(pattern: pattern, in: html),
                  let url = originVideoURL(key: raw) else { continue }
            result.noWatermarkVideos.insert(url)
            if !result.videos.contains(url) { result.videos.insert(url, at: 0) }
        }

        let videoPattern = #"content=["'](https?://sns-video-[^"']+)["']"#
        for raw in captures(pattern: videoPattern, in: html) {
            guard let url = makeURL(from: raw) else { continue }
            if !result.videos.contains(url) { result.videos.append(url) }
        }

        // Live Photo 的 masterUrl 只作为图片配对视频保存在 imageList 项中，
        // 不能加入普通视频候选，否则整条笔记会被判成 .video 而丢失图片与 LIVE 配对。
        return result
    }

    private func extractImageAssets(from html: String) -> [ImageAsset] {
        var assets: [ImageAsset] = []
        for key in ["imageList", "image_list", "images"] {
            for raw in jsonArrays(forKey: key, in: html) {
                guard let data = raw.data(using: .utf8),
                      let array = try? JSONSerialization.jsonObject(with: data) as? [Any] else { continue }
                for item in array {
                    guard let dictionary = item as? [String: Any],
                          let imageURL = noteImageURL(in: dictionary) else { continue }
                    assets.append(ImageAsset(
                        url: imageURL,
                        livePhotoVideo: livePhotoVideoURL(in: dictionary)
                    ))
                }
                if !assets.isEmpty { break }
            }
            if !assets.isEmpty { break }
        }
        var seen = Set<String>()
        return assets.filter { seen.insert($0.url.mediaDedupeKey).inserted }
    }

    private func noteImageURL(in dictionary: [String: Any]) -> URL? {
        if let fileID = dictionary["fileId"] as? String, !fileID.isEmpty,
           let url = originalImageURL(fileID: fileID) {
            return url
        }

        var candidates: [String] = []
        if let raw = dictionary["urlDefault"] as? String { candidates.append(raw) }
        if let infoList = dictionary["infoList"] as? [Any] {
            for scene in ["H5_DTL", "CRD_WM_WEBP", "WB_DFT", "WB_WEBP"] {
                for entry in infoList {
                    guard let info = entry as? [String: Any] else { continue }
                    guard (info["imageScene"] as? String)?.uppercased() == scene,
                          let raw = info["url"] as? String else { continue }
                    candidates.append(raw)
                }
            }
            for entry in infoList {
                guard let info = entry as? [String: Any] else { continue }
                let scene = (info["imageScene"] as? String)?.uppercased() ?? ""
                guard scene.isEmpty, let raw = info["url"] as? String else { continue }
                candidates.append(raw)
            }
        }
        if let raw = dictionary["url"] as? String { candidates.append(raw) }

        for raw in candidates {
            guard isNoteImageString(raw),
                  let fileID = fileID(from: raw),
                  let url = originalImageURL(fileID: fileID) else { continue }
            return url
        }
        return nil
    }

    private func fileID(from raw: String) -> String? {
        let cleaned = decode(raw)
            .replacingOccurrences(of: "\\u002F", with: "/")
            .replacingOccurrences(of: "\\/", with: "/")
        guard let url = URL(string: cleaned),
              let host = url.host()?.lowercased(),
              host.contains("xhscdn") || host.contains("xiaohongshu") else { return nil }
        let path = url.path
        let parts = path.split(separator: "/").map(String.init)
        guard let last = parts.last else { return nil }
        let file = last.split(separator: "!").first.map(String.init) ?? last
        guard parts.count >= 3 else { return file }
        // sns-webpic 的路径形如 /yyyymmddHHmm/<hash>/[notes_uhdr/]<fileId>!...，
        // 保留 notes_uhdr / notes_pre_post 这类前缀，原图 CDN 才能命中。
        let prefix = parts.dropFirst(2).dropLast().filter { !$0.isEmpty }
        return (prefix + [file]).joined(separator: "/")
    }

    private func originalImageURL(fileID: String) -> URL? {
        URL(string: "https://ci.xiaohongshu.com/\(fileID)")
    }

    private func isNoteImageString(_ raw: String) -> Bool {
        guard let url = makeURL(from: raw) else { return false }
        return isNoteImage(url)
    }

    private func livePhotoVideoURL(in dictionary: [String: Any]) -> URL? {
        guard dictionary["livePhoto"] as? Bool == true,
              let stream = dictionary["stream"] as? [String: Any] else { return nil }
        for codec in ["h264", "h265", "h266", "av1"] {
            guard let items = stream[codec] as? [Any] else { continue }
            for entry in items {
                guard let info = entry as? [String: Any] else { continue }
                if let raw = info["masterUrl"] as? String,
                   let url = makeURL(from: raw) {
                    return url
                }
                if let backups = info["backupUrls"] as? [String],
                   let first = backups.first,
                   let url = makeURL(from: first) {
                    return url
                }
            }
        }
        return nil
    }

    private func jsonArrays(forKey key: String, in text: String) -> [String] {
        var arrays: [String] = []
        let marker = "\"\(key)\""
        var cursor = text.startIndex
        while cursor < text.endIndex,
              let found = text.range(of: marker, range: cursor..<text.endIndex) {
            var index = found.upperBound
            while index < text.endIndex, text[index] != "[" {
                if text[index] == "{" || text[index] == "\"" { break }
                index = text.index(after: index)
            }
            guard index < text.endIndex, text[index] == "[" else {
                cursor = found.upperBound
                continue
            }
            let start = index
            var depth = 0
            var inString = false
            var escaped = false
            var end: String.Index?
            while index < text.endIndex {
                let char = text[index]
                if inString {
                    if escaped { escaped = false }
                    else if char == "\\" { escaped = true }
                    else if char == "\"" { inString = false }
                } else {
                    if char == "\"" { inString = true }
                    else if char == "[" { depth += 1 }
                    else if char == "]" {
                        depth -= 1
                        if depth == 0 { end = index; break }
                    }
                }
                index = text.index(after: index)
            }
            guard let end else { break }
            arrays.append(String(text[start...end]))
            cursor = text.index(after: end)
        }
        return arrays
    }

    private func isNoteImage(_ url: URL) -> Bool {
        let host = url.host()?.lowercased() ?? ""
        let path = url.path.lowercased()
        guard host.contains("xhscdn") || host.contains("xiaohongshu") else { return false }
        guard !host.contains("avatar") && !path.contains("avatar") else { return false }
        return host.contains("sns-webpic")
            || path.contains("image")
            || ["jpg", "jpeg", "png", "webp", "gif", "apng"].contains(url.pathExtension.lowercased())
    }

    private func extractSourceID(from url: URL, html: String) -> String? {
        let components = url.pathComponents.filter { $0 != "/" }
        if let last = components.last,
           last.count == 24,
           last.allSatisfy(\.isHexDigit) {
            return last
        }

        let patterns = [
            #"/explore/([a-zA-Z0-9]{16,32})"#,
            #"/discovery/item/([a-zA-Z0-9]{16,32})"#,
            #""noteId"\s*:\s*"([^"]+)""#,
            #""note_id"\s*:\s*"([^"]+)""#
        ]
        for pattern in patterns {
            if let id = firstCapture(pattern: pattern, in: html) {
                return id
            }
        }
        return nil
    }

    private func unique(_ urls: [URL]) -> [URL] {
        URL.dedupeMedia(urls)
    }

    private func makeURL(from raw: String) -> URL? {
        var value = decode(raw)
            .replacingOccurrences(of: "%5C", with: "")
            .replacingOccurrences(of: "\\", with: "")
        if value.hasPrefix("//") { value = "https:" + value }
        guard let url = URL(string: value),
              ["http", "https"].contains(url.scheme?.lowercased() ?? "") else { return nil }
        return url
    }

    private func originVideoURL(key raw: String) -> URL? {
        let value = decode(raw)
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard !value.isEmpty else { return nil }
        if value.hasPrefix("http://") || value.hasPrefix("https://") {
            return URL(string: value)
        }
        return URL(string: "https://sns-video-bd.xhscdn.com/\(value)")
    }

    private func decode(_ raw: String) -> String {
        var value = raw
            .replacingOccurrences(of: #"\\u002F"#, with: "/")
            .replacingOccurrences(of: #"\u002F"#, with: "/")
            .replacingOccurrences(of: #"\\/"#, with: "/")
            .replacingOccurrences(of: #"\/"#, with: "/")
        let entities = [
            ("&amp;", "&"),
            ("&quot;", "\""),
            ("&#39;", "'"),
            ("&lt;", "<"),
            ("&gt;", ">"),
            ("&nbsp;", " ")
        ]
        for (token, replacement) in entities {
            value = value.replacingOccurrences(of: token, with: replacement)
        }
        value = value.trimmingCharacters(in: CharacterSet(charactersIn: "\\"))

        let escaped = value.replacingOccurrences(of: "\"", with: "\\\"")
        if let data = "\"\(escaped)\"".data(using: .utf8),
           let decoded = try? JSONSerialization.jsonObject(with: data) as? String {
            return decoded.trimmingCharacters(in: CharacterSet(charactersIn: "\\"))
        }
        return value
    }

    private func baseURL(from url: URL) -> URL? {
        guard var components = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return nil }
        components.query = nil
        components.fragment = nil
        return components.url
    }

    private func videoQualityHints(from html: String) -> [URL: VideoQualityHint] {
        var hints: [URL: VideoQualityHint] = [:]
        func store(_ hint: VideoQualityHint, for url: URL) {
            for key in [url, baseURL(from: url)].compactMap({ $0 }) {
                let current = (hints[key]?.width ?? 0) * (hints[key]?.height ?? 0)
                if (hint.width ?? 0) * (hint.height ?? 0) > current { hints[key] = hint }
            }
        }

        let pattern = #""mediaV2"\s*:\s*"((?:[^"\\]|\\.)*)""#
        for raw in captures(pattern: pattern, in: html) {
            guard let data = decode(raw).data(using: .utf8),
                  let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let stream = object["stream"] as? [String: Any] else { continue }
            for codec in ["h264", "h265", "h266", "av1"] {
                guard let items = stream[codec] as? [[String: Any]] else { continue }
                for item in items {
                    let hint = VideoQualityHint(
                        width: item["width"] as? Int,
                        height: item["height"] as? Int,
                        bitrate: (item["avg_bitrate"] as? Int) ?? (item["video_bitrate"] as? Int),
                        quality: item["quality_type"] as? String
                    )
                    var urls: [URL] = []
                    if let master = item["master_url"] as? String, let url = makeURL(from: master) {
                        urls.append(url)
                    }
                    if let backups = item["backup_urls"] as? [String] {
                        urls.append(contentsOf: backups.compactMap { makeURL(from: $0) })
                    }
                    for url in urls { store(hint, for: url) }
                }
            }
        }

        for raw in jsonArrays(forKey: "imageList", in: html) {
            guard let data = raw.data(using: .utf8),
                  let items = try? JSONSerialization.jsonObject(with: data) as? [Any] else { continue }
            for item in items {
                guard let image = item as? [String: Any],
                      image["livePhoto"] as? Bool == true,
                      let width = image["width"] as? Int,
                      let height = image["height"] as? Int,
                      let stream = image["stream"] as? [String: Any] else { continue }
                let hint = VideoQualityHint(width: width, height: height, bitrate: nil, quality: nil)
                for codec in ["h264", "h265", "h266", "av1"] {
                    guard let entries = stream[codec] as? [[String: Any]] else { continue }
                    for entry in entries {
                        if let master = entry["masterUrl"] as? String, let url = makeURL(from: master) {
                            store(hint, for: url)
                        }
                        if let backups = entry["backupUrls"] as? [String] {
                            for raw in backups {
                                if let url = makeURL(from: raw) { store(hint, for: url) }
                            }
                        }
                    }
                }
            }
        }
        return hints
    }

    private func firstCapture(pattern: String, in text: String) -> String? {
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return nil }
        let ns = text as NSString
        let range = NSRange(location: 0, length: ns.length)
        guard let match = regex.firstMatch(in: text, options: [], range: range),
              match.numberOfRanges > 1 else { return nil }
        let r = match.range(at: 1)
        guard r.location != NSNotFound else { return nil }
        return ns.substring(with: r)
    }

    private func captures(pattern: String, in text: String) -> [String] {
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return [] }
        let ns = text as NSString
        let range = NSRange(location: 0, length: ns.length)
        return regex.matches(in: text, options: [], range: range).compactMap { match in
            guard match.numberOfRanges > 1 else { return nil }
            let r = match.range(at: 1)
            guard r.location != NSNotFound else { return nil }
            return ns.substring(with: r)
        }
    }
}
