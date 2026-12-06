import Foundation

enum ProfileParserRegistry {
    static let all: [any ProfilePlatformParser] = [
        ConfiguredProfileParser(
            source: .douyin,
            supportedHosts: ["douyin.com", "iesdouyin.com"],
            urlIDPatterns: [#"/user/([A-Za-z0-9_-]{8,})"#],
            idKeys: ["sec_uid", "secUid", "uid"],
            nameKeys: ["nickname", "nickName"],
            uniqueIDKeys: ["unique_id", "uniqueId", "shortId"],
            avatarKeys: ["avatar_thumb", "avatarThumb", "avatar", "avatarUrl"]
        ),
        ConfiguredProfileParser(
            source: .kuaishou,
            supportedHosts: ["kuaishou.com", "chenzhongtech.com", "gifshow.com"],
            urlIDPatterns: [#"/profile/([A-Za-z0-9_-]{5,})"#],
            idKeys: ["userId", "user_id", "userIdStr"],
            nameKeys: ["userName", "user_name", "nickname"],
            uniqueIDKeys: ["userIdStr"],
            avatarKeys: ["headUrl", "avatar", "avatarUrl"]
        ),
        ConfiguredProfileParser(
            source: .xiaohongshu,
            supportedHosts: ["xiaohongshu.com", "xhslink.com", "xhslink.cn"],
            urlIDPatterns: [#"/user/profile/([A-Za-z0-9_-]{5,})"#],
            idKeys: ["userId", "user_id"],
            nameKeys: ["nickname", "nickName", "displayName"],
            uniqueIDKeys: ["red_id", "redId", "redID"],
            avatarKeys: ["avatar", "avatarUrl", "avatar_url", "avatarURL", "headImage", "headUrl", "userAvatar", "image", "images"]
        ),
        ConfiguredProfileParser(
            source: .bilibili,
            supportedHosts: ["bilibili.com", "b23.tv"],
            urlIDPatterns: [#"space\.bilibili\.com/(\d+)"#, #"/space/(\d+)"#],
            idKeys: ["mid", "uid", "user_id"],
            nameKeys: ["uname", "nickname"],
            uniqueIDKeys: [],
            avatarKeys: ["face", "avatar", "avatarUrl"]
        ),
        ConfiguredProfileParser(
            source: .wechatChannels,
            supportedHosts: ["weixin.qq.com", "channels.weixin.qq.com", "finder.video.qq.com", "video.qq.com"],
            urlIDPatterns: [#"/finder-preview/([A-Za-z0-9_-]{5,})"#, #"/sph/([A-Za-z0-9_-]{5,})"#],
            idKeys: ["finderUserName", "username", "userName", "objectNonceId"],
            nameKeys: ["nickname", "nickName"],
            uniqueIDKeys: ["finderUserName", "username"],
            avatarKeys: ["avatar", "headUrl", "avatarUrl"]
        )
    ]

    static func parser(for url: URL) -> (any ProfilePlatformParser)? {
        all.first { $0.canHandle(url: url) }
    }
}
