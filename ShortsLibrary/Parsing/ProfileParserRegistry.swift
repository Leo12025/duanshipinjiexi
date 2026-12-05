import Foundation

enum ProfileParserRegistry {
    static let all: [any ProfilePlatformParser] = [
        ConfiguredProfileParser(
            source: .douyin,
            supportedHosts: ["douyin.com", "iesdouyin.com"],
            urlIDPatterns: [#"/user/([A-Za-z0-9_-]{8,})"#],
            idKeys: ["sec_uid", "secUid", "uid", "userId"],
            nameKeys: ["nickname", "nickName", "name", "unique_id"],
            uniqueIDKeys: ["unique_id", "uniqueId", "shortId"],
            avatarKeys: ["avatar_thumb", "avatarThumb", "avatar", "avatarUrl"]
        ),
        ConfiguredProfileParser(
            source: .kuaishou,
            supportedHosts: ["kuaishou.com", "chenzhongtech.com", "gifshow.com"],
            urlIDPatterns: [#"/profile/([A-Za-z0-9_-]{5,})"#],
            idKeys: ["userId", "user_id", "userIdStr", "id"],
            nameKeys: ["userName", "user_name", "nickname", "name"],
            uniqueIDKeys: ["userIdStr"],
            avatarKeys: ["headUrl", "avatar", "avatarUrl"]
        ),
        ConfiguredProfileParser(
            source: .xiaohongshu,
            supportedHosts: ["xiaohongshu.com", "xhslink.com", "xhslink.cn"],
            urlIDPatterns: [#"/user/profile/([A-Za-z0-9_-]{5,})"#],
            idKeys: ["userId", "user_id", "id"],
            nameKeys: ["nickname", "nickName", "name", "displayName"],
            uniqueIDKeys: ["red_id", "redId", "redID"],
            avatarKeys: ["image", "avatar", "avatarUrl", "images"]
        ),
        ConfiguredProfileParser(
            source: .bilibili,
            supportedHosts: ["bilibili.com", "b23.tv"],
            urlIDPatterns: [#"space\.bilibili\.com/(\d+)"#, #"/space/(\d+)"#],
            idKeys: ["mid", "uid", "user_id"],
            nameKeys: ["uname", "nickname", "name"],
            uniqueIDKeys: [],
            avatarKeys: ["face", "avatar", "avatarUrl"]
        ),
        ConfiguredProfileParser(
            source: .wechatChannels,
            supportedHosts: ["weixin.qq.com", "finder.video.qq.com", "video.qq.com"],
            urlIDPatterns: [#"/finder-preview/([A-Za-z0-9_-]{5,})"#, #"/sph/([A-Za-z0-9_-]{5,})"#],
            idKeys: ["finderUserName", "username", "userName", "objectNonceId"],
            nameKeys: ["nickname", "nickName", "name"],
            uniqueIDKeys: ["finderUserName", "username"],
            avatarKeys: ["avatar", "headUrl", "avatarUrl"]
        )
    ]

    static func parser(for url: URL) -> (any ProfilePlatformParser)? {
        all.first { $0.canHandle(url: url) }
    }
}
