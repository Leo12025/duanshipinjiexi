import AppIntents
import UIKit

private enum ShortcutURL {
    static func open(_ path: String) async {
        guard let url = URL(string: "shortsaver://intent/\(path)") else { return }
        await MainActor.run {
            UIApplication.shared.open(url, options: [:]) { _ in }
        }
    }
}

struct OpenRandomShortcut: AppIntent {
    static let title: LocalizedStringResource = "随机回放"
    static let description = IntentDescription("打开拾帧并随机展示一条收藏。")

    func perform() async throws -> some IntentResult {
        await ShortcutURL.open("random")
        return .result()
    }
}

struct OpenRecentShortcut: AppIntent {
    static let title: LocalizedStringResource = "最近收藏"
    static let description = IntentDescription("打开拾帧中最近保存的一条收藏。")

    func perform() async throws -> some IntentResult {
        await ShortcutURL.open("recent")
        return .result()
    }
}

struct ParseClipboardShortcut: AppIntent {
    static let title: LocalizedStringResource = "解析剪贴板"
    static let description = IntentDescription("读取剪贴板中的分享链接并交给拾帧解析。")

    func perform() async throws -> some IntentResult {
        await ShortcutURL.open("parse-clipboard")
        return .result()
    }
}

struct ShortsLibraryShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: OpenRandomShortcut(),
            phrases: ["用\(.applicationName)随机回放", "\(.applicationName)随机一条"],
            shortTitle: "随机回放",
            systemImageName: "shuffle"
        )
        AppShortcut(
            intent: OpenRecentShortcut(),
            phrases: ["打开\(.applicationName)最近收藏", "\(.applicationName)最近一条"],
            shortTitle: "最近收藏",
            systemImageName: "clock"
        )
        AppShortcut(
            intent: ParseClipboardShortcut(),
            phrases: ["用\(.applicationName)解析剪贴板", "\(.applicationName)解析复制链接"],
            shortTitle: "解析剪贴板",
            systemImageName: "doc.on.clipboard"
        )
    }
}
