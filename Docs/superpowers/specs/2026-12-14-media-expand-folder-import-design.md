# PhotoMind 媒体扩面 + Mac 文件夹就地导入 + 文档整理

日期：2026-12-14。

实现计划（待本设计确认后编写）：`Docs/superpowers/plans/2026-12-14-media-expand-folder-import.md`。

## 背景

当前 `PhotoLibraryKit.classify` 与 `Docs/DECISIONS.md` 将**连拍、RAW、动图**标为暂不分析；`ROADMAP` 将 **Mac 文件夹导入**与**连拍优选**列为以后单独开计划。用户需要：

1. 连拍、RAW、动图进入扫描与分析，且连拍做「优选」成组。
2. Mac 端可选择已从相机 / 大疆 / DJI Pocket / 影石拷到本机的文件夹，就地整理（不写入系统照片库）。
3. 文档/幻灯类内容不再误入「拍摄质量」（例如大面积近白被标成过曝）；改为独立「文档整理」队列。

现状缺口：`CaptureQualityPolicy.evaluate` 在 `isUtilityCapture` 为真时返回空 findings，但仍有文档（高白底幻灯）漏检后写入拍摄质量队列。本设计要求**显式分流到文档队列**，并加强文档识别，而不是仅「静默不报」。

## 目标

1. 照片库：连拍 / RAW / 动图可分析；连拍按系统 `burstIdentifier` 做优选组。
2. 文档类资产进入「文档整理」队列；不因近白/低对比产生虚焦、过曝类拍摄质量建议。
3. macOS：security-scoped bookmark 就地扫描文件夹；图片走分析；视频可预览与手动待删；确认删除进废纸篓。
4. 更新 `Docs/DECISIONS.md` / `Docs/ROADMAP.md` 与实现一致。

## 非目标

- 不把文件夹素材导入系统「照片」图库。
- 不对普通视频做自动画质/重复分析（库内与文件夹一致；后续单独做视频专业算法）。
- 不做地点、人物、小组件、壁纸相册。
- 本轮不把文件夹资产纳入 CloudKit sync。
- 不为分析去下载 iCloud 原图（既有禁网规则不变）。

## 产品决定（已确认）

| 项 | 决定 |
|----|------|
| 总交付 | **一份**设计 + **一份**实现计划（两块能力按 Task 串联） |
| 连拍/RAW/动图 | 与静图同一套 Exact / 相似 / 质量流水线；**另做连拍优选** |
| 文档 | 独立「文档整理」队列，不当成虚焦/过曝 |
| 文件夹 | **就地分析**（bookmark）；不写 Photos |
| 文件夹内视频 | 预览 + 手动待删；不自动分析 |
| 文件夹删除 | 移到**系统废纸篓**（可恢复） |

## §1 照片库：分类与连拍优选

### 分类变更

修改 `classify(_ facts: MediaFacts)`：

- **不再**因 `isBurst` / `hasRawResource` / `.animation` 返回 `.skip`。
- 普通视频 / 音频仍 `.skip(.video)` / `.skip(.audio)`。
- 扩展 `AnalyzableKind`：至少增加 `raw`、`animation`；`still`、`livePhoto` 保留。连拍帧仍可为 `still` 或 `livePhoto`，另用 `isBurst` / 元数据字段表达连拍身份。
- `CleanupLane`：保留 `library`、`screenshots`；新增 `documents`（文档整理）。

`SkipReason.burst` / `.raw` / `.animation` 的 title 可保留供旧数据/UI 兼容，但新扫描路径不应再把它们当作默认 skip。

### RAW

- 分析用**本地可解码代表图**（系统 RAW 缩略/预览或伴生 JPEG）。精确哈希优先对可本地读取的静图字节；若仅有未下载 RAW 且无本地预览 → 跳过该资产的该项算法并记原因，**禁止**为分析触发网络下载。
- RAW+JPEG：按 PhotoKit 资源呈现的可分析静图处理；不把配对关系做成单独产品模式（本轮）。

### 动图

- 质量与相似使用**代表帧**（首帧/静帧）。
- 不把动图拆成多帧逐帧进相似组（本轮）。

### 连拍优选

- 识别：继续用 `isBurstPhoto(representsBurst:burstIdentifier:)`（`representsBurst` 或非空 `burstIdentifier`）。
- **成组键**：系统 `burstIdentifier`（不得用「近时序」冒充连拍组）。
- 同组生成建议/组记录：新增 `SuggestionKind.burstPick`（UI 文案「连拍优选」）。
- 组内默认保留排序：系统收藏 → 已编辑 → 清晰度 → 像素数；隐藏项规则与现有重复组一致。
- 精确重复 / 近时序相似管道**仍然运行**；连拍优选是额外通道，不是用 burst 捷径替代相似哈希。
- 保护规则（收藏、用户相册、用户保留、隐藏）不变：默认不自动进入删除列表。

### 索引器

- `ExactDuplicateIndexer` / `VisualAnalysisIndexer` / `CaptureQualityIndexer`：对放宽后的 `.analyze` 资产纳入；RAW 无代表图时跳过并计数。
- 连拍成员写入可查询的 `burstIdentifier`（或等价字段），供优选组构建。

## §2 文档整理队列

### 分流条件（`shouldPromoteToDocumentsLane`，须全部前置门控通过）

前置（任一失败则不进文档）：

1. 分类 lane 为 `library`（截图 lane 不进文档）。
2. 无人脸（人像/合影不是文档页）。
3. 整帧均值 ≥ 文档下限，且 `darkClipping` 低于上限（夜景/暗帧永不进，即使 Vision 误标 document）。

正向证据（满足其一即可）：

1. **白底页 / 近空白幻灯**：高 `brightClipping` + 很高整帧均值（可容忍极弱 OCR）。用于 skill 卡片、Markdown 截屏等 OCR 偏弱样本。
2. **亮页 + 可读文字**：`brightClipping` / `textCoverage` / 均值达到纸面文字阈值（挡住过曝风景上的微小 OSD）。
3. **文档标签或 aesthetics utility 辅助**：仅当同时具备足够 OCR + 纸面亮度；**标签或 `isUtility` 单独无效**。`diagram` 不作为文档 lane 标签（户外场景误标过多）。

说明：`isUtilityCapture` / utility 标签仍可用于**压制拍摄质量误报**；与「推进文档整理」是两条路径，后者更严。

### 行为

- 命中文档：写入**文档整理**队列（独立 UI 入口或底片模式；文案：「文档整理」）。
- **不**写入 `softFocus` / `overexposure` / `underexposure` / horizon 等拍摄质量 findings。
- 文档仍可参与精确重复（若适用）。
- `CleanupLane.documents` 的资产**不进入**近重复 / Feature Print 相似组，也**不**因相似自动进入删除建议（避免两张幻灯因版式相近误并）。
- 用户可在文档队列中忽略或加入待删除（保护规则仍适用）。
- 详情预览须 `scaledToFit` 并限制在容器内，宽/竖图不得撑破布局导致操作按钮消失。

### 与现状关系

- 保留 `CaptureQualityPolicy` 对 utility / 文档页返回 `[]` 的防御。
- 仅靠「返回空」不够：indexer / UI 必须**正向**把文档放入文档队列，否则用户看不到分流，且漏检时仍会进拍摄质量（见实机白底幻灯过曝误报）。
- 实机校准（2026-12-15）：弱 Vision `document` 标签曾把山水、夜景、窗棂等推进文档队列——已改为必须纸面证据。

## §3 Mac 文件夹就地导入

### 入口

- 仅 macOS App：设置或底片旁「添加文件夹…」。
- `NSOpenPanel` 选目录 → 创建 security-scoped bookmark → 持久化到 `UserDefaults`（key：`PhotoMind.folderSources`，值为 bookmark Data + 显示名 + UUID `sourceID` 的列表）。

### 枚举

- 递归枚举常见扩展名：
  - 图片：`jpg/jpeg/png/heic/heif/gif/tif/tiff/webp`
  - RAW：`dng/arw/cr2/cr3/nef/raf/orf/rw2` 等（以 ImageIO 可探测为准，未知扩展可跳过）
  - 视频：`mp4/mov/m4v` 等（列表用，不自动分析）
- 跳过隐藏文件与明显非媒体文件。

### 身份与存储

- 资产 ID：**不得**伪造 `PHAsset.localIdentifier`。
- 本轮身份键：`folder:{sourceID}:{relativePath}`（相对所选根目录；UTF-8；路径分隔统一 `/`）。辅以 `fileSize` + `mtime` 作变更检测；路径搬家导致键变化时视为新资产（本轮不做指纹重匹配）。
- Decision / Suggestion 复用现有记录类型，`assetID` 使用上述前缀以与照片库隔离；**不**写入 sync CloudKit 容器。

### 分析

- 图片：ImageIO 解码缩略图 → 复用 PhotoLibraryKit 纯函数（感知哈希、质量、文档分流）；精确哈希对本地文件字节。
- RAW：系统能出预览则分析，否则跳过该项。
- 视频：生成/显示预览（若本地可读）；可入手动待删；**不**跑 Exact/Visual/CaptureQuality。

### 删除

- 确认后：`FileManager.trashItem(at:resultingItemURL:)` 移入废纸篓。
- 失败：状态文案说明，不假装已删。
- UI 与照片库待删除清单分开，避免一次确认误伤两种来源。

### 权限

- 每次扫描前 `startAccessingSecurityScopedResource`；结束 `stopAccessing`。
- bookmark 失效：提示用户重新选择该文件夹。

## §4 模块边界

| 模块 | 职责 |
|------|------|
| `PhotoLibraryKit` | `classify` 变更；`AnalyzableKind` / `CleanupLane`；连拍优选纯函数；文档分流纯函数；文件夹枚举与文件媒体探测（无 AppKit UI） |
| `PhotoDataKit` | indexer 接入；文档队列与连拍优选 UI；元数据字段；Mac 文件夹 store/扫描编排（`#if os(macOS)`） |
| `PhotoMind-macOS` | 选文件夹面板、能力文案；沙盒文件访问 entitlement（若需 user-selected file read） |
| `Docs/DECISIONS.md` / `ROADMAP.md` | 推翻「连拍/RAW/动图不分析」「第一版不做文件夹导入」中与本设计冲突的句子 |

不引入第三套大重构式「MediaSource」协议层级（避免方案 2）；文件夹与 Photos 在 UI/ID 层隔离，分析纯函数共享。

## §5 错误与降级

- 单资产失败不中断整次扫描；汇总跳过原因计数。
- 无本地缩略图 / RAW 无预览：跳过分析，不下载。
- 文件夹 bookmark 失效：阻断该源扫描并引导重选。
- 废纸篓 API 失败：状态文案说明错误；该文件**保留**在待删除列表，不标记为已删除。

## §6 测试与完成标准

### 自动化

- `classify`：burst / raw / animation → analyze；video → skip。
- 连拍优选：同 `burstIdentifier` 成一组；不同 id 不成组；无 id 的近时序不进连拍优选。
- 文档：白底高文字覆盖样本 → 进文档队列；`CaptureQualityPolicy` / indexer **无**过曝 finding。
- 文件夹：枚举扩展名；视频不进自动分析；身份键稳定；trash 调用可测抽象。
- 回归：Live Photo 可分析；截图 lane；删除保护。

### 手动（Mac）

- 添加含 JPEG + DNG + MP4 的文件夹；图出现在分析结果；视频仅列表可预览；确认删除后在废纸篓可见。
- 照片库中一张连拍组出现「连拍优选」；一张白底文档出现在文档整理而非拍摄质量。

## §7 文档同步

实现完成后必须改：

- `Docs/DECISIONS.md`：分析范围、连拍优选、文档队列、Mac 文件夹就地+废纸篓；删除「第一版不做文件夹导入」与「连拍整组暂不分析」等冲突句。
- `Docs/ROADMAP.md`：将本项从「以后单独开计划」移到已实现/本轮说明；视频专业算法仍留以后。

## 风险

| 风险 | 缓解 |
|------|------|
| RAW 解码慢/失败 | 跳过+计数；禁网 |
| 连拍与近时序相似重叠 | 优选用 burst id；相似管道独立；文案区分 |
| 文档漏检继续进质量 | 正向文档队列 + 加强阈值 + 对用户截图场景单测 |
| 文件夹误删 | 仅废纸篓；与库待删 UI 分离；二次确认 |
| 沙盒无权读用户目录 | macOS entitlements：user-selected files；bookmark |
