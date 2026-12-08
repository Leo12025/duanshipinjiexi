import XCTest
@testable import ShortsLibrary

final class ParserTests: XCTestCase {
    func testLinkExtraction() async {
        let text = "分享文案 https://www.douyin.com/video/7123456789012345678 复制打开"
        XCTAssertEqual(
            LinkExtractor.firstURL(in: text)?.absoluteString,
            "https://www.douyin.com/video/7123456789012345678"
        )
        let platform = await LinkIngestService.detectPlatform(in: text)
        XCTAssertEqual(platform, "抖音")
    }

    func testSchemeLessShortLinkExtraction() {
        XCTAssertEqual(
            LinkExtractor.firstURL(in: "v.douyin.com/abc12345")?.absoluteString,
            "https://v.douyin.com/abc12345"
        )
    }

    func testParseCacheFailureShortCircuit() {
        let url = URL(string: "https://www.douyin.com/video/testfailure")!
        ParseCache.clear()
        ParseCache.markFailure(for: url, loggedIn: false)
        XCTAssertNil(ParseCache.parsed(for: url, loggedIn: false))
        XCTAssertTrue(ParseCache.hasRecentFailure(for: url, loggedIn: false))
    }

    func testKuaishouShareTextExtraction() {
        let text = #"""
        https://v.kuaishou.com/KLn1EMbt 普通的一天里，也藏着不动声色的喜欢"少年感 "阳光帅气 "记录美好时光 该作品在快手被播放过2.3万次，点击链接，打开【快手】直接观看！
        """#
        XCTAssertEqual(
            LinkExtractor.firstURL(in: text)?.absoluteString,
            "https://v.kuaishou.com/KLn1EMbt"
        )
    }

    func testMetadataExtraction() {
        let html = """
        <html><head>
        <meta property="og:title" content="测试视频">
        <meta property="og:video" content="https://cdn.example.com/video.mp4">
        <meta property="og:image" content="https://cdn.example.com/cover.jpg">
        <meta name="author" content="作者A">
        </head></html>
        """
        let metadata = HTMLMetadataExtractor.extract(
            html: html,
            finalURL: URL(string: "https://www.douyin.com/video/1")!
        )
        XCTAssertEqual(metadata.title, "测试视频")
        XCTAssertEqual(metadata.author, "作者A")
        XCTAssertEqual(metadata.videoURLs.count, 1)
        XCTAssertEqual(metadata.imageURLs.count, 1)
    }

    func testKuaishouMobileUserAgent() {
        let kuaishouURL = URL(string: "https://v.kuaishou.com/KLn1EMbt")!
        XCTAssertEqual(NetworkClient.userAgent(for: kuaishouURL), NetworkClient.mobileUserAgent)

        let douyinURL = URL(string: "https://www.douyin.com/video/1")!
        XCTAssertEqual(NetworkClient.userAgent(for: douyinURL), NetworkClient.defaultUserAgent)
    }

    func testKuaishouMobileMetadataExtraction() {
        let html = #"""
        {"photoId":"3xg9pj34ceerfeu","coverUrls":[{"cdn":"p23.a.yximgs.com","url":"https://p23.a.yximgs.com/upic/2026/11/21/17/cover.jpg"}],"manifest":{"video":{"adaptationSet":[{"representation":[{"backupUrl":["https://v1.kwaicdn.com/upic/2026/11/21/17/video.mp4?pkey=abc&tt=b"]}]}]}}}
        """#
        let metadata = HTMLMetadataExtractor.extract(
            html: html,
            finalURL: URL(string: "https://m.gifshow.com/fw/photo/3xg9pj34ceerfeu")!
        )
        XCTAssertTrue(metadata.videoURLs.contains { $0.host() == "v1.kwaicdn.com" })
        XCTAssertTrue(metadata.imageURLs.contains { $0.host() == "p23.a.yximgs.com" })
    }

    func testKuaishouTitleUsesCaptionInsteadOfWechatPopup() {
        let html = #"""
        <script>window.INIT_STATE = {"quickAppStrategy":{"popupConfig":{"title":"即将离开微信，打开其他应用","confirmText":"确定"}},"strongMessage":{"default":{"title":"去快手享超清画质"}},"photo":{"userName":"瑞瑞","caption":"一起踢球吗 #10后 #初中生 #体育生","photoId":"3xg9pj34ceerfeu"}}</script>
        """#
        let metadata = HTMLMetadataExtractor.extract(
            html: html,
            finalURL: URL(string: "https://m.gifshow.com/fw/photo/3xg9pj34ceerfeu")!
        )
        XCTAssertNil(metadata.title)
        XCTAssertEqual(metadata.description, "一起踢球吗 #10后 #初中生 #体育生")
        XCTAssertEqual(
            KuaishouParser.resolvedTitle(metadata: metadata, sourceID: "3xg9pj34ceerfeu"),
            "一起踢球吗 #10后 #初中生 #体育生"
        )
    }

    func testKuaishouTitleFallbackIgnoresWechatPopup() {
        var metadata = PageMetadata(
            finalURL: URL(string: "https://v.kuaishou.com/abc12345")!,
            rawHTML: ""
        )
        metadata.title = "作品标题"
        XCTAssertEqual(
            KuaishouParser.resolvedTitle(metadata: metadata, sourceID: "3xg9pj34ceerfeu"),
            "作品标题"
        )
        metadata.title = "即将离开微信，打开其他应用"
        XCTAssertEqual(
            KuaishouParser.resolvedTitle(metadata: metadata, sourceID: "3xg9pj34ceerfeu"),
            "快手内容 3xg9pj34ceerfeu"
        )
    }

    func testDouyinDetailExtractionFromRouterData() {
        let html = #"""
        <script>window._ROUTER_DATA = {"aweme_detail":{"aweme_id":"7711741462283352058","video":{"play_addr":{"url_list":["https://v3-web.douyinvod.com/video.mp4"]}},"image_posters":{"url_list":["https://p3.douyinpic.com/obj/aweme_images/cover.jpg"]}}}</script>
        """#
        let detail = DouyinParser().extractDetail(from: html)
        XCTAssertEqual(detail.sourceID, "7711741462283352058")
        XCTAssertTrue(detail.videos.contains {
            $0.url.absoluteString.contains("douyinvod.com/video.mp4") && $0.context.contains("play_addr")
        })
        XCTAssertTrue(detail.images.contains { $0.absoluteString.contains("douyinpic.com") })
    }

    func testDouyinRelativePlayURI() {
        let html = #"""
        <script>window._ROUTER_DATA = {"aweme_detail":{"video":{"play_addr":{"uri":"/aweme/v1/play/?video_id=abc"}}}}</script>
        """#
        let detail = DouyinParser().extractDetail(from: html)
        XCTAssertTrue(detail.videos.contains {
            $0.url.host() == "aweme.snssdk.com" && $0.url.path.contains("/play/")
        })
    }

    func testNoWatermarkCandidatePreferred() {
        let cleanURL = URL(string: "https://v3-web.douyinvod.com/video/clean.mp4")!
        let watermarkedURL = URL(string: "https://v3-web.douyinvod.com/video/download.mp4")!
        let clean = MediaQualityHeuristic.videoCandidate(
            for: cleanURL,
            sourceField: "play_addr",
            prefersNoWatermark: true
        )
        let watermarked = MediaQualityHeuristic.videoCandidate(
            for: watermarkedURL,
            sourceField: "download_addr",
            isWatermarked: true
        )
        let parsed = ParsedMedia(
            source: .douyin,
            sourceId: "7711741462283352058",
            kind: .video,
            title: "测试",
            author: nil,
            caption: nil,
            pageURL: URL(string: "https://www.douyin.com/video/7711741462283352058")!,
            coverURL: nil,
            images: [],
            videos: [watermarked, clean],
            audioURL: nil,
            needsAudioMux: false
        )

        XCTAssertEqual(parsed.bestVideo?.url, cleanURL)
        XCTAssertEqual(parsed.fallbackVideos.first?.url, watermarkedURL)
    }

    func testVideoStreamURLNotTreatedAsImage() {
        let html = #"""
        <script>window.__INITIAL_STATE__={"note":{"noteDetailMap":{"n1":{"note":{"imageList":[{"infoList":[{"url":"https://sns-video-qc.xhscdn.com/stream/1/10/19/file_19.mp4?sign=abc"}]}]}}}}}}</script>
        """#
        let metadata = HTMLMetadataExtractor.extract(
            html: html,
            finalURL: URL(string: "https://www.xiaohongshu.com/explore/n1")!
        )
        XCTAssertFalse(metadata.imageURLs.contains { $0.pathExtension == "mp4" })
    }

    func testKuaishouCDNHostNotParsedAsResolution() {
        let url = URL(string: "https://v23-3.kwaicdn.com/schedule/2408x874cx0x31xx15z/media_720p_b.mp4?tt=b")!
        let candidate = MediaQualityHeuristic.videoCandidate(for: url)
        XCTAssertNil(candidate.width)
        XCTAssertEqual(candidate.height, 720)
        XCTAssertEqual(candidate.quality, "720p")
    }

    func testDouyinDetailDedupesTemplateVariants() {
        let html = #"""
        <script>{"aweme_detail":{"aweme_id":"7712067669570895026","images":[{"url_list":["https://p3.douyinpic.com/tos-cn-i/x~tplv-dy-aweme-images:q75.webp?biz_tag=aweme_images","https://p11.douyinpic.com/tos-cn-i/x~tplv-dy-water-v2:q75.webp?biz_tag=aweme_images"]}],"music_info":{"cover":{"url_list":["https://p11.douyinpic.com/aweme/100x100/music.jpeg"]}}}}</script>
        """#
        let detail = DouyinParser().extractDetail(from: html)
        XCTAssertEqual(detail.images.count, 1)
        XCTAssertTrue(detail.images.first?.path.contains("aweme-images:q75") == true)
    }

    func testDouyinAudioExtraction() {
        let html = #"""
        <script>window._ROUTER_DATA = {"aweme_detail":{"video":{"play_addr":{"url_list":["https://v3-web.douyinvod.com/video.mp4"]}},"music_info":{"audio_url":{"url_list":["https://sf1-cdn-tos.douyinstatic.com/obj/audio.mp3"]}}}}</script>
        """#
        let detail = DouyinParser().extractDetail(from: html)
        XCTAssertEqual(detail.audioURL?.pathExtension, "mp3")
        XCTAssertTrue(detail.videos.contains {
            $0.url.absoluteString.contains("douyinvod.com/video.mp4")
        })
    }

    func testDouyinBuildPlayURLFromURI() {
        let uri = "v0200fg10000dc2ojrvog65j90it6nhg"
        let html = #"""
        <script>{"aweme_detail":{"video":{"play_addr":{"uri":"v0200fg10000dc2ojrvog65j90it6nhg","url_list":[]}}}}</script>
        """#
        let detail = DouyinParser().extractDetail(from: html)
        XCTAssertEqual(detail.playURI, uri)
        XCTAssertEqual(
            DouyinParser.buildPlayURL(from: uri)?.absoluteString,
            "https://aweme.snssdk.com/aweme/v1/play/?video_id=v0200fg10000dc2ojrvog65j90it6nhg&ratio=0p&line=1"
        )
        XCTAssertNil(DouyinParser.buildPlayURL(from: "7700000000000000000"))
    }

    func testDouyinPlaywmVariant() {
        let html = #"""
        <script>window._ROUTER_DATA = {"aweme_detail":{"download_addr":{"url_list":["https://aweme.snssdk.com/aweme/v1/playwm/?video_id=abc"]}}}</script>
        """#
        let detail = DouyinParser().extractDetail(from: html)
        XCTAssertTrue(detail.videos.contains {
            $0.url.path.contains("/play/")
                && $0.context.contains("play_addr")
                && $0.isConvertedNoWatermark
        })
        XCTAssertTrue(detail.videos.contains {
            $0.url.path.contains("/playwm/") && $0.context.contains("download_addr")
        })
    }

    func testDouyinBitrateSourcesExtraction() {
        let html = #"""
        <script>{"aweme_detail":{"video":{"bit_rate":[{"bitrate":4000000,"gear_name":"1080p","play_addr":{"url_list":["https://v3-web.douyinvod.com/video/1080.mp4"]}},{"bitrate":1000000,"gear_name":"720p","play_addr":{"url_list":["https://v3-web.douyinvod.com/video/720.mp4"]}}]}}}</script>
        """#
        let detail = DouyinParser().extractDetail(from: html)
        let bitrateSources = detail.videos.filter { $0.context.contains("bit_rate") }
        XCTAssertEqual(bitrateSources.count, 2)
        XCTAssertTrue(bitrateSources.contains { $0.context.contains("bitrate=4000000") })
        XCTAssertTrue(bitrateSources.contains {
            $0.url.absoluteString.contains("1080.mp4") && $0.context.contains("gear_name=1080p")
        })
    }

    func testDouyinLivePhotoCompatibilityKeepsStaticAndVideoPair() {
        let html = #"""
        <script>{"aweme_detail":{"aweme_id":"7712104619417398250","images":[
          {"url_list":["https://p3.douyinpic.com/obj/aweme_images/static1.jpg?x=1"],"live_photo_type":1,"video":{"play_addr":{"url_list":["https://v3-web.douyinvod.com/live1.mp4?x=1&watermark=1&logo_name=a"]}}},
          {"url_list":["https://p3.douyinpic.com/obj/aweme_images/static2.jpg"]}
        ]}}</script>
        """#
        let detail = DouyinParser().extractDetail(from: html)
        XCTAssertEqual(detail.images.count, 2)
        XCTAssertEqual(detail.livePhotoAssets.count, 2)
        let paired = DouyinParser.alignedLivePhotoVideos(for: detail.images, assets: detail.livePhotoAssets)
        XCTAssertEqual(paired.count, 2)
        XCTAssertEqual(paired[0]?.absoluteString, "https://v3-web.douyinvod.com/live1.mp4?x=1")
        XCTAssertNil(paired[1])
        XCTAssertFalse(detail.videos.contains { $0.url.absoluteString.contains("live1.mp4") })
    }

    func testDouyinIDFallbacks() {
        XCTAssertEqual(
            LinkExtractor.sourceId(from: URL(string: "https://www.douyin.com/aweme/detail/7712104619417398250")!),
            "7712104619417398250"
        )
        XCTAssertEqual(
            LinkExtractor.sourceId(from: URL(string: "https://www.douyin.com/video/1?aweme_id=7712104619417398250")!),
            "7712104619417398250"
        )
        XCTAssertEqual(
            DouyinParser.extractSourceID(
                from: URL(string: "https://www.douyin.com/video/1")!,
                html: #"{"itemId":"7712104619417398250"}"#
            ),
            "7712104619417398250"
        )
    }

    func testDouyinImagesDedupeIgnoringQuery() {
        let html = #"""
        <script>{"aweme_detail":{"images":[
          {"url_list":["https://p3.douyinpic.com/obj/aweme_images/same.jpg?a=1"]},
          {"url_list":["https://p3.douyinpic.com/obj/aweme_images/same.jpg?b=2"]}
        ]}}</script>
        """#
        let detail = DouyinParser().extractDetail(from: html)
        XCTAssertEqual(detail.images.count, 1)
    }

    func testDouyinQualityTypeNameContext() {
        let html = #"""
        <script>{"aweme_detail":{"video":{"bit_rate":[{"bitrate":4000000,"quality_type":{"name":"1080p"},"play_addr":{"url_list":["https://v3-web.douyinvod.com/video/q1080.mp4"]}}]}}}</script>
        """#
        let detail = DouyinParser().extractDetail(from: html)
        XCTAssertTrue(detail.videos.contains { $0.context.contains("quality_type=1080p") })
    }

    func testQualityHintFromStructuredJSON() {
        let html = #"""
        {"url":"https://cdn.example.com/video.mp4","width":1920,"height":1080,"bitrate":3000000}
        """#
        let metadata = HTMLMetadataExtractor.extract(
            html: html,
            finalURL: URL(string: "https://www.douyin.com/video/1")!
        )
        let url = URL(string: "https://cdn.example.com/video.mp4")!
        let hint = metadata.videoQualityHints[url]
        XCTAssertEqual(hint?.width, 1920)
        XCTAssertEqual(hint?.height, 1080)
        let candidate = MediaQualityHeuristic.videoCandidate(for: url, hint: hint)
        XCTAssertEqual(candidate.quality, "1920x1080")
    }

    func testShareTextAndLinkPayload() {
        let item = LibraryItem(
            source: .douyin,
            sourceId: "7711741462283352058",
            kind: .video,
            title: "标题",
            author: nil,
            caption: "  原始文案  ",
            pageURL: URL(string: "https://www.douyin.com/video/7711741462283352058")!
        )
        let expected = "原始文案\nhttps://www.douyin.com/video/7711741462283352058"
        XCTAssertEqual(SharePayload.textAndLink(for: item), expected)

        let items = SharePayload.textAndLinkItems(for: item)
        XCTAssertEqual(items.count, 1)
        XCTAssertEqual(items.first as? String, expected)

        item.caption = ""
        XCTAssertEqual(
            SharePayload.textAndLink(for: item),
            "标题\nhttps://www.douyin.com/video/7711741462283352058"
        )
    }

    func testWechatChannelsRecognitionAndSourceID() {
        let shortURL = URL(string: "https://weixin.qq.com/sph/AbC_123456")!
        XCTAssertEqual(ParserRegistry.parser(for: shortURL)?.source, .wechatChannels)
        XCTAssertEqual(
            WechatChannelsParser.extractSourceID(from: shortURL, html: ""),
            "AbC_123456"
        )

        let previewURL = URL(string: "https://channels.weixin.qq.com/finder-preview/xyz987654")!
        XCTAssertEqual(
            WechatChannelsParser.extractSourceID(from: previewURL, html: ""),
            "xyz987654"
        )
    }

    func testWechatChannelsMetadataExtraction() {
        let html = #"""
        <html>
          <meta property="og:title" content="视频号标题">
          <meta property="og:video" content="https://finder.video.qq.com/abc/video.mp4">
          <meta property="og:image" content="https://finder.video.qq.com/abc/cover.jpg">
        </html>
        """#
        let metadata = HTMLMetadataExtractor.extract(
            html: html,
            finalURL: URL(string: "https://weixin.qq.com/sph/AbC_123456")!
        )
        XCTAssertEqual(metadata.title, "视频号标题")
        XCTAssertTrue(metadata.videoURLs.contains {
            $0.host() == "finder.video.qq.com" && $0.pathExtension == "mp4"
        })
        XCTAssertTrue(metadata.imageURLs.contains {
            $0.host() == "finder.video.qq.com" && $0.pathExtension == "jpg"
        })
    }

    func testWechatChannelsFeedInfoExtraction() {
        let html = #"""
        <script>{"data":{"authorInfo":{"nickname":"江西软件职业技术大学"},"feedInfo":{"description":"慌啥子嘛，慢慢来","coverUrl":"https://finder.video.qq.com/251/20304/stodownload?encfilekey=abc&scene=2&picformat=200"}}}</script>
        """#
        let info = WechatChannelsParser.extractFeedInfo(from: html)
        XCTAssertEqual(info.author, "江西软件职业技术大学")
        XCTAssertEqual(info.description, "慌啥子嘛，慢慢来")
        XCTAssertEqual(info.coverURL?.host(), "finder.video.qq.com")
        XCTAssertTrue(info.videoURLs.isEmpty)
    }

    func testXiaohongshuImageListExtraction() {
        let html = #"""
        <script>{"imageList":[
          {"fileId":"fileA","infoList":[{"imageScene":"H5_DTL","url":"http://sns-webpic-qc.xhscdn.com/20260101/hashA/fileA!h5_1080jpg"}]},
          {"fileId":"fileB","infoList":[{"imageScene":"H5_DTL","url":"http://sns-webpic-qc.xhscdn.com/20260101/hashB/fileB!h5_1080jpg"}]}
        ]}</script>
        """#
        let page = XiaohongshuParser().extractPageData(from: html)
        XCTAssertEqual(page.images.count, 2)
        XCTAssertEqual(page.images.map(\.absoluteString), [
            "https://ci.xiaohongshu.com/fileA",
            "https://ci.xiaohongshu.com/fileB"
        ])
    }

    func testXiaohongshuNestedImageListExtraction() {
        let html = #"""
        <script>{"imageList":[{"traceId":"","infoList":[{"imageScene":"H5_DTL","url":"http:\u002F\u002Fsns-webpic-qc.xhscdn.com\u002F20260101\u002FhashA\u002FfileA!h5_1080jpg"},{"imageScene":"H5_PRV","url":"http:\u002F\u002Fsns-webpic-qc.xhscdn.com\u002F20260101\u002FhashB\u002FfileB!style_x"}]}]}</script>
        """#
        let page = XiaohongshuParser().extractPageData(from: html)
        XCTAssertEqual(page.images.map(\.absoluteString), ["https://ci.xiaohongshu.com/fileA"])
    }

    func testXiaohongshuPrefersDetailImageScene() {
        let html = #"""
        <script>{"imageList":[{"infoList":[{"imageScene":"H5_DTL","url":"http://sns-webpic-qc.xhscdn.com/20260101/hashA/detail!h5_1080jpg"},{"imageScene":"H5_PRV","url":"http://sns-webpic-qc.xhscdn.com/20260101/hashB/preview!style_x"}]}]}</script>
        """#
        let page = XiaohongshuParser().extractPageData(from: html)
        XCTAssertEqual(page.images.map(\.absoluteString), ["https://ci.xiaohongshu.com/detail"])
    }

    func testXiaohongshuLivePhotoVideoExtraction() {
        let html = #"""
        <script>{"imageList":[
          {"fileId":"one","livePhoto":true,"infoList":[{"imageScene":"H5_DTL","url":"http://sns-webpic-qc.xhscdn.com/20260101/hashA/one!h5_1080jpg"}],"stream":{"h264":[{"masterUrl":"http://sns-video-v6.xhscdn.com/stream/one.mp4"}]}},
          {"fileId":"two","livePhoto":true,"infoList":[{"imageScene":"H5_DTL","url":"http://sns-webpic-qc.xhscdn.com/20260101/hashB/two!h5_1080jpg"}],"stream":{"h264":[{"masterUrl":"http://sns-video-v6.xhscdn.com/stream/two.mp4"}]}}
        ]}</script>
        """#
        let page = XiaohongshuParser().extractPageData(from: html)
        XCTAssertEqual(page.images.map(\.absoluteString), [
            "https://ci.xiaohongshu.com/one",
            "https://ci.xiaohongshu.com/two"
        ])
        XCTAssertEqual(page.livePhotoVideos.count, 2)
        XCTAssertTrue(page.livePhotoVideos[0]?.absoluteString.contains("one.mp4") == true)
    }

    func testXiaohongshuRealSnapshotStateCaptureFallbacks() throws {
        let noteID = "69d8f08e000000002101140a"
        let firstID = "1040g3k031uphhjvh2qkg5olmniv6d9a7gbn6lt8"
        let secondID = "1040g3k031uphhjvh2qk05olmniv6d9a7derll4g"
        let thirdID = "1040g3k031uphhjvh2qig5olmniv6d9a7pant2co"

        let first: [String: Any] = [
            "fileId": "notes_pre_post/\(firstID)",
            "urlDefault": "http://sns-webpic-qc.xhscdn.com/202607160310/db340886237da8afad10f8c7c3cecc4d/notes_pre_post/\(firstID)!nd_dft_wgth_webp_3",
            "livePhoto": true,
            "infoList": [
                ["imageScene": "WB_PRV", "url": "http://sns-webpic-qc.xhscdn.com/202607160310/5b8e45ec3531c8a43f0a9698c8dc2c04/notes_pre_post/\(firstID)!nd_prv_wgth_webp_3"],
                ["imageScene": "WB_DFT", "url": "http://sns-webpic-qc.xhscdn.com/202607160310/db340886237da8afad10f8c7c3cecc4d/notes_pre_post/\(firstID)!nd_dft_wgth_webp_3"]
            ],
            "stream": [
                "h264": [[
                    "masterUrl": "http://sns-video-v6.xhscdn.com/stream/1/10/19/01e9d8f011572081010050039d776bf670_19.mp4?sign=be63df09266934cd7371a1347c5b49c2&t=6a5c787d",
                    "backupUrls": ["http://sns-bak-v1.xhscdn.com/stream/1/10/19/01e9d8f011572081010050039d776bf670_19.mp4"]
                ]]
            ]
        ]
        let second: [String: Any] = [
            "urlDefault": "http://sns-webpic-qc.xhscdn.com/202607160310/03a40c3eb079200013027f17057fe69a/notes_pre_post/\(secondID)!nd_dft_wgth_webp_3",
            "livePhoto": true,
            "infoList": [
                ["imageScene": "WB_PRV", "url": "http://sns-webpic-qc.xhscdn.com/202607160310/e98226403a413b475ed9babe781f0c43/notes_pre_post/\(secondID)!nd_prv_wgth_webp_3"],
                ["imageScene": "WB_DFT", "url": "http://sns-webpic-qc.xhscdn.com/202607160310/03a40c3eb079200013027f17057fe69a/notes_pre_post/\(secondID)!nd_dft_wgth_webp_3"]
            ],
            "stream": [
                "h264": [[
                    "masterUrl": "http://sns-video-v6.xhscdn.com/stream/1/10/19/01e9d8f0112f5a84010050039d776c0400_19.mp4?sign=72503df434d245c3be6963ce86715972&t=6a5c787d"
                ]]
            ]
        ]
        let third: [String: Any] = [
            "livePhoto": true,
            "infoList": [
                ["imageScene": "WB_PRV", "url": "http://sns-webpic-qc.xhscdn.com/202607160310/d90a09dd93e88c007d4e27e61f542c14/notes_pre_post/\(thirdID)!nd_prv_wgth_webp_3"],
                ["imageScene": "WB_DFT", "url": "http://sns-webpic-qc.xhscdn.com/202607160310/3e5d66bcfa8700c06339864cf30190bd/notes_pre_post/\(thirdID)!nd_dft_wgth_webp_3"]
            ],
            "stream": [
                "h264": [[
                    "masterUrl": "http://sns-video-v6.xhscdn.com/stream/1/10/19/01e9d8f0115720c1010050039d776c8029_19.mp4?sign=1e85c031a4ce89e824a9134efad31f42&t=6a5c787d"
                ]]
            ]
        ]
        let snapshot: [String: Any] = [
            "note": [
                "noteDetailMap": [
                    noteID: [
                        "note": [
                            "noteId": noteID,
                            "title": "wallpaper动态壁纸",
                            "imageList": [first, second, third]
                        ]
                    ]
                ]
            ]
        ]
        let data = try JSONSerialization.data(withJSONObject: snapshot)
        let json = try XCTUnwrap(String(data: data, encoding: .utf8))
        let page = XiaohongshuParser().extractPageData(from: "<script>\(json)</script>")

        XCTAssertEqual(page.images.map(\.absoluteString), [
            "https://ci.xiaohongshu.com/notes_pre_post/\(firstID)",
            "https://ci.xiaohongshu.com/notes_pre_post/\(secondID)",
            "https://ci.xiaohongshu.com/notes_pre_post/\(thirdID)"
        ])
        XCTAssertEqual(page.livePhotoVideos.count, 3)
        XCTAssertTrue(page.livePhotoVideos[0]?.absoluteString.contains("01e9d8f011572081010050039d776bf670_19.mp4?sign=be63df09266934cd7371a1347c5b49c2") == true)
        XCTAssertTrue(page.livePhotoVideos[1]?.absoluteString.contains("01e9d8f0112f5a84010050039d776c0400_19.mp4") == true)
        XCTAssertTrue(page.livePhotoVideos[2]?.absoluteString.contains("01e9d8f0115720c1010050039d776c8029_19.mp4") == true)
    }

    func testXiaohongshuLivePhotoParseResultIsDynamicAndKeepsPairing() throws {
        let noteID = "6b0657f1000000002c00daed"
        let fileID = "notes_uhdr/1040g3qg327vsfb6omq705osqjoc9t7d89ksbjk0"
        let image = "http://sns-webpic-qc.xhscdn.com/202612081231/73314e474ad96f13f6d2e010140281cd/\(fileID)!h5_1080jpg"
        let master = "http://sns-video-v4.xhscdn.com/stream/1/10/19/01eb0657f12d97d601005003a210c7ca3a_19.mp4?sign=8c0ac1e693b0e018508b2992cf6887ed&t=6b1c2579"
        let item: [String: Any] = [
            "fileId": fileID,
            "url": image,
            "infoList": [
                ["imageScene": "H5_DTL", "url": image],
                ["imageScene": "H5_PRV", "url": "http://sns-webpic-qc.xhscdn.com/202612081231/b7b20ee9b9088f81b36f7c716800dfae/\(fileID)!style_preview"]
            ],
            "livePhoto": true,
            "stream": [
                "h264": [[
                    "masterUrl": master,
                    "backupUrls": ["http://sns-bak-v1.xhscdn.com/stream/1/10/19/01eb0657f12d97d601005003a210c7ca3a_19.mp4"]
                ]]
            ]
        ]
        let snapshot: [String: Any] = [
            "note": [
                "noteDetailMap": [
                    "note": ["note": ["noteId": noteID, "imageList": [item]]]
                ]
            ]
        ]
        let json = try XCTUnwrap(String(
            data: try JSONSerialization.data(withJSONObject: snapshot),
            encoding: .utf8
        ))
        let html = "<meta property=\"og:image\" content=\"\(image)\"><script>\(json)</script>"
        let finalURL = URL(string: "https://www.xiaohongshu.com/discovery/item/\(noteID)")!
        let parser = XiaohongshuParser()
        let metadata = HTMLMetadataExtractor.extract(html: html, finalURL: finalURL)
        let page = parser.extractPageData(from: html)
        let parsed = try parser.makeParsedMedia(
            metadata: metadata,
            page: page,
            html: html,
            finalURL: finalURL,
            sourceId: noteID
        )

        XCTAssertEqual(parsed.kind, .dynamic)
        XCTAssertTrue(parsed.videos.isEmpty)
        XCTAssertEqual(parsed.images.count, 1)
        XCTAssertEqual(parsed.images.first?.absoluteString, "https://ci.xiaohongshu.com/\(fileID)")
        XCTAssertEqual(parsed.livePhotoVideos.count, 1)
        XCTAssertEqual(parsed.livePhotoVideos.first ?? nil, URL(string: master))
    }

    func testXhsStateCaptureScriptSupportsSSRNoteData() {
        let script = WebViewPageLoader.xhsStateCaptureScript
        XCTAssertTrue(script.contains("__INITIAL_SSR_STATE__"))
        XCTAssertTrue(script.contains("LAUNCHER_SSR_STORE_PAGE_DATA"))
        XCTAssertTrue(script.contains("noteData"))
    }

    func testXiaohongshuDOMImagesAreIgnored() {
        let html = #"""
        <html><body>
        <img class="avatar" src="http://sns-avatar-qc.xhscdn.com/avatar/1.jpg">
        <img src="http://sns-webpic-qc.xhscdn.com/20260101/hashA/fileA!h5_1080jpg">
        </body></html>
        """#
        let page = XiaohongshuParser().extractPageData(from: html)
        XCTAssertEqual(page.images.count, 1)
        XCTAssertEqual(page.images.first?.absoluteString, "https://ci.xiaohongshu.com/fileA")
    }

    func testXiaohongshuOriginVideoKeyExtraction() {
        let html = #"""
        <script>{"note":{"noteDetailMap":{"n1":{"note":{"video":{"consumer":{"originVideoKey":"spectrum\u002F1040g35830vr3bg1860005o6qr60o57fr83a7isg"}}}}}}}}</script>
        """#
        let page = XiaohongshuParser().extractPageData(from: html)
        XCTAssertEqual(
            page.videos.first?.absoluteString,
            "https://sns-video-bd.xhscdn.com/spectrum/1040g35830vr3bg1860005o6qr60o57fr83a7isg"
        )
        XCTAssertEqual(page.noWatermarkVideos.count, 1)
    }

    func testXiaohongshuNoWatermarkVideoPreferredOverOGVideo() {
        let html = #"""
        <html><head>
        <meta name="og:video" content="https://sns-video-hw.xhscdn.com/stream/110/259/abc_259.mp4">
        </head><body>
        <script>{"note":{"noteDetailMap":{"n1":{"note":{"video":{"consumer":{"originVideoKey":"spectrum\u002F1040g35830vr3bg1860005o6qr60o57fr83a7isg"}}}}}}}}</script>
        </body></html>
        """#
        let finalURL = URL(string: "https://www.xiaohongshu.com/explore/n1")!
        let parser = XiaohongshuParser()
        let metadata = HTMLMetadataExtractor.extract(html: html, finalURL: finalURL)
        let page = parser.extractPageData(from: html)
        let parsed = ParsedMedia(
            source: .xiaohongshu,
            sourceId: "n1",
            kind: .video,
            title: "测试",
            author: nil,
            caption: nil,
            pageURL: finalURL,
            coverURL: nil,
            images: [],
            videos: parser.videoCandidates(metadata: metadata, page: page, html: html),
            audioURL: nil,
            needsAudioMux: false
        )

        XCTAssertEqual(
            parsed.bestVideo?.url.absoluteString,
            "https://sns-video-bd.xhscdn.com/spectrum/1040g35830vr3bg1860005o6qr60o57fr83a7isg"
        )
        XCTAssertTrue(parsed.bestVideo?.prefersNoWatermark == true)
        XCTAssertTrue(parsed.fallbackVideos.contains {
            $0.url.absoluteString.contains("sns-video-hw") && $0.isWatermarked
        })
    }

    func testKindResolution() {
        XCTAssertEqual(MediaKindResolver.resolve(videos: 1, images: 0, audios: 0), .video)
        XCTAssertEqual(MediaKindResolver.resolve(videos: 0, images: 1, audios: 0), .image)
        XCTAssertEqual(MediaKindResolver.resolve(videos: 0, images: 3, audios: 0), .imageText)
        XCTAssertEqual(MediaKindResolver.resolve(videos: 0, images: 0, audios: 1), .audio)
        XCTAssertEqual(MediaKindResolver.resolve(videos: 0, images: 2, audios: 0, isDynamic: true), .dynamic)
    }

    func testDouyinShareTextShortLinkExtraction() {
        let text = "7.15 复制打开抖音，看看【Eviig的图文作品】我真的特别爱你# 洗澡姿势大赏 # # 正向健身引... https://v.douyin.com/fdiiC0byXwg/ mqE:/ 07/08 :6pm S@l.Ch"
        XCTAssertEqual(
            LinkExtractor.firstURL(in: text)?.absoluteString,
            "https://v.douyin.com/fdiiC0byXwg/"
        )
    }

    func testFollowListParsesCamelCaseUsers() async throws {
        let json = #"""
        [{"user":{"secUid":"MS4w_test","nickname":"小明","avatarThumb":{"urlList":["https://example.com/a.jpg"]}}},
         {"sec_uid":"MS4w_other","nickname":"小红","avatar_thumb":{"url_list":["https://example.com/b.jpg"]}}]
        """#
        let array = try JSONSerialization.jsonObject(with: Data(json.utf8)) as? [Any] ?? []
        let drafts = await FollowPageCollector.parseUsers(array)
        XCTAssertEqual(drafts.count, 2)
        XCTAssertEqual(drafts[0].platformUserId, "MS4w_test")
        XCTAssertEqual(drafts[0].displayName, "小明")
        XCTAssertEqual(drafts[0].avatarURLString, "https://example.com/a.jpg")
        XCTAssertEqual(drafts[1].platformUserId, "MS4w_other")
    }

    func testUserProvidedShareSamples() async {
        let samples: [(String, String, String, String)] = [
            ("抖音视频", "0.02 复制打开抖音，看看【Helen lin🌷的作品】妈妈的爱是圆的，没有起点，也没有终点。# 我的阳光... https://v.douyin.com/yOeF20Vs-1g/ 10/06 u@f.ba :5pm pQX:/", "https://v.douyin.com/yOeF20Vs-1g/", "抖音"),
            ("抖音图文4张", "6.64 吃好睡好🫶# 生活碎片分享 # 梁颢峥 # 卓颢嵘 # 吃遍大街小巷的美食  https://v.douyin.com/iBe8eDCIkmQ/ 复制此链接，打开抖音搜索，直接观看视频！ Cho:/ Y@M.jc 12/30 :0pm", "https://v.douyin.com/iBe8eDCIkmQ/", "抖音"),
            ("抖音动态图片1张", "7.15 复制打开抖音，看看【@米粒的图文作品】饿了一个鸡蛋对付一下吧!专家不是说睡前两小时不要吃... https://v.douyin.com/8K_0l9RnGNI/ :9pm a@n.DU 11/24 eOk:/", "https://v.douyin.com/8K_0l9RnGNI/", "抖音"),
            ("抖音动态图片3张", "1.25 库存.# 小朋友的泡泡玛特 # 收到礼物的小孩 # 篮球男孩 # 抖音二创激励计划 # LELE篮球日记  https://v.douyin.com/tC1P_Oxe3M0/ 复制此链接，打开抖音搜索，直接观看视频！ :8pm 02/16 MjP:/ R@X.md", "https://v.douyin.com/tC1P_Oxe3M0/", "抖音"),
            ("小红书视频", "努力做一个时间管理大师 今天复习任务重 硬是把原定的... https://xhslink.cn/o/mOpd7ARHkx 跳转【小红书】看看笔记详情~", "https://xhslink.cn/o/mOpd7ARHkx", "小红书"),
            ("小红书动态图片1张", "紧张的小脚丫😂 https://xhslink.cn/o/5bDuWEEdxv6 去【小红书】逛逛，这篇笔记超有料！", "https://xhslink.cn/o/5bDuWEEdxv6", "小红书"),
            ("小红书图文1张", "小哥哥的晚自习开始了 https://xhslink.cn/o/44ARl4jX1El 先复制这段，再进【小红书】就能浏览笔记。", "https://xhslink.cn/o/44ARl4jX1El", "小红书"),
            ("小红书图文7张", "今天的课堂主角是游泳小将🏊 不同的运动项目，相同的... https://xhslink.cn/o/7FuJL3HGnGk 【小红书】上有超棒的笔记，快来瞧瞧！", "https://xhslink.cn/o/7FuJL3HGnGk", "小红书"),
            ("小红书动态图片11张", "初中生打完羽毛球，书包一背就往家走 昊哥背着书包往... https://xhslink.cn/o/AmjNRhLYhr 先复制这段内容，再进入【小红书】即可阅读笔记。", "https://xhslink.cn/o/AmjNRhLYhr", "小红书"),
            ("快手视频", "https://v.kuaishou.com/K2ELTWfL 上学咯 该作品在快手被播放过2.1万次，点击链接，打开【快手】直接观看！", "https://v.kuaishou.com/K2ELTWfL", "快手"),
            ("快手图文4张", #"https://v.kuaishou.com/JU3JaHG3 小小身影站高处，眼里全是光 "波比又困了 "骗你生儿子 "兄弟装 该作品在快手被播放过1.1万次，点击链接，打开【快手】直接观看！"#, "https://v.kuaishou.com/JU3JaHG3", "快手"),
            ("快手动态图片1张", #"https://v.kuaishou.com/nmQGe74X 记录的意义是让幸福可以翻阅 好好珍惜和孩子相伴的每一天来日并不方长 童年何其短暂，当下的温柔与陪伴，才是人间最好！"两个儿子 "拍照记录 "记录真实生活 "记录幸福时刻 该作品在快手被播放过1.9万次，点击链接，打开【快手】直接观看！"#, "https://v.kuaishou.com/nmQGe74X", "快手")
        ]
        for (name, text, expectedURL, expectedPlatform) in samples {
            XCTAssertEqual(LinkExtractor.firstURL(in: text)?.absoluteString, expectedURL, "\(name) 链接提取")
            let platform = await LinkIngestService.detectPlatform(in: text)
            XCTAssertEqual(platform, expectedPlatform, "\(name) 平台识别")
        }
    }

    func testDouyinNotePageImagesFromJSONLD() {
        let html = #"""
        <html><head><script type="application/ld+json">{"@context":"https://schema.org","@type":"article","headline":"图文","url":"https://www.douyin.com/note/7710910581876000435","image":["https://p3-pc-sign.douyinpic.com/tos-cn-i-0813c001/abc~tplv-dy-aweme-images:q75.webp?sc=image"]}</script></head></html>
        """#
        let metadata = HTMLMetadataExtractor.extract(
            html: html,
            finalURL: URL(string: "https://www.douyin.com/note/7710910581876000435")!
        )
        XCTAssertEqual(metadata.imageURLs.count, 1)
        XCTAssertTrue(metadata.imageURLs.first?.absoluteString.contains("douyinpic.com") == true)
        XCTAssertTrue(metadata.videoURLs.isEmpty)
    }

    func testDouyinDetailScopedToMatchingAwemeID() {
        let html = #"""
        <script>window._ROUTER_DATA = {"aweme_details":[
          {"aweme_id":"1111111111111111111","video":{"play_addr":{"url_list":["https://v3-web.douyinvod.com/other.mp4"]}}},
          {"aweme_id":"7710910581876000435","images":[{"url_list":["https://p3.douyinpic.com/obj/aweme_images/target.jpg"]}]}
        ]}</script>
        """#
        let detail = DouyinParser().extractDetail(from: html, matching: "7710910581876000435")
        XCTAssertEqual(detail.sourceID, "7710910581876000435")
        XCTAssertTrue(detail.videos.isEmpty)
        XCTAssertTrue(detail.images.contains { $0.absoluteString.contains("target.jpg") })
    }

    func testWebPImageNeedsConversionForPhotos() {
        XCTAssertTrue(ImageFileProcessor.convertibleToJPEG(ext: "webp"))
        XCTAssertFalse(ImageFileProcessor.convertibleToJPEG(ext: "jpg"))
        XCTAssertFalse(ImageFileProcessor.convertibleToJPEG(ext: "mp4"))
    }

    func testDouyinTitleIgnoresMusicName() {
        let html = #"""
        <script>window._ROUTER_DATA = {"aweme_detail":{"aweme_id":"7710910581876000435","desc":"作品标题","nickname":"作者A","music":{"title":"背景音乐名","desc":"音乐介绍","owner":{"nickname":"音乐人B"}}}}</script>
        """#
        let metadata = HTMLMetadataExtractor.extract(
            html: html,
            finalURL: URL(string: "https://www.douyin.com/video/7710910581876000435")!
        )
        XCTAssertNil(metadata.title)
        XCTAssertEqual(metadata.author, "作者A")
        let detail = DouyinParser().extractDetail(from: html)
        XCTAssertEqual(detail.description, "作品标题")
        XCTAssertEqual(detail.author, "作者A")
        XCTAssertNil(detail.title)
    }

    func testPublicJSONTitleFallbackStillWorks() {
        let html = #"""<script>{"title":"正常标题"}</script>"""#
        let metadata = HTMLMetadataExtractor.extract(
            html: html,
            finalURL: URL(string: "https://example.com/video/1")!
        )
        XCTAssertEqual(metadata.title, "正常标题")
    }
}
