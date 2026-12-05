# 本地关注列表与创作者管理 · 开发文档

版本：v0.1  
日期：2026-12-05  
适用工程：ShortsLibrary（iOS 17+，SwiftData，无第三方依赖）

---

## 1. 背景与目标

当前 App 已经能解析并保存抖音、快手、小红书、B站、视频号的视频/图文，也已有「关注列表」雏形。但「本地创作者档案」尚未形成闭环：用户主页无法单独解析，视频/图文与平台账号没有关联，AI 也不会把识别到的账号候选写入本地关注库。

本需求要在一个本地 SwiftData 数据库中维护 creator / account / media 的关系，实现：

1. 解析各平台用户主页，提取**名称、平台 ID、唯一号、头像、主页链接**。
2. 维护本地字段：**本地备注、账号备注、分组、别名**，并支持编辑。
3. 本地快速搜索：按**名称、ID、本地备注、账号备注、分组、别名**搜索，点击跳到创作者档案。
4. 创作者档案展示：各平台主页链接、视频/图文、AI 生成的账号备注建议。
5. 视频/图文入库后自动或半自动关联到对应创作者。
6. 借助已有 AI 能力，从主页链接、分享文案、截图等内容中识别平台账号并辅助入库。
7. 数据全部留在本地；备份文件长期存档创作者、平台账号及关系；资源库视频为中转数据，不进备份。

重要边界：**平台不会公开“用户对该账号的备注”**。文档中的备注分为两类：`Creator.note` 称本地备注，`FollowedAccount.remark` 称账号备注，均由用户填写或 AI 建议后经用户确认；平台昵称/简介属于可解析的公开字段。

## 1.1 术语表

| 场景 | 统一术语 | 含义与边界 |
| --- | --- | --- |
| 聚合档案 | 创作者 | 用户认知中的同一人，跨平台聚合平台账号与视频/图文 |
| 平台记录 | 平台账号 | 某个平台上的具体账号，以平台 ID / 唯一号区分 |
| 原始解析字段 | 作者 | 仅指解析器返回的原始字段（如 `parsed.author`、`authorID`），不作为聚合档案名称 |
| 候选 | 账号候选 | 待用户确认的解析/同步/AI 建议账号，不直接写入关联 |
| `Creator.note` | 本地备注 | 用户为创作者维护的本地备注，不被同步或 AI 静默覆盖 |
| `FollowedAccount.remark` | 账号备注 | 单个平台账号的本地备注，区别于创作者的本地备注 |
| 内容容器 | 资源库 | 保存视频/图文的本地入口；视频/图文为中转数据 |
| 内容类型 | 视频/图文 | 资源库条目的统一类型说法 |
| 待恢复区 | 最近删除 | 已删除条目的临时保留区 |
| 视频关联 | 关联到创作者 | 把视频/图文挂到已有创作者，不改动平台账号 |
| 账号聚合 | 合并到已有创作者 | 把平台账号或账号候选挂到目标创作者，不删除原平台账号 |

文案中不再使用旧称；代码标识符和原始解析字段名保持原样，但 UI 与文档说明以本表为准。

---

## 2. 明确不做

- 不破解平台签名、风控参数、私有接口。
- 不模拟登录、不自动输入验证码、不注入第三方 Cookie。
- 不去水印、不批量抓取、不分发他人内容。
- 不把 API Key 写入 `library.json` 或其他备份文件。
- 不静默覆盖用户已填写的本地备注、账号备注、分组、别名。

---

## 3. 现状盘点

### 3.1 已有能力

| 模块 | 文件 | 现状 |
| --- | --- | --- |
| 关注账号模型 | `ShortsLibrary/Models/FollowedAccount.swift` | 已有 `platform`、`platformUserId`、`secUserId`、`displayName`、`remark`、`groupName`、`avatarURLString`、`avatarPHash`、`source`、`syncedAt` |
| 关注仓库 | `ShortsLibrary/Storage/FollowListRepository.swift` | 已有按 `(platform, platformUserId)` / `secUserId` 的 upsert、find、deleteAll |
| 关注同步 | `ShortsLibrary/Networking/FollowListService.swift` | B站走登录态 API；抖音/快手走 WebKit 页面采集 |
| 页面采集 | `ShortsLibrary/Networking/FollowPageCollector.swift` | WKWebView 拦截 fetch/XHR + DOM 兜底，滚动 20 次、空轮 5 次结束 |
| 关注 UI | `ShortsLibrary/UI/FollowListView.swift` | 搜索、平台筛选、平台账号查重、手动导入、编辑账号备注/分组 |
| 相似度 | `ShortsLibrary/Utilities/FollowSimilarity.swift` | 名称编辑距离 + 头像 pHash + 账号备注，阈值 70 |
| 备份 | `ShortsLibrary/Storage/LibraryBackup.swift` | 已导出/恢复 `FollowedAccount` |
| 入口 | `ShortsLibrary/UI/HomeView.swift:233` | 首页快捷入口以 sheet 打开 `FollowListView` |
| AI 基建 | `ShortsLibrary/AI/AIProvider.swift`、`AISummaryService.swift` | 已有多服务商、Keychain、严格 JSON 输出解析 |

### 3.2 缺口

1. `ParsedMedia` 只有原始解析字段 `author: String?`，没有 `authorID` / `authorUniqueID` / `authorProfileURL`。
2. 没有独立的「用户主页解析」协议与实现。
3. `FollowedAccount` 没有 `profileURLString`、`uniqueID`、别名、归属创作者。
4. 没有 Creator 聚合实体，无法把同一人在多个平台的平台账号与视频/图文汇总到一个档案。
5. `LibraryItem` 与 `FollowedAccount` 没有关联字段。
6. AI 当前只服务视频总结，不服务账号候选识别与账号备注建议。
7. 小红书、视频号没有关注列表同步；只能手动录入或走主页链接解析。

---

## 4. 总体架构

```text
UI 层
  FollowListView / CreatorDetailView / ItemDetailView / AIAccountSuggestionsView
        │
服务层
  FollowListService      关注列表同步（已有）
  ProfileService         单个主页解析（新增）
  CreatorRepository      Creator/Account/Item 关系维护（新增）
  AccountLinkingService  平台账号匹配与关联（新增）
  AIAccountAssistant     AI 识别与建议（新增）
        │
解析层
  ParserRegistry                 视频页解析（已有）
  ProfileParserRegistry          主页解析（新增）
  FollowPageCollector            关注列表页采集（已有）
  NetworkClient / WebViewPageLoader / LoginSessionManager（已有）
        │
存储层
  SwiftData: Creator / FollowedAccount / LibraryItem / MediaFile
  LibraryBackup: library.json（升级到 version 2）
```

关键设计原则：

- **平台账号（FollowedAccount）与创作者（Creator）分离**：平台账号是「某平台上的 ID」，创作者是「我认知中的这个人」。
- **本地字段优先**：同步与 AI 只能补充空字段，不能覆盖用户已填写内容。
- **证据驱动**：所有自动关联都带 `confidence` 与 `reason`，低置信度只给建议。
- **可回退**：解析完成后由用户选择是否调用 AI 判断；所有 AI 写入进入确认页，v1 不做默认自动写入。

---

## 5. 数据模型设计

### 5.1 新增 `Creator`

文件：`ShortsLibrary/Models/Creator.swift`

```swift
@Model
final class Creator {
    var id: UUID = UUID()
    var name: String
    var note: String?
    var aliases: [String] = []
    var avatarPHash: String?
    var createdAt: Date = Date()
    var updatedAt: Date = Date()

    @Relationship(inverse: \FollowedAccount.creator)
    var accounts: [FollowedAccount] = []

    @Relationship(inverse: \LibraryItem.creator)
    var items: [LibraryItem] = []
}
```

职责：

- 作为搜索入口，展示跨平台的统一档案。
- 汇聚多个 `FollowedAccount` 的主页链接。
- 汇聚多个 `LibraryItem` 的视频/图文。
- 保存本地备注 `note`，区别于单个平台账号的账号备注 `remark`。

### 5.2 扩展 `FollowedAccount`

在 `ShortsLibrary/Models/FollowedAccount.swift` 增加：

```swift
var profileURLString: String?
var uniqueID: String?          // 抖音号 / 小红书号 / B站空间 ID 等
var lastCheckedAt: Date?
var creator: Creator?
```

并扩展 `FollowedAccountDraft`：

```swift
struct FollowedAccountDraft: Sendable, Codable {
    let platformUserId: String
    let secUserId: String?
    let uniqueID: String?
    let displayName: String
    let remark: String?
    let groupName: String?
    let avatarURLString: String?
    let profileURLString: String?
}
```

兼容规则：

- 唯一键仍为 `(platform, platformUserId)`；`secUserId` 作为同平台备用键。
- 手动导入、B站同步、页面采集构造 draft 时，缺失字段填 `nil`。
- `FollowListRepository.upsert` 更新已有平台账号时：
  - 账号备注 `remark` / `groupName` / `aliases`：只在本地为空时由同步/AI 填充；用户已填写则保留。
  - `displayName`：同步更新，但旧名称写入 `Creator.aliases`。
  - `profileURLString`：以平台 + 用户 UID 生成规范链接，页面解析/同步成功后自动刷新；只接受 `http/https` 且 host 属于平台白名单的 URL。原始短链只用于当次解析，不作为长期字段保存。

### 5.3 扩展 `LibraryItem`

在 `ShortsLibrary/Models/LibraryItem.swift` 增加：

```swift
var creator: Creator?
var authorAccountID: UUID?       // 冗余，便于备份与快速筛选
var authorMatchConfidence: Int?  // 0...100
var authorMatchSource: String?   // exactID / uniqueID / nameAvatar / ai / manual
```

说明：

- 使用 `creator` 关系承载 UI 展示；`authorAccountID` 作为稳定引用和备份兼容字段。
- 删除平台账号时只置空 `authorAccountID`，不删除 `LibraryItem`。
- 删除 Creator 时 `LibraryItem.creator` / `FollowedAccount.creator` 使用 `.nullify`，不级联删除媒体。

### 5.4 扩展 `ParsedMedia`

在 `ShortsLibrary/Parsing/ParsedMedia.swift` 增加可选字段，保持现有调用不破坏：

```swift
var authorID: String?
var authorUniqueID: String?
var authorProfileURL: URL?
```

各平台解析器（`DouyinParser`、`KuaishouParser`、`XiaohongshuParser`、`BilibiliParser`、`WechatChannelsParser`）在解析媒体时顺带提取；拿不到就保持 `nil`。

---

## 6. 用户主页解析

### 6.1 协议与数据结构

新增文件：

- `ShortsLibrary/Parsing/ProfileParser.swift`
- `ShortsLibrary/Parsing/ProfileParserRegistry.swift`
- `ShortsLibrary/Parsing/ProfileParsers.swift`（第一阶段统一放五个平台实现）

```swift
struct ParsedProfile: Sendable {
    let platform: MediaSource
    let platformUserId: String
    let secUserId: String?
    let uniqueID: String?
    let displayName: String
    let bio: String?
    let avatarURLString: String?
    let profileURL: URL
    let confidence: Int
    let rawSource: String
}

protocol ProfilePlatformParser {
    var source: MediaSource { get }
    var supportedHosts: [String] { get }
    func canHandle(url: URL) -> Bool
    func parseProfile(url: URL) async throws -> ParsedProfile
}
```

`ProfileParserRegistry.parser(for:)` 与现有 `ParserRegistry` 风格保持一致。

### 6.2 加载策略

1. 先用 `NetworkClient.html(from:)` 拉取公开 HTML。
2. 若页面为空、跳转登录、或没有目标字段，使用 `WebViewPageLoader.loadDetailed(from:)` 渲染后读取 `html` 与 `capturedJSON`。
3. 已登录平台依赖 `LoginSessionManager` 的 WKWebView 默认 Cookie 存储；不再额外保存账号密码。
4. 超时：公开加载 15 秒；WebView 渲染沿用现有 15 秒 + 三次采集。
5. 失败时返回 `AppError.parsingFailed` / `loginRequired` / `verificationRequired`，UI 提供「手动录入」按钮。

### 6.3 平台字段映射

| 平台 | 主页形态 | 优先字段 | 兜底字段 | 规范主页 |
| --- | --- | --- | --- | --- |
| 抖音 | `douyin.com/user/<sec_uid>` | `sec_uid`、`nickname`、`unique_id`、`avatar_thumb.url_list[0]` | DOM `a[href*="/user/"]`、`img.src` | `https://www.douyin.com/user/<sec_uid>` |
| 快手 | `kuaishou.com/profile/<userId>` | `userId`、`userName`、`headUrl` | `__APOLLO_STATE__` / DOM | `https://www.kuaishou.com/profile/<userId>` |
| 小红书 | `xiaohongshu.com/user/profile/<userId>` | `userId`、`nickname`/`name`、`red_id`、`image` | `window.__INITIAL_STATE__` | `https://www.xiaohongshu.com/user/profile/<userId>` |
| B站 | `space.bilibili.com/<mid>` | URL 中的 `mid`、`uname`/`name`、`face` | `meta[property="og:title"]`、`__INITIAL_STATE__` | `https://space.bilibili.com/<mid>` |
| 视频号 | `channels.weixin.qq.com/...` | `nickname`、`finderUserName`/`username`、头像 | 页面 JSON / DOM | 保留最终 URL，不强行重构 |

解析约束：

- ID 只接受字母、数字、`_` 或 `-`，长度限制 4–80。
- 名称去空白，长度限制 1–80；超长视为脏数据。
- `profileURL` 必须是 `http/https`，host 命中平台域名或 `extraHosts`。
- 缓存键使用 `url.normalizedCacheKey + profile + loginState`，避免 query 参数造成重复缓存；不复用 `ParseCache` 的媒体缓存 key。

---

## 7. 平台账号匹配与关联

### 7.1 统一候选结构

新增：

```swift
struct AccountCandidate: Identifiable, Codable, Sendable {
    let id = UUID()
    let platform: MediaSource
    let platformUserId: String
    let secUserId: String?
    let uniqueID: String?
    let displayName: String
    let remark: String?
    let profileURLString: String?
    let avatarURLString: String?
    let confidence: Int
    let reason: String
    let source: String  // sync / profile / video / ai / manual
}
```

### 7.2 匹配顺序

`AccountLinkingService.resolve(candidate:in:)` 按以下顺序返回匹配结果：

| 顺序 | 条件 | 得分 | 处理 |
| --- | --- | --- | --- |
| 1 | 同平台 `platformUserId` 或 `secUserId` 完全相等 | 100 | 自动关联 |
| 2 | 同平台 `uniqueID` 完全相等 | 95 | 自动关联 |
| 3 | 同平台名称归一化相似度 ≥85 且头像 pHash 相似度 ≥85 | 85 | 自动关联，记录证据 |
| 4 | 跨平台名称 + 账号备注 + 头像综合 ≥75 | 75–84 | 不自动写；列为账号候选，可「合并到已有创作者」或「新建创作者」 |
| 5 | AI 返回候选但无确定性 ID | AI 分数 × 0.8 | 不自动写；列为 AI 建议，用户选择是否关联 |

复用 `FollowSimilarity.normalizedName(_:)` 与 `avatarHash(from:)`；不要重新实现 pHash。

「合并到已有创作者」指把当前平台账号或新解析出的账号候选挂到目标 Creator 下；不等于把两个平台账号删掉。每个账号候选必须展示命中字段与证据，例如「名称 92% · 头像 88% · 账号备注相同」。

### 7.3 入库联动

`LinkIngestService.ingestUncached` 在 `LibraryRepository.makeItem` 之后增加：

1. 视频/图文先正常入库，不因平台账号匹配失败而阻塞。
2. 用 `parsed.authorID` / `parsed.authorUniqueID` / `parsed.authorProfileURL` 构造候选。
3. 若都没有，用 `parsed.author` 名称构造低置信候选，不自动关联。
4. 命中 ≥85：设置 `item.creator`、`item.authorAccountID`、`authorMatchConfidence`、`authorMatchSource`。
5. 未命中或低置信：弹出「解析完成」面板，展示账号候选；用户可选择「合并到已有创作者」「新建创作者」「忽略」「AI 判断」。
6. 用户点「AI 判断」后，调用 `AIAccountAssistant` 重新评估候选，再按 AI 建议选择是否关联。
7. 新建创作者时默认 `name = parsed.author`，`note = nil`，不自动根据视频标题生成账号备注。

### 7.4 冲突处理

- 同一 `platformUserId` 出现两个不同名称：保留原记录，旧名加入 Creator 别名，更新显示名。
- 两个平台账号被用户合并到同一 Creator：保留各自平台 ID，不删除任何平台账号。
- AI 建议的账号备注与本地账号备注冲突：显示 diff，默认保留本地。
- 同步返回的账号备注 `remark` 非空但本地已有账号备注：保留本地。

### 7.5 候选处理面板

解析完成后弹出的账号候选面板是平台账号关联的主入口，逻辑固定为：

```text
本地精确命中 → 自动关联，Toast 提示来源
本地模糊命中 → 候选列表（可合并到已有创作者 / 新建 / 忽略）
无确定性候选 → 允许「AI 判断」→ AI 建议列表（可关联 / 合并 / 新建 / 忽略）
用户忽略 → 保持未关联，视频详情页仍可再次处理
```

候选卡片至少包含：

- 平台徽标、名称、ID、唯一号、主页状态。
- 置信度与证据，例如「ID 完全一致」「昵称 92% · 头像 88%」「AI 判断 86%」。
- 操作按钮：「合并到已有创作者」「新建创作者」「忽略」「查看详情」。

「合并到已有创作者」必须让用户先看到目标 Creator 已有哪些平台账号和视频/图文，确认后再写入，避免误合并。

---

## 8. AI 辅助能力

### 8.1 设置与隐私

复用 `AISettings.resolved()`、`OpenAICompatibleClient`、`KeychainStore`。新增独立开关：

```swift
static let aiAccountAssistEnabled = "shorts.ai.accountAssistEnabled"
```

默认关闭。开启条件：

- 用户已配置服务商、模型、API Key。
- 用户已开启 `AISettings.allowUpload`。
- 在 AI 设置页明确开启「账号候选识别辅助」。

发送到 AI 的内容：

- 用户输入的主页 URL / 分享文案 / 截图文字。
- 已解析出的标题、原始解析字段 `parsed.author`、简介、caption。
- 仅在用户开启后，发送创作者名称、别名、本地备注与账号备注用于匹配；不发送媒体文件。

### 8.2 新服务

文件：`ShortsLibrary/AI/AIAccountAssistant.swift`

```swift
enum AIAccountAssistant {
    static func suggest(from text: String, context: [AccountCandidate]) async throws -> [AccountCandidate]
    static func suggest(from profile: ParsedProfile, context: [AccountCandidate]) async throws -> [AccountCandidate]
    static func suggestRemark(for creator: Creator, items: [LibraryItem]) async throws -> String
}
```

系统提示要求严格 JSON：

```json
{
  "accounts": [
    {
      "platform": "douyin",
      "platformUserId": "...",
      "displayName": "...",
      "remark": "...",
      "profileURL": "https://...",
      "confidence": 92,
      "evidence": "主页链接 sec_uid 与本地账号一致"
    }
  ]
}
```

校验规则：

- `platform` 必须是 `MediaSource.rawValue` 之一。
- `profileURL` 必须 http(s) 且 host 属于平台白名单。
- `confidence` 限制 0–100；缺字段或 JSON 解析失败时返回 `AppError.aiInvalidResponse`。
- AI 不能修改 `source`、`syncedAt`、`createdAt`。
- AI 生成的 `remark` 只进入建议页，不直接写入。

### 8.3 触发方式

v1 采用**按需 AI 判断**，不做后台静默调用：

| 触发点 | 行为 |
| --- | --- |
| 解析完成面板 | 用户点「AI 判断」后才请求 AI，结果作为建议候选展示 |
| 创作者档案页 | 用户点「AI 生成账号备注建议」才请求 AI，生成账号备注/别名建议 |
| 手动导入页 | 可勾选「用 AI 整理」，导入前展示建议 |
| 批量后台自动 | v1 不实现；如需后续增加，必须新增独立开关且默认关闭 |

AI 结果写入时统一记录 `authorMatchSource = "ai"` 与 `authorMatchConfidence`，便于筛选、撤销和复盘。用户忽略的 AI 建议不写入数据库。

---

## 9. UI 设计

### 9.1 关注列表页

基于 `ShortsLibrary/UI/FollowListView.swift` 改造：

- 搜索框提示：「搜索名称、ID、本地备注、账号备注、分组、别名」。
- 搜索对象为 Creator；Creator 命中后显示其下所有平台账号和视频/图文数量。
- 筛选：平台、分组；排序：最近同步 / 名称 / 添加时间。
- 列表行：头像、名称、`@uniqueID`、平台徽标、账号备注、视频/图文数。
- 顶部按钮：「同步关注」「解析主页」「手动导入」「账号候选识别」。

### 9.2 创作者档案页

新增 `ShortsLibrary/UI/CreatorDetailView.swift`：

```text
[头像] 名称                 平台徽标
本地备注（Creator.note，可编辑）
别名：旧名 A / 旧名 B
分组：xxx

各平台账号
  抖音 @抖音号  [打开主页] [复制]
  B站 UID xxx   [打开主页] [复制]

视频/图文（N）
  [视频卡片网格] -> ItemDetailView

AI 账号备注建议
  [根据视频/图文生成账号备注建议] [重新识别]
```

打开主页使用系统浏览器或 `SFSafariViewController`，不使用隐藏 WebView；链接先做 scheme/host 校验。

### 9.3 视频详情页

在 `ItemDetailView.swift` 创作者行增加：

- 已关联：显示「创作者：名称」并可点击跳到 CreatorDetailView。
- 未关联：显示原始解析字段 `author` 与「关联到创作者」按钮，打开账号候选选择/搜索页。
- 低置信关联：显示「关联来源：AI 建议 78%」，允许确认或更正。

### 9.4 解析完成面板

新增 `ShortsLibrary/UI/PostParseLinkView.swift`，在视频/图文解析成功且未精确命中平台账号时弹出：

```text
解析完成：标题
账号候选：昵称 / ID / 平台

[本地账号候选]
  ✓ 抖音 @abc  ID 完全一致       [关联]
  ? B站 张三  昵称 92% 头像 88%  [合并到已有创作者] [新建]

[AI 判断]  ← 用户主动点击才请求 AI
[跳过，以后再说]
```

行为要求：

- 精确命中时直接关联，只在 Toast 提示来源，不弹面板。
- 模糊候选默认不勾选，用户必须显式操作。
- 「AI 判断」失败不阻塞入库，保留账号候选。
- 「跳过」不删除候选数据，视频详情页可再次进入同一面板。

### 9.5 搜索跳转

第一阶段在关注列表内完成：搜索 → CreatorDetailView → 平台链接 / 视频/图文。
第二阶段可在首页增加统一搜索框，结果分组为「创作者」与「视频/图文」。

### 9.6 本地化

新增文案统一写入 `ShortsLibrary/zh-Hans.lproj/Localizable.strings`，避免散落在 SwiftUI 中。

---

## 10. 备份与迁移

### 10.1 备份策略

- **创作者数据长期存档**：Creator、FollowedAccount、账号候选、本地备注、账号备注、关联反馈与关系字段进入备份。
- **资源库视频为中转数据，不进备份**：LibraryItem / MediaFile 不写入备份；资源库可在重新解析或重新导入后按创作者关系展示。
- API Key 始终不进入备份。

### 10.2 备份版本

`LibraryBackup.export` 升级为 `version: 2`，新增：

```json
{
  "creators": [
    {
      "id": "...",
      "name": "...",
      "note": "...",
      "aliases": [],
      "avatarPHash": "...",
      "accountIDs": []
    }
  ]
}
```

`FollowedAccount` 备份增加 `profileURLString`、`uniqueID`、`creatorID`。  
不再备份 `LibraryItem`，因此不写入 `creatorID`、`authorAccountID`、`authorMatchConfidence`、`authorMatchSource` 等资源库条目字段。

### 10.3 兼容策略

- `restore` 仍接受 `version <= 2`。
- 恢复 v1：
  1. 为每个 account 创建默认 Creator。
  2. 用 `FollowSimilarity` 尝试合并高度相似的 Creator。
  3. 保留原 account 的所有字段。
- 恢复 v2：
  1. 先恢复 Creator。
  2. 再恢复 FollowedAccount、PendingAccountCandidate 与 AccountLinkFeedback。
  3. 通过稳定 UUID 重建创作者与平台账号关系；不恢复 LibraryItem。
- SwiftData 轻量迁移：新增字段均提供默认值/可选值，不清空现有沙盒数据。
- 首次升级迁移：用 `CreatorMigrationService` 扫描库中已有视频，按 `author` 自动创建 Creator 并回填 `LibraryItem.creator`；通过 `UserDefaults` 标记只执行一次，不重新联网解析历史视频。

---

## 11. 文件改动计划

### 11.1 新增文件

```text
ShortsLibrary/Models/Creator.swift
ShortsLibrary/Models/PendingAccountCandidate.swift
ShortsLibrary/Models/AccountLinkFeedback.swift
ShortsLibrary/Parsing/ProfileParser.swift
ShortsLibrary/Parsing/ProfileParserRegistry.swift
ShortsLibrary/Parsing/ProfileParsers.swift
ShortsLibrary/Parsing/AuthorExtractor.swift
ShortsLibrary/Networking/ProfileURLBuilder.swift
ShortsLibrary/Networking/ProfileService.swift
ShortsLibrary/Networking/FollowProfileService.swift
ShortsLibrary/Storage/CreatorRepository.swift
ShortsLibrary/Storage/CreatorMigrationService.swift
ShortsLibrary/Storage/AccountLinkingService.swift
ShortsLibrary/AI/AIAccountAssistant.swift
ShortsLibrary/UI/CreatorDetailView.swift
ShortsLibrary/UI/PostParseLinkView.swift
ShortsLibrary/UI/AIAccountSuggestionsView.swift
ShortsLibrary/UI/AccountMergeView.swift
```

### 11.2 修改文件

```text
ShortsLibrary/Models/FollowedAccount.swift
ShortsLibrary/Models/LibraryItem.swift
ShortsLibrary/Parsing/ParsedMedia.swift
ShortsLibrary/Parsing/DouyinParser.swift
ShortsLibrary/Parsing/KuaishouParser.swift
ShortsLibrary/Parsing/XiaohongshuParser.swift
ShortsLibrary/Parsing/BilibiliParser.swift
ShortsLibrary/Parsing/WechatChannelsParser.swift
ShortsLibrary/Storage/LinkIngestService.swift
ShortsLibrary/Storage/FollowListRepository.swift
ShortsLibrary/Storage/LibraryBackup.swift
ShortsLibrary/UI/FollowListView.swift
ShortsLibrary/UI/HomeView.swift
ShortsLibrary/UI/ItemDetailView.swift
ShortsLibrary/AI/AIProvider.swift
ShortsLibrary/zh-Hans.lproj/Localizable.strings
generate_xcodeproj.py
```

新增 Swift 文件后执行：

```bash
python3 generate_xcodeproj.py
```

---

## 12. 测试计划

### 12.1 单元测试

文件：`ShortsLibraryTests/ParserTests.swift` 新增用例，或新建 `CreatorTests.swift`。

- 五个平台主页 fixture：能提取名称、ID、唯一号、头像、规范主页。
- 脏数据：空 ID、超长名称、非 http(s) URL、跨域 host。
- `FollowListRepository.upsert`：不覆盖已有账号备注/分组。
- `AccountLinkingService`：100/95/85/75 分档行为正确。
- `FollowSimilarity`：别名更新与 pHash 稳定。
- `AIAccountAssistant`：严格 JSON、非法平台、非法 URL、低置信度拒绝。
- `LibraryBackup`：v1 升级、v2 往返、缺失引用不崩溃。

### 12.2 集成测试

- 视频/图文入库后精确命中已有平台账号，自动关联并提示来源。
- 视频/图文入库后模糊命中 → 账号候选面板 → 「合并到已有创作者」→ 创作者 / 平台账号 / 视频/图文关系正确。
- 视频/图文入库后点「AI 判断」→ AI 建议 → 用户选择关联 → 关系与置信度正确。
- 用户跳过账号候选后，视频详情页可再次打开同一账号候选面板。
- 主页解析失败 → 手动录入 → 搜索命中。
- 删除 Creator 后视频/图文仍保留；删除平台账号后视频/图文仍保留。
- 备份导出后重装/清空数据，再恢复，创作者、平台账号关系与本地备注、账号备注完整；资源库视频按中转数据重新导入。

### 12.3 验收标准

| 场景 | 通过标准 |
| --- | --- |
| 搜索 | 输入名称、ID、本地备注、账号备注、分组、别名任一项都能跳到对应创作者 |
| 主页解析 | 抖音/B站能稳定解析；快手、小红书、视频号失败时给出明确提示与手动入口 |
| 视频关联 | 精确 ID 命中时自动关联；模糊命中只提示不自动写 |
| AI | 关闭开关时不发送任何账号候选数据；开启且用户主动点「AI 判断」后才请求，建议可逐条选择关联/合并/忽略 |
| 备份 | v1 老备份可恢复；v2 备份恢复后创作者关系不丢失；资源库视频为中转数据，不进备份 |
| 隐私 | API Key 不进入备份；本地备注与账号备注不被同步或 AI 静默覆盖 |

---

## 13. 里程碑

| 阶段 | 内容 | 产出 |
| --- | --- | --- |
| M1 | 数据模型、Creator、备份 v2 | 可在本地建立创作者与账号关系 |
| M2 | 主页解析、手动/链接添加、CreatorDetailView | 搜索跳转、平台链接、视频/图文汇总 |
| M3 | 视频原始解析作者字段与自动关联 | 入库视频/图文自动挂到创作者 |
| M4 | 解析完成面板、按需 AI 判断、建议页 | 用户主动 AI 判断后选择关联/合并/新建 |
| M5 | 测试、文案、兼容迁移、UI 打磨 | 可发布版本 |

---

## 14. 已确认决策与风险

已确认：

1. **本地备注与账号备注都是本地字段**，平台同步与 AI 都不得静默覆盖。
2. **模糊匹配不自动写关联**，要列出账号候选；用户可以点击「合并到已有创作者」。
3. **AI 按需触发**：解析完成后由用户选择是否 AI 判断，再根据建议决定关联/合并/忽略。

风险：

1. **平台页面变化**：主页字段提取依赖公开 DOM/JSON，需保留手动录入与失败诊断信息。
2. **登录与验证**：小红书、视频号可能需要登录或触发验证；不绕过，只提示用户。
3. **跨身份合并**：同一人跨平台无法确定性证明；通过置信度与人工合并解决。
4. **AI 幻觉**：AI 输出只作为账号候选；用户确认后才写入。
5. **性能**：Creator 数量较大时，搜索建议做索引或限制候选集；当前阶段内存过滤即可。
6. **阈值**：自动关联 85、AI 高置信 90 先作为默认值，后续按自用体验调整。

---

## 15. 补充功能（已确认纳入范围，按优先级实施）

### 15.1 增加「待处理账号候选」收件箱

解析后没处理完的账号候选不要只停留在一次性 sheet 里，建议持久化成轻量账号候选队列：

- 数据：`PendingAccountCandidate`（平台、ID、名称、头像、证据、置信度、来源、创建时间、状态）。
- 入口：关注列表页顶部显示「待处理账号候选（N）」。
- 操作：批量合并、批量忽略、稍后处理。
- 好处：一次解析多个视频/图文时不会漏掉账号候选，也方便集中人工确认。

建议优先级：P1，和解析完成面板一起做最自然。

### 15.2 记录「不要关联」反馈（已确认，纳入 M1）

用户明确点「不是同一人」时，保存一条负向反馈：

```text
itemID / candidateAccountID / creatorID / reason / createdAt / expiresAt
```

有效期为 **3 天**：

- 3 天内相同账号候选不再主动提示，或明显降低排序。
- 3 天后自动失效，再次解析时会继续提示。
- 用户也可以主动清除该条反馈。

普通「跳过，以后再说」不等于「不要关联」，只在当前会话跳过；只有明确选择「不是同一人」才写入反馈。

### 15.3 把「关联视频/图文」和「合并平台账号」做成两个不同动作

- **关联**：把某条视频/图文挂到已有创作者，不动平台账号。
- **合并**：把某个平台账号或新建账号候选挂到目标创作者，不动视频/图文。

两者容易混淆，UI 文案和确认弹窗必须分开。建议优先级：P0，已体现在账号候选面板中。

### 15.4 本地缓存头像

头像 URL 会失效，且重复下载影响 pHash 比较。建议把头像落盘到 `Application Support/ShortsLibrary/avatars/<platform>/<hash>.jpg`，在 `FollowedAccount` 存 `avatarLocalPath`。pHash 优先从本地文件计算。

建议优先级：P2，但实现成本很低，能显著提升离线搜索体验。

### 15.5 搜索结果标注命中原因

搜索结果行显示「命中：本地备注 / 账号备注 / 别名 / ID / 分组」，用户能立刻知道自己为什么搜到这个人。支持简单语法更好：`平台:抖音 账号备注:摄影`。

建议优先级：P2。

### 15.6 主页链接按 UID 规范生成并自动刷新（已确认，纳入 M1）

主页链接以平台 + 用户 UID 生成，不做双字段长期保存：

- `FollowedAccount.profileURLString` 存规范链接。
- 主页解析、关注同步、媒体解析成功后，若拿到更稳定的 UID，就自动刷新该链接。
- 原始短链只作为当次请求入口，不进入备份。

这样用户无需手动维护主页链接；平台 URL 规则变化时只需改一处生成函数。

### 15.7 增加资料新鲜度提示

`lastCheckedAt` 超过 30 天时，在创作者档案显示「资料可能已过期」，提供「重新解析主页」按钮。名称变更写入别名，不丢失历史。

建议优先级：P2。

### 15.8 AI 请求前显示成本与范围

点「AI 判断」后先显示一个小确认：

- 将发送：名称 / ID / 文案 / 已选本地备注。
- 不会发送：媒体文件、完整视频、API Key 之外的备份。
- 预计消耗：文本量较小，不承诺具体金额。

建议优先级：P2，隐私体验更好。

### 15.9 提供批量整理入口

在关注列表增加「整理重复平台账号」，复用 `FollowSimilarity.detect`，一次展示相似对并支持批量合并。当前已有平台账号查重，只是只读；改成可操作会很有价值。

建议优先级：P2。

### 15.10 增加操作历史与撤销

记录最近 N 条变更（关联/合并/AI 建议采纳/本地备注或账号备注修改），支持一键撤销。备份文件可选择包含最近 50 条历史。

建议优先级：P3；若持久化候选和负向反馈，历史信息就有现成基础。
