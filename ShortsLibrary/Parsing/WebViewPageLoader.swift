import Foundation
import WebKit

typealias WebViewRenderResult = (html: String, url: URL, capturedJSON: [String])

@MainActor
final class WebViewPageLoader: NSObject, WKNavigationDelegate {
    static func load(from url: URL) async throws -> (String, URL) {
        let result = try await loadDetailed(from: url)
        return (result.html, result.url)
    }

    static func loadDetailed(from url: URL) async throws -> WebViewRenderResult {
        let loader = WebViewPageLoader()
        return try await loader.renderedHTML(from: url)
    }

    private var continuation: CheckedContinuation<WebViewRenderResult, Error>?
    private var webView: WKWebView?
    private var originalURL: URL?
    private var timeoutWorkItem: DispatchWorkItem?
    private var accumulatedCaptured: [String] = []
    private var didFinishNavigation = false

    private override init() {}

    static let captureScript = #"""
    (() => {
      if (window.__shortsCapturedJSON) return;
      window.__shortsCapturedJSON = [];
      const markers = [
        'aweme_detail', 'aweme_details', 'sec_uid', 'unique_id', 'play_addr', 'download_addr',
        'photoId', 'photo_id', 'userIdStr', 'headUrl', 'userName', '__APOLLO_STATE__', 'playUrl', 'videoUrl',
        'noteDetailMap', 'sns-webpic', 'red_id', 'imageList', 'image_list',
        'finderUserName', 'objectNonceId', 'weixin.qq.com', 'bvid', 'playinfo',
        'video_url', 'download_url', 'avatar', 'avatar_url', 'avatarUrl', 'sns-avatar',
        'userInfo', 'user_info', 'userId', 'nickname', 'signature'
      ];
      const store = (text) => {
        if (!text || window.__shortsCapturedJSON.length >= 12) return;
        if (!markers.some((marker) => text.includes(marker))) return;
        window.__shortsCapturedJSON.push(text);
      };
      const originalFetch = window.fetch.bind(window);
      window.fetch = function(...args) {
        return originalFetch(...args).then((response) => {
          try {
            response.clone().text().then(store).catch(() => {});
          } catch (_) {}
          return response;
        });
      };
      const originalSend = XMLHttpRequest.prototype.send;
      XMLHttpRequest.prototype.send = function(...args) {
        this.addEventListener('loadend', function() {
          try { store(this.responseText); } catch (_) {}
        });
        return originalSend.apply(this, args);
      };
    })();
    """#

    private func renderedHTML(from url: URL) async throws -> WebViewRenderResult {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .default()
        configuration.userContentController.addUserScript(
            WKUserScript(
                source: Self.captureScript,
                injectionTime: .atDocumentStart,
                forMainFrameOnly: false
            )
        )
        let webView = WKWebView(frame: CGRect(x: 0, y: 0, width: 1, height: 1), configuration: configuration)
        let host = url.host()?.lowercased() ?? ""
        if host.contains("douyin") || host.contains("iesdouyin")
            || host.contains("kuaishou") || host.contains("chenzhongtech") || host.contains("gifshow")
            || host.contains("xiaohongshu") || host.contains("xhslink") {
            webView.customUserAgent = NetworkClient.mobileUserAgent
        }
        self.webView = webView
        self.originalURL = url
        webView.navigationDelegate = self

        return try await withCheckedThrowingContinuation { continuation in
            self.continuation = continuation
            let timeout = DispatchWorkItem { [weak self] in
                self?.finish(with: .failure(AppError.parsingFailed("页面加载超时")))
            }
            self.timeoutWorkItem = timeout
            DispatchQueue.main.asyncAfter(deadline: .now() + 15, execute: timeout)
            webView.load(URLRequest(url: url))
        }
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        guard !didFinishNavigation else { return }
        didFinishNavigation = true
        collect(webView: webView, attempt: 0)
    }

    private func collect(webView: WKWebView, attempt: Int) {
        let delays = [1.5, 1.5, 1.5, 1.5]
        DispatchQueue.main.asyncAfter(deadline: .now() + delays[min(attempt, delays.count - 1)]) { [weak self] in
            let script = """
            (() => ({
              html: document.documentElement.outerHTML,
              url: location.href,
              captured: window.__shortsCapturedJSON || []
            }))()
            """
            webView.evaluateJavaScript(script) { [weak self] result, error in
                DispatchQueue.main.async {
                    guard let self else { return }
                    if let error {
                        self.finish(with: .failure(error))
                        return
                    }
                    guard let dict = result as? [String: Any] else {
                        self.finish(with: .failure(AppError.parsingFailed("无法读取页面内容")))
                        return
                    }
                    self.accumulatedCaptured.append(contentsOf: (dict["captured"] as? [String]) ?? [])
                    self.accumulatedCaptured = Array(Set(self.accumulatedCaptured))

                    let attemptCount = delays.count
                    guard attempt + 1 >= attemptCount else {
                        self.collect(webView: webView, attempt: attempt + 1)
                        return
                    }
                    guard let finalURL = URL(string: dict["url"] as? String ?? "")
                            ?? webView.url ?? self.originalURL else {
                        self.finish(with: .failure(AppError.parsingFailed("无法获取页面地址")))
                        return
                    }
                    self.finish(with: .success((
                        html: dict["html"] as? String ?? "",
                        url: finalURL,
                        capturedJSON: self.accumulatedCaptured
                    )))
                }
            }
        }
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        finish(with: .failure(error))
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        finish(with: .failure(error))
    }

    private func finish(with result: Result<WebViewRenderResult, Error>) {
        guard let continuation else { return }
        self.continuation = nil
        timeoutWorkItem?.cancel()
        timeoutWorkItem = nil
        webView?.navigationDelegate = nil
        webView?.stopLoading()
        webView = nil

        switch result {
        case .success(let value):
            continuation.resume(returning: value)
        case .failure(let error):
            continuation.resume(throwing: error)
        }
    }
}
