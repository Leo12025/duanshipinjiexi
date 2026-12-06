import Foundation

enum ProfileURLBuilder {
    static func canonicalURL(
        for platform: MediaSource,
        userID: String?,
        uniqueID: String? = nil
    ) -> URL? {
        guard let raw = userID?.trimmingCharacters(in: .whitespacesAndNewlines),
              isValidID(raw) else { return nil }

        let id = raw.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? raw
        let path: String
        switch platform {
        case .douyin:
            path = "https://www.douyin.com/user/\(id)"
        case .kuaishou:
            path = "https://www.kuaishou.com/profile/\(id)"
        case .xiaohongshu:
            path = "https://www.xiaohongshu.com/user/profile/\(id)"
        case .bilibili:
            path = "https://space.bilibili.com/\(id)"
        case .wechatChannels:
            path = "https://channels.weixin.qq.com/finder-preview/\(id)"
        }
        return URL(string: path)
    }

    static func isValidID(_ value: String) -> Bool {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count >= 3, trimmed.count <= 100 else { return false }
        return trimmed.allSatisfy { $0.isLetter || $0.isNumber || $0 == "_" || $0 == "-" }
    }

    static func isAllowed(_ url: URL, for platform: MediaSource) -> Bool {
        guard ["http", "https"].contains(url.scheme?.lowercased() ?? "") else { return false }
        let host = url.host()?.lowercased() ?? ""
        return hosts(for: platform).contains { base in
            host == base || host.hasSuffix(".\(base)")
        }
    }

    private static func hosts(for platform: MediaSource) -> [String] {
        switch platform {
        case .douyin: return ["douyin.com", "iesdouyin.com"]
        case .kuaishou: return ["kuaishou.com", "chenzhongtech.com", "gifshow.com"]
        case .xiaohongshu: return ["xiaohongshu.com", "xhslink.com", "xhslink.cn"]
        case .bilibili: return ["bilibili.com", "b23.tv"]
        case .wechatChannels: return ["weixin.qq.com", "channels.weixin.qq.com", "finder.video.qq.com", "video.qq.com"]
        }
    }
}
