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
      window.__shortsSafeStringify = function (obj) {
        function prune(value, ancestors) {
          if (value === undefined) return null;
          if (typeof value === 'function') return null;
          if (value === null || typeof value !== 'object') return value;
          if (ancestors.indexOf(value) !== -1) return null;
          var next = ancestors.concat([value]);
          if (Array.isArray(value)) return value.map(function (v) { return prune(v, next); });
          var out = {};
          for (var key in value) {
            if (Object.prototype.hasOwnProperty.call(value, key)) out[key] = prune(value[key], next);
          }
          return out;
        }
        return JSON.stringify(prune(obj, []));
      };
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

    static let xhsStateCaptureScript = """
    (() => {
      try {
        if (!window.__shortsSafeStringify) return null;
        var stringify = window.__shortsSafeStringify;
        var state = window.__INITIAL_STATE__;
        var map = state && state.note && state.note.noteDetailMap;
        if (map && Object.keys(map).length) {
          return stringify({ note: { noteDetailMap: map } });
        }
        var ssr = window.__INITIAL_SSR_STATE__;
        if (!ssr) return null;
        var roots = [ssr.LAUNCHER_SSR_STORE_PAGE_DATA, ssr.data, ssr];
        for (var i = 0; i < roots.length; i++) {
          var root = roots[i];
          var noteData = root && root.noteData;
          if (noteData && noteData.imageList && noteData.imageList.length) {
            return stringify({ note: { noteDetailMap: { note: { note: noteData } } } });
          }
          var nested = root && root.note && root.note.noteDetailMap;
          if (nested && Object.keys(nested).length) {
            return stringify({ note: { noteDetailMap: nested } });
          }
        }
        return null;
      } catch (_) {
        return null;
      }
    })()
    """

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
              captured: window.__shortsCapturedJSON || [],
              state: \(Self.xhsStateCaptureScript)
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
                    if let state = dict["state"] as? String, !state.isEmpty {
                        self.accumulatedCaptured.append(state)
                    }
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
