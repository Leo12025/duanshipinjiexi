import Foundation
import SwiftData

enum AIAccountAssistant {
    private static let systemPrompt = """
    你是短视频资源库的账号整理助手。请判断用户给出的账号候选与本地创作者是否为同一人，并输出严格 JSON，不要输出 Markdown 或解释文字。
    格式：{"accounts":[{"platform":"douyin","platformUserId":"...","uniqueID":"","displayName":"...","remark":"","profileURL":"","confidence":92,"evidence":"简短理由"}]}
    只能使用 platform 枚举值：douyin、kuaishou、xiaohongshu、bilibili、wechatChannels。
    platformUserId 必须来自用户提供的本地平台账号 ID 列表，不得返回列表外的 ID。无法确定时返回 accounts: []。不要编造不存在的 ID。confidence 为 0 到 100 的整数。
    """

    static func suggest(
        candidate: AccountCandidate,
        localCreators: [Creator],
        allowedUserIDs: Set<String>? = nil
    ) async throws -> [AccountCandidate] {
        guard AISettings.accountAssistEnabled else { throw AppError.aiUploadDisabled }
        let config = try AISettings.resolved()
        let localAccounts = flattenedAccounts(from: localCreators)
        let resolvedAllowedUserIDs = allowedUserIDs ?? Self.allowedUserIDs(from: localAccounts)

        let messages = [
            AIChatMessage(role: "system", content: [.text(Self.systemPrompt)]),
            AIChatMessage(role: "user", content: [.text(promptLines(
                candidate: candidate,
                localCreators: localCreators,
                localAccounts: localAccounts
            ).joined(separator: "\n"))])
        ]
        let raw = try await OpenAICompatibleClient.shared.chat(
            baseURL: config.baseURL,
            apiKey: config.apiKey,
            model: config.model,
            messages: messages
        )
        let response = try parseResponse(raw)
        return Self.sanitizedAccounts(
            from: response,
            candidate: candidate,
            allowedUserIDs: resolvedAllowedUserIDs
        )
    }

    static func sanitizedAccounts(
        from response: AccountResponse,
        candidate: AccountCandidate,
        allowedUserIDs: Set<String>? = nil
    ) -> [AccountCandidate] {
        response.accounts.compactMap { item in
            guard let platform = MediaSource(rawValue: item.platform) else { return nil }
            let userID = Self.trimmed(item.platformUserId, limit: 100) ?? ""
            let displayName = Self.trimmed(item.displayName, limit: 80) ?? ""
            guard ProfileURLBuilder.isValidID(userID), !displayName.isEmpty else { return nil }
            if candidate.isNameOnly, userID == candidate.platformUserId { return nil }
            if let allowedUserIDs, !allowedUserIDs.contains(userID) { return nil }

            if let urlString = Self.trimmed(item.profileURL, limit: 500),
               let url = URL(string: urlString),
               !ProfileURLBuilder.isAllowed(url, for: platform) {
                return nil
            }

            let clamped = min(100, max(0, item.confidence))
            let sameID = !candidate.isNameOnly && userID == candidate.platformUserId
            let confidence = sameID ? min(95, max(90, clamped)) : clamped * 4 / 5
            var uniqueID = Self.trimmed(item.uniqueID, limit: 80)
                .flatMap { ProfileURLBuilder.isValidID($0) ? $0 : nil }
            if let allowedUserIDs, let suggestedUniqueID = uniqueID,
               !allowedUserIDs.contains(suggestedUniqueID) {
                uniqueID = nil
            }

            return AccountCandidate(
                platform: platform,
                platformUserId: userID,
                secUserId: platform == .douyin ? userID : nil,
                uniqueID: uniqueID,
                displayName: displayName,
                remark: Self.trimmed(item.remark, limit: 200),
                profileURLString: Self.trimmed(item.profileURL, limit: 500),
                confidence: confidence,
                reason: "AI 判断：\(Self.trimmed(item.evidence, limit: 120) ?? "无说明")",
                source: "ai",
                itemID: candidate.itemID
            )
        }
    }

    static func suggestRemark(for creator: Creator, items: [LibraryItem]) async throws -> String {
        guard AISettings.accountAssistEnabled else { throw AppError.aiUploadDisabled }
        let config = try AISettings.resolved()
        let titles = items.prefix(8).map { item in
            "- \(item.title)｜\(item.caption ?? "")"
        }.joined(separator: "\n")
        let text = """
        请为本地创作者生成一句简短备注，只输出 JSON：{"remark":"..."}。
        名称：\(creator.name)
        现有备注：\(creator.note ?? "")
        别名：\(creator.aliases.joined(separator: " / "))
        视频/图文：
        \(titles.isEmpty ? "- 暂无" : titles)
        """
        let messages = [
            AIChatMessage(role: "system", content: [.text("你是资料整理助手，只输出严格 JSON。")]),
            AIChatMessage(role: "user", content: [.text(text)])
        ]
        let raw = try await OpenAICompatibleClient.shared.chat(
            baseURL: config.baseURL,
            apiKey: config.apiKey,
            model: config.model,
            messages: messages
        )
        guard let data = Self.jsonData(from: raw),
              let response = try? JSONDecoder().decode(RemarkResponse.self, from: data) else {
            throw AppError.aiInvalidResponse
        }
        return response.remark.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func promptLines(
        candidate: AccountCandidate,
        localCreators: [Creator],
        localAccounts: [FollowedAccount]
    ) -> [String] {
        var lines = [
            "待判断作者：\(candidate.displayName)",
            "平台：\(candidate.platform.rawValue)",
            "ID：\(candidate.platformUserId)",
            "唯一号：\(candidate.uniqueID ?? "无")",
            "已有证据：\(candidate.reason)",
            "本地创作者："
        ]
        for creator in localCreators.prefix(30) {
            let names = ([creator.name] + creator.aliases).joined(separator: " / ")
            lines.append("- \(names)｜备注：\(creator.note ?? "")")
        }
        if localCreators.isEmpty { lines.append("- 暂无本地创作者") }

        lines.append("可引用的本地平台账号 ID（platformUserId 只能从此处选择）：")
        for account in localAccounts.prefix(50) {
            lines.append("- \(account.platformEnum.rawValue)｜\(account.platformUserId)｜\(account.displayName)")
        }
        if localAccounts.isEmpty { lines.append("- 暂无本地平台账号") }
        return lines
    }

    private static func flattenedAccounts(from creators: [Creator]) -> [FollowedAccount] {
        var seen = Set<UUID>()
        var accounts: [FollowedAccount] = []
        for creator in creators {
            for account in creator.accounts where !seen.contains(account.id) {
                seen.insert(account.id)
                accounts.append(account)
            }
        }
        return accounts
    }

    private static func allowedUserIDs(from accounts: [FollowedAccount]) -> Set<String> {
        var ids = Set<String>()
        for account in accounts {
            if !account.platformUserId.isEmpty { ids.insert(account.platformUserId) }
            if let secUserID = account.secUserId, !secUserID.isEmpty { ids.insert(secUserID) }
            if let uniqueID = account.uniqueID, !uniqueID.isEmpty { ids.insert(uniqueID) }
        }
        return ids
    }

    private static func trimmed(_ value: String?, limit: Int) -> String? {
        guard let value else { return nil }
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        return String(trimmed.prefix(limit))
    }

    private static func parseResponse(_ raw: String) throws -> AccountResponse {
        guard let data = jsonData(from: raw),
              let response = try? JSONDecoder().decode(AccountResponse.self, from: data) else {
            throw AppError.aiInvalidResponse
        }
        return response
    }

    private static func jsonData(from raw: String) -> Data? {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if let start = text.range(of: "```json"),
           let end = text.range(of: "```", range: start.upperBound..<text.endIndex) {
            text = String(text[start.upperBound..<end.lowerBound])
                .trimmingCharacters(in: .whitespacesAndNewlines)
        } else if text.hasPrefix("```") {
            let body = text.dropFirst(3)
            if let end = body.range(of: "```") {
                text = String(body[..<end.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines)
            }
        }
        if let first = text.firstIndex(of: "{"), let last = text.lastIndex(of: "}") {
            text = String(text[first...last])
        }
        return text.data(using: .utf8)
    }
}

struct AccountResponse: Codable {
    var accounts: [AccountSuggestion] = []
}

struct AccountSuggestion: Codable {
    var platform: String = ""
    var platformUserId: String = ""
    var uniqueID: String? = nil
    var displayName: String = ""
    var remark: String? = nil
    var profileURL: String? = nil
    var confidence: Int = 0
    var evidence: String = ""
}

private struct RemarkResponse: Codable {
    var remark: String = ""
}
