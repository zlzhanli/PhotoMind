# PhotoMind 近端收尾设计（打开照片 App + 元数据同步子集）

日期：2026-12-14。范围对应 ROADMAP 近端缺口：阶段 4「在照片 App 中打开」、阶段 6 元数据同步，以及真机/模拟器验证清单。远期项（地点、人物、Mac 文件夹导入、连拍优选、视频画质、小组件、壁纸相册）不在本设计内。

实现计划：`Docs/superpowers/plans/2026-12-14-near-term-wrapup.md`。

## 目标

1. 审核流程可「在照片 App 中查看」，不承诺跳到单张资产，不引入带 `localIdentifier` 的未证实 deep link。
2. 跨设备同步用户意图：收藏/决定、标签与关联、组审核结果；用身份证据映射到本机资产。
3. 不同步原图、缩略图、人脸/Vision 本地信号、分析建议、扫描 cursor、质量分数。
4. 附验证清单，闭环阶段 1–5 的完成标准（只测不写功能）。

## 非目标

- 不使用 `photos-redirect://…localIdentifiers=` 或任何按资产 ID 跳转的未证实 scheme。
- 不把现有 metadata 整库直接改成 CloudKit（避免 `localIdentifier` / 建议 / cursor 上云）。
- 不改删除保护规则、不分析连拍/RAW/普通视频。
- 不实现地点、人物、文件夹导入等远期能力。

## §1 在照片 App 中打开

### 行为

- 入口：放大预览（`ReviewZoomCover`）与组内单张操作菜单，与「加入确认清单」「PhotoMind 收藏」同级。
- 点击后启动系统「照片」应用；成功后状态文案：「已打开照片 App。系统未提供跳到单张的公开接口，请自行定位。」
- 失败则状态文案说明失败，不崩溃。

### 平台

| 平台 | 做法 |
|------|------|
| macOS | `NSWorkspace` 打开 `/System/Applications/Photos.app`（若失败再试 `Photos.app` 标准定位）。 |
| iOS | 仅允许**无资产参数**的启动 URL（例如裸 `photos-redirect://`）。禁止附加 `localIdentifiers` 或任何资产定位 query/path。 |

### API

- `PhotoLibraryKit` 提供 `OpenInPhotosApp.open() async -> Result<Void, OpenInPhotosError>`。
- UI 只调用该 API，不散落 URL 字符串。

### DECISIONS 补充

- 允许「仅用于启动 Photos.app、不含资产定位参数」的 URL。
- 禁止任何带资产 ID 的 Photos deep link。

## §2 同步数据模型

### 三容器

| 容器 | CloudKit | 职责 |
|------|----------|------|
| `metadata`（现有分析库） | `.none` | `PhotoAssetRecord`、建议、重复组、扫描任务、本机 `DecisionRecord`/`Tag*`（UI 仍按 `assetID`）、本机 `PhotoIdentityRecord` |
| `sync`（新建） | `.private`（iCloud 容器 `iCloud.com.photomind`） | 仅跨设备意图与身份键 |
| `deviceLocal`（现有） | `.none` | 人脸/Vision 破平局记录 |

iOS 与 macOS 共用同一 iCloud 容器 ID，否则双端不同步。

### 可同步模型（键为身份，不是 `localIdentifier`）

- `SyncedDecisionRecord`：`intentRaw`、`reviewedAt`、`note`、`cloudIdentifier`、`contentFingerprint`、`pixelWidth`、`pixelHeight`、`recordKey`（稳定主键，见下）
- `SyncedTagRecord`：`name`、`createdAt`、`recordKey`
- `SyncedTagAssignmentRecord`：标签 `recordKey` + 同一套身份字段 / `recordKey`
- `SyncedGroupReviewRecord`：`memberFingerprint`、keeper 身份字段、`reviewedAt`、`recordKey`
- （可选）`SyncedIdentitySkipRecord`：用户点「都不是」后的 skip，避免反复入队

`recordKey` 规则：优先 `cloud:<cloudIdentifier>`；否则 `fp:<contentFingerprint>:<w>x<h>`；标签用 `tag:<normalizedName>`。禁止用本机 `UUID`/`localIdentifier` 作为同步主键。

### 双写策略

- UI / `MetadataRepository` 继续读写本机 `DecisionRecord`、`TagRecord`（按 `assetID`），避免大爆改 `ReviewCenterView`。
- 每次本机写入决定/标签/组审核 keeper 时，**同时** upsert 对应 `Synced*`（身份不足则只写本机，并在设置中可提示「缺少跨设备身份，暂不同步该项」）。
- 启动或 sync 容器明显变更后跑 `SyncReconciler`：把远端 `Synced*` 应用到本机决定/标签。

### 身份证据来源

扫描或写决定时应维护本机 `PhotoIdentityRecord`：

- `cloudIdentifier`：PhotoKit `PHCloudIdentifier` 归档字符串（API 可用时）；不可用则空。
- `contentFingerprint`：优先已有 `exactHash`；尚无哈希则空（该项可能无法可靠同步）。
- 宽高：来自 `PhotoAssetRecord`。

跨设备匹配一律 `compareIdentity`；`.uncertain` 禁止静默合并。

## §3 身份确认 UI 与数据流

### Reconciler 流程

1. 读取 sync 容器全部相关记录。
2. 对本机每张有身份证据的资产建索引。
3. 对每条 `SyncedDecision` / `SyncedTagAssignment` / `SyncedGroupReview`：
   - 找到 `.same` 的唯一本机资产 → 写入本机决定/标签/keeper（若本机已有更新的 `reviewedAt` 则保留较新者）。
   - 无候选或全 `.different` → 记「无匹配」，不改本机。
   - 多个候选或 `.uncertain` → 进入 `IdentityConfirmationItem` 队列。

### UI

- 设置页：「跨设备同步」说明 +「待确认的匹配 (N)」。
- 可选：底片轻量横幅（不挡删除）。
- 单条：同步摘要 + 候选缩略图（`isNetworkAccessAllowed = false`）。
- 操作：「就是这张」/「都不是」/「稍后」。

### 降级

- 无 iCloud、容器创建失败、未登录：本机功能全可用；设置显示「同步不可用」及原因。
- `clearAnalysisAndSuggestions` 不动决定/标签/sync 记录。
- 「清空全部 PhotoMind 记录」清除本机与 sync 容器中的 PhotoMind 记录（仍不删照片 App 照片）。

## §4 验证清单与文档

验证项见实现计划附录（权限、飞行模式、精确/相似、删除、打开 Photos、双机同步、清空分析）。

文档：

- 更新 `Docs/ROADMAP.md`、`Docs/DECISIONS.md` 与本设计一致。
- 本文件为设计真源；实现以 plan 任务为准。

## 测试策略

- 包级单测：`OpenInPhotos` 错误类型与「禁止带资产参数」的 URL 构造（可测纯函数部分）。
- `recordKey` 生成、`SyncReconciler` 在内存双容器上的 same/uncertain/skip/较新决定胜出。
- `clearAnalysis` 保留决定且不影响 sync upsert 逻辑。
- UI 与真实 CloudKit 以验证清单人工测。

## 风险

- SwiftData + CloudKit 对模型变更敏感；sync schema 一经上线需迁移纪律。
- 无 `exactHash` 且无 cloud id 的资产无法可靠同步——可接受，文案说明即可。
- iOS 启动 Photos 的 URL 非 Apple 一等文档；本设计将其限制为无参数启动，并在 DECISIONS 写明边界。
