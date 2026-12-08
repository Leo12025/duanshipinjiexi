import SwiftUI
import WebKit

struct PlatformLoginView: View {
    let platform: PlatformLogin

    @ObservedObject private var login = LoginSessionManager.shared
    @Environment(\.dismiss) private var dismiss
    @State private var isBusy = false

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                if login.states[platform] == true {
                    Label("已检测到登录态", systemImage: "checkmark.circle.fill")
                        .font(.caption)
                        .foregroundStyle(.green)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal)
                        .padding(.top, 6)
                }

                Text("请在此页面手动登录，完成后点“完成”。App 不保存密码，只复用 WebKit Cookie。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal)
                    .padding(.vertical, 8)

                PlatformLoginWebView(url: platform.loginURL)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)

                Divider()

                HStack {
                    Button("退出登录") {
                        Task {
                            isBusy = true
                            await login.logout(platform)
                            isBusy = false
                        }
                    }
                    .buttonStyle(.bordered)
                    .disabled(isBusy)

                    Spacer()

                    Button("完成") {
                        Task {
                            await login.refresh()
                            dismiss()
                        }
                    }
                    .buttonStyle(.borderedProminent)
                }
                .padding()
            }
            .navigationTitle("\(platform.displayName)登录")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
            }
        }
    }
}

private struct PlatformLoginWebView: UIViewRepresentable {
    let url: URL

    func makeUIView(context: Context) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .default()
        let webView = WKWebView(frame: .zero, configuration: configuration)
        webView.load(URLRequest(url: url))
        return webView
    }

    func updateUIView(_ webView: WKWebView, context: Context) {}
}

struct VerificationRequest: Identifiable {
    let id = UUID()
    let url: URL
    let title: String
    let doneTitle: String
    let onComplete: (WebViewRenderResult) -> Void
}

@MainActor
final class VerificationCoordinator: ObservableObject {
    static let shared = VerificationCoordinator()

    @Published var request: VerificationRequest?

    func present(
        url: URL,
        title: String = "完成验证",
        doneTitle: String = "完成并重试",
        onComplete: @escaping (WebViewRenderResult) -> Void
    ) {
        request = VerificationRequest(
            url: url,
            title: title,
            doneTitle: doneTitle,
            onComplete: onComplete
        )
    }

    func dismiss() {
        request = nil
    }
}

struct VerificationWebView: View {
    let url: URL
    let onCancel: () -> Void
    let onDone: (WebViewRenderResult) -> Void
    var title: String = "完成验证"
    var doneTitle: String = "完成并抓取"

    @State private var webView: WKWebView?

    var body: some View {
        NavigationStack {
            VerificationWebViewContainer(url: url, webView: $webView)
                .navigationTitle(title)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("取消", action: onCancel)
                    }
                    ToolbarItem(placement: .confirmationAction) {
                        Button(doneTitle) { capture() }
                            .buttonStyle(.borderedProminent)
                    }
                }
        }
    }

    private func capture() {
        guard let webView else {
            onDone((html: "", url: url, capturedJSON: []))
            return
        }
        let script = """
        (() => ({
          html: document.documentElement.outerHTML,
          url: location.href,
          captured: window.__shortsCapturedJSON || [],
          state: \(WebViewPageLoader.xhsStateCaptureScript)
        }))()
        """
        webView.evaluateJavaScript(script) { result, _ in
            guard let dict = result as? [String: Any] else {
                onDone((html: "", url: url, capturedJSON: []))
                return
            }
            let finalURL = URL(string: dict["url"] as? String ?? "") ?? webView.url ?? url
            var captured = dict["captured"] as? [String] ?? []
            if let state = dict["state"] as? String, !state.isEmpty {
                captured.append(state)
            }
            onDone((
                html: dict["html"] as? String ?? "",
                url: finalURL,
                capturedJSON: captured
            ))
        }
    }
}

private struct VerificationWebViewContainer: UIViewRepresentable {
    let url: URL
    @Binding var webView: WKWebView?

    func makeUIView(context: Context) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .default()
        configuration.userContentController.addUserScript(
            WKUserScript(
                source: WebViewPageLoader.captureScript,
                injectionTime: .atDocumentStart,
                forMainFrameOnly: false
            )
        )
        let pageView = WKWebView(frame: .zero, configuration: configuration)
        let host = url.host()?.lowercased() ?? ""
        if host.contains("douyin") || host.contains("iesdouyin")
            || host.contains("xiaohongshu") || host.contains("xhslink") {
            pageView.customUserAgent = NetworkClient.mobileUserAgent
        }
        pageView.load(URLRequest(url: url))
        webView = pageView
        return pageView
    }

    func updateUIView(_ webView: WKWebView, context: Context) {}
}
