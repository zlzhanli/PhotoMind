# PhotoMind 相似识别与质量判断：评估、端上 AI 与个性化

日期：2026-12-13  
状态：待实现（交给 Codex）  
前置：先完成 `2026-12-13-quality-v2-and-batch-delete.md`（场景门控、系统美学分、批量删除）。本文的任务编号接在它之后。  
相关：`Docs/DECISIONS.md`、`VisualMetrics.swift`、`VisionAnalysisService.swift`、`VisualAnalysisIndexer.swift`、`GroupReview.swift`、`Records.swift`、`PhotoStores.swift`、`ReviewCenterView.swift`

> 实现约束：按阶段顺序 TDD；未经用户明确要求，不 git commit / push / 建分支。所有模型都在设备上跑，照片不离开设备。

---

## 0. 一句话

先把「算法准不准」变成可测量的数字（阶段 A），再把系统已有的 Vision 特征向量用足（阶段 B），然后加一个可商用的小型图文模型做语义去重、场景识别和质量第二意见（阶段 C），用用户自己的取舍微调排序（阶段 D），最后在 iOS 27 上让系统端上大模型对「难分高下」的组给出看图意见（阶段 E）。每个阶段单独可交付，后一阶段依赖前一阶段的评估数据。

---

## 1. 现状短板

| # | 问题 | 位置 | 后果 |
|---|------|------|------|
| 1 | 相似候选只比 30 秒内的照片 | `NearDuplicateThresholds.candidateWindow = 30` | 同一景点隔两分钟重拍、微信收到的压缩副本、截图存两遍都找不到 |
| 2 | 并查集传递合并 | `nearDuplicateGroups` 里 `join` | A 像 B、B 像 C，A 和 C 不像也进同组；连拍或扫街时组越滚越大 |
| 3 | Vision 特征向量只在内存缓存 | `VisionAnalysisService.featurePrints` | 每次扫描重算，只能复核少数配对，不能当主力 |
| 4 | `bandCount` 参数没被使用 | `nearDuplicateGroups(bandCount:)` | 跨时间查重的分段索引没落地 |
| 5 | 用户决定只存最终意图、覆盖写 | `DecisionRecord`（metadata 库） | 没有历史、没有当时的分数，无法评估也无法学习 |
| 6 | 没有固定评估集 | — | 改一个阈值是变好还是变坏只能靠截图 |

---

## 2. 调研结论与选型

### 2.1 图文模型（阶段 C）

| 模型 | 许可证 | 图像编码器体积（int8） | iPhone 单张耗时 | 结论 |
|------|--------|------------------------|-----------------|------|
| [MobileCLIP / MobileCLIP2](https://github.com/apple/ml-mobileclip)（Apple） | 代码 MIT；**权重是 Apple ML Research Model TOU，只许非商业研究，明确排除商业产品** | S0 约 11M 参数 | 1.5 ms | **不用**，上架即违约 |
| [TinyCLIP ViT-39M/16](https://github.com/microsoft/Cream/tree/main/TinyCLIP)（Microsoft） | MIT | 约 35 MB | 约 8 ms（iPhone 16 Plus） | 候选，默认 |
| [SigLIP 2 base patch16-224](https://huggingface.co/google/siglip2-base-patch16-224)（Google） | Apache-2.0 | 约 84 MB（位置嵌入保留 fp16） | 约 14 ms | 候选，更准 |

体积与耗时数据来自 [houssemzaier/iris-scene-encoders](https://huggingface.co/houssemzaier/iris-scene-encoders) 的实测转换，Codex 须按 6.3 自行转换并复测。

**只打包图像编码器**。场景和质量用的是一组固定描述句，它们的文本向量在开发机上一次算好，作为 JSON 资源随 App 发布。这样不需要 170–570 MB 的文本编码器。代价是不支持「用一句话搜照片」，本期不做。

两个候选在阶段 A 的评估集上比，选准确率高的；差距 < 3 个百分点时选 TinyCLIP（体积小一半）。

### 2.2 质量的「第二意见」

[CLIP-IQA](https://arxiv.org/abs/2207.12396) 的做法：用成对的反义描述（「好照片 / 坏照片」「清晰 / 模糊」）和图像向量比相似度，得到不需要训练的质量分。研究里它和人类评分的相关性中等，只能当辅助信号。**只采用论文思路自己实现**；pyiqa 里的 CLIP-IQA 代码和权重是非商业许可证，不复制。

### 2.3 系统端上大模型（阶段 E）

iOS 27 / macOS 27 起，Foundation Models 的端上模型支持图片输入：在提示里放 `Attachment(cgImage)`，配合 `@Generable` 拿结构化结果（[文档](https://developer.apple.com/documentation/foundationmodels/analyzing-images-with-multimodal-prompting)，[WWDC26](https://developer.apple.com/videos/play/wwdc2026/241/)）。只在支持 Apple Intelligence、且模型具备视觉能力的设备上可用。

同一框架还提供 `PrivateCloudComputeLanguageModel`（Apple 私有云、更大模型）。它会把照片发出设备，**不用**。

### 2.4 不选的方案

- 云端大模型（GPT、Gemini、Claude）判断哪张最好：照片离开设备，和「不同步照片原件」冲突，按次计费且有网络延迟。
- MUSIQ、Q-Align、LIQE 等大型画质模型：几百 MB 到几 GB，整库扫描太慢，比「系统美学分 + 小型图文模型」多出的准确率不值。

---

## 3. 决定（已写入 `DECISIONS.md`「端上 AI」）

1. 所有 AI 推理在设备上完成，不使用任何云端模型，包括 Apple 私有云模型。
2. 不打包 MobileCLIP 权重（许可证不允许商用）。图文模型只从 MIT / Apache-2.0 许可的模型里选。
3. 用户的取舍记录和由此学到的偏好只存在本机库（`PhotoMindDeviceLocal`），不进 metadata 库。
4. AI 信号只能用于：分组复核、场景判断的第二票、接近分破平局、生成说明。**任何 AI 信号都不能单独让一张照片进入「可删除」**。
5. 端上大模型只在用户点按钮时运行，不在后台自动跑。

---

## 4. 阶段设计

### 阶段 A：评估与反馈记录

#### A.1 特征快照 `QualityFeatureVector`（PhotoLibraryKit，`Codable`, `Sendable`, `Equatable`）

所有字段可选，缺失就是 `nil`：

```swift
public struct QualityFeatureVector: Codable, Sendable, Equatable {
    public var qualityScore: Double?
    public var blockSharpness: Double?
    public var subjectSharpness: Double?      // quality v2 的主体区域清晰度
    public var subjectExposure: Double?       // quality v2 的主体区域曝光好坏
    public var eyesOpen: Double?
    public var faceCaptureQuality: Double?
    public var aestheticsOverall: Double?     // iOS 18+
    public var isUtility: Bool?
    public var clipQuality: Double?           // 阶段 C
    public var pixelCount: Int
    public var isFavorite: Bool
    public var hasAdjustments: Bool
}
```

由现有 `GroupReviewCandidate` 和记录字段组装，组装函数是纯函数，放在 `GroupReview.swift` 旁边。

#### A.2 反馈记录 `ReviewFeedbackRecord`（device-local，只追加，不覆盖）

| 字段 | 说明 |
|------|------|
| `id: UUID` | |
| `assetID: UUID` | |
| `groupID: UUID?` | 相似组；拍摄质量提示时为空 |
| `contextRaw: String` | `similarGroup` / `exactDuplicate` / `captureHint` |
| `suggestedRoleRaw: String` | 算法当时的建议：`keeper` / `deleteCandidate` / `closeCall` / `protected` / `hint` |
| `actionRaw: String` | 用户动作：`kept` / `addedToPending` / `removedFromPending` / `deleted` / `dismissedHint` / `changedKeeper` |
| `peerKeeperAssetID: UUID?` | 组内用户最终留下的那张 |
| `features: Data` | `QualityFeatureVector` 的 JSON |
| `algorithmVersion: Int` | 当时的 `analysisVersion` |
| `createdAt: Date` | |

- 加进 `PhotoStores.deviceLocalModels`。
- 写入点：`performFilmDockAction`、`confirmDeletion` 成功后、移出待删除、关闭拍摄质量提示、在组内改留另一张。
- 上限 5000 行，超过时删最早的，在写入时顺带清理。
- 写入失败只记日志（`Logger`），不打断用户操作。

#### A.3 指标（纯函数 `ReviewMetrics.summarize(_ records:) -> ReviewMetricsSummary`）

| 指标 | 定义 | 用途 |
|------|------|------|
| 留存一致率 | 用户最终留下的 == 算法建议留下的，占已处理相似组的比例 | 衡量组内排序 |
| 可删除采纳率 | `deleteCandidate` 里被删除或加入待删除的比例 | 衡量删除建议 |
| 误报率 | `hint` 里被关闭的比例，按提示类型分开 | 衡量拍摄质量提示 |
| 保护打扰率 | `protected` 里用户手动加入待删除的比例 | 判断保护规则是否过严 |

DEBUG 构建在设置页加「算法体检」，显示这四个数字和样本量。样本量 < 20 的指标显示「样本不足」。

#### A.4 固定评估集（开发用，不进仓库）

- 目录 `Packages/PhotoDataKit/Tests/EvalFixtures/`，加入忽略列表。不存在时相关测试用 `.enabled(if:)` 跳过。
- 内容：用户从自己相册挑的约 200 组照片，加上 quality v2 文档里的 4 张误判。另有一个 `labels.json`：每组人工标注应该留下哪张、哪些可删除，每张单图标注是否真有拍摄问题。
- 测试 `EvalHarnessTests` 跑完整流水线，输出留存一致率、可删除准确率（precision）、拍摄提示准确率和召回率。只打印，不作为通过条件；阶段 C 选模型、阶段 B 调阈值都以这里的数字为准。

### 阶段 B：相似识别 v2（只用系统能力）

#### B.1 持久化图像向量 `ImageEmbeddingRecord`（device-local）

| 字段 | 说明 |
|------|------|
| `assetID: UUID` | |
| `kindRaw: String` | `visionFeaturePrint` / `clip` |
| `modelVersion: String` | 例如 `featurePrint-r2`、`tinyclip-39m-int8-<sha前8位>` |
| `vector: Data` | Vision 特征向量用 `NSKeyedArchiver`（`VNFeaturePrintObservation` 支持 `NSSecureCoding`）；CLIP 向量存 Float16 |
| `sourceModificationDate: Date?` | 与 `PhotoAssetRecord.sourceModificationDate` 不同时重算 |

- 特征向量请求显式指定 revision 2（iOS 17 / macOS 14 可用），版本号写进 `modelVersion`。revision 不同的向量不能互相比距离。
- `VisionAnalysisService` 改成先查记录，没有或过期才计算；内存字典保留为本次扫描内的缓存。

#### B.2 按拍摄场次找候选

纯函数 `shootingSessions(_ items: [SessionItem]) -> [[String]]`（PhotoLibraryKit）：

- 按 lane 分开，按 `creationDate` 排序。
- 相邻两张间隔 > 10 分钟，或都有位置且相距 > 1 km，就切成新场次。没有日期的照片不进场次。
- 场次内部的候选配对：哈希接近（沿用现有阈值），或拍摄间隔 ≤ 30 秒，或场次 ≤ 200 张时全部两两配对。
- 每个候选配对用特征向量距离复核：≤ `T_near` 算近乎重复，≤ `T_similar` 算相似。初始值由 A.4 评估集定，先在 DEBUG 日志里打出距离分布。

#### B.3 不传递的分组

用完全连接分组（complete linkage）替换并查集：

- 按时间顺序处理配对。一张照片要加入某组，必须和组内**每一张**的距离都 ≤ 该组类型的阈值；否则看下一个组，都不行就新建一组。
- 每组最多 30 张，超过就按时间对半切开。
- 纯函数，输入是 id 列表和距离查询闭包 `(String, String) -> Float?`，返回结果确定、和输入顺序无关（先按时间、再按 id 排序）。

#### B.4 跨时间查重（截图 / 下载 lane）

- 不限时间窗口。64 位 pHash 切成 8 段、每段 8 位，建「段值 → 照片」索引。按抽屉原理，汉明距离 ≤ 7 的两张至少有一段完全相同。只比较至少共享一段的配对，汉明距离 ≤ 6 进入复核。
- 复核用特征向量距离 ≤ `T_near`。
- 这一 lane 的留存规则：分辨率高的优先，然后是拍摄日期早的；收藏、编辑过的保护规则不变。
- 删掉 `nearDuplicateGroups` 里没用的 `bandCount` 参数，分段逻辑放进新函数 `crossTimeDuplicateCandidates`。

### 阶段 C：端上图文模型

#### C.1 接入

- 协议 `ImageEmbedder`（PhotoDataKit）：`func embed(_ image: CGImage) throws -> [Float]`，以及 `modelVersion`、`dimension`。测试里用假实现。
- 实现 `CoreMLImageEmbedder`：`MLModel` 用 `.cpuAndNeuralEngine`，输入 224×224；预处理和所选模型一致（TinyCLIP 取中心正方形，SigLIP 2 整图缩放）。缩小要用面积滤波或分步缩小，一次双线性从大图缩到 224 会掉精度。
- 输出做 L2 归一化，以 Float16 存进 `ImageEmbeddingRecord(kind: clip)`。
- 文本向量资源 `ClipPrompts.json`：`{ modelVersion, prompts: [{ id, text, vector }] }`。加载时校验 `modelVersion` 和模型一致，不一致就整块停用阶段 C 并记日志。

#### C.2 用途一：语义相似（只做复核，不放宽删除）

- 场次内，特征向量距离落在 `T_similar` 到 `1.3 × T_similar` 之间的配对，用 CLIP 余弦相似度二次判断：≥ `T_clip` 就算相似。
- **只靠 CLIP 认出来的组标为「相似场景」，组内非留存照片只进「建议对比」（`closeCall`），不进「可删除」。**

#### C.3 用途二：场景第二票

每个场景类别有 3–5 句描述，取类内最高相似度，再在类间做 softmax（TinyCLIP 温度用 100；SigLIP 2 用模型自带的 `logit_scale` 和 `logit_bias` 做 sigmoid）。

| 场景 | 描述示例（英文，算向量用） |
|------|---------------------------|
| 文档 / 文字图 | a screenshot of text; a photo of a document; a receipt; a whiteboard with writing |
| 夜景 | a night scene of a city; a building lit up at night; fireworks at night |
| 有真实地平线 | the sea and the horizon; a lake with the horizon; a wide grassland with the horizon |
| 飞机窗外 | a view from an airplane window; an airplane wing in the sky |
| 建筑 / 屋顶 | a rooftop; a building facade; traditional chinese roof |
| 普通 | a photo of people; a photo of food; a photo of a pet; a street scene |

和 quality v2 的 `CaptureScene` 融合：

- 系统分类和 CLIP 都 ≥ 各自阈值，才认定为该场景。
- 系统分类没给出、CLIP ≥ 0.6 时，也认定为文档类和夜景类（它们只会**抑制**提示，误认的代价低）。
- 「有真实地平线」必须两路都同意，才允许跑地平线检测；只要 CLIP 认为是飞机窗外或建筑屋顶，就不跑。

#### C.4 用途三：质量第二意见（CLIP-IQA 思路）

反义描述对：

| 维度 | 正 | 反 |
|------|----|----|
| 总体 | Good photo. | Bad photo. |
| 清晰 | a sharp photo | a blurry photo |
| 欠曝 | a well-exposed photo | an underexposed, too dark photo |
| 过曝 | a well-exposed photo | an overexposed, washed-out photo |

每对做二元 softmax，取正面描述的概率，结果都在 0…1。用法：

- 拍摄质量提示：经典指标判定有问题时，还需要「对应维度 < 0.4」或「系统美学分 < −0.3」至少一条，才显示提示。
- 组内排序：在系统美学分之后、像素数之前破平局，总体分差 ≥ 0.1 才生效。
- 填进 `QualityFeatureVector.clipQuality`。

#### C.5 调度与性能

- 新建 `ImageEmbeddingIndexer`，接入现有扫描任务（`ScanTaskRecord` 游标可续扫）。复用 `AnalysisThumbnail`，一张缩略图同时喂特征向量和 CLIP。
- 每批 32 张。`ProcessInfo.thermalState >= .serious` 时暂停，恢复后继续；低电量模式下不跑阶段 C。
- 预估：5 万张约 10–15 分钟，主要花在取缩略图；向量约 1–1.5 KB/张，5 万张约 75 MB。

#### C.6 模型转换（开发机，`Tools/clip-export/`）

- Python 脚本：从 Hugging Face 固定 commit 拉权重，只导出图像编码器；coremltools 生成 ML Program，int8 按通道量化（SigLIP 2 的位置嵌入保留 fp16）。
- 同一脚本生成 `ClipPrompts.json`。
- 校验：100 张图上，Core ML 输出和 PyTorch fp32 的余弦相似度中位数 ≥ 0.999、最小 ≥ 0.998，不达标就不发布。
- 记录模型 sha256 和来源 commit。App 的「致谢 / 开源许可」页列出模型名称和许可证全文。

### 阶段 D：按用户习惯调整排序

#### D.1 训练数据

从 `ReviewFeedbackRecord` 里取相似组：用户最终留下的 `k`，和同组被删除或加入待删除的 `d`。每一对生成两条样本：`x = norm(f(k)) − norm(f(d))`，标签 1；以及 `−x`，标签 0。

- `norm`：每个特征用固定的尺度归一化到大约 0…1（写成常量表）。缺失的特征取 0，并加一个「是否缺失」指示位。
- 收藏、编辑过的照片不参与（它们由硬规则决定）。

#### D.2 模型

成对逻辑回归（Bradley-Terry 模型），纯 Swift 实现在 PhotoLibraryKit，不依赖 Create ML：

- 权重初值 `w₀` 取一组能复现当前排序的先验（`qualityScore` 为主）。
- 损失 = 对数损失 + λ‖w − w₀‖²，λ = 1.0，把权重往先验拉，防止样本少时跑偏。
- 全量梯度下降 300 轮，学习率 0.1。结果确定，有单元测试。
- 样本对 ≥ 30 时才训练。会在完成一次审阅、以及 App 启动后空闲时重训。

#### D.3 启用条件与用途

- 留出最近 20% 的样本做验证。个人模型的成对准确率比默认排序高 ≥ 5 个百分点，才启用；否则保持默认，并记录原因。
- 启用后，在 `selectKeeper` 的竞争集内部，替换「睁眼 → 人脸 → 像素」之前的那一步排序：竞争集先按个人分排，分差 < 0.05 再走原有破平局。收藏 / 编辑优先、竞争集的划定不变。
- 拍摄质量提示：某类提示累计 ≥ 20 次、被关闭比例 ≥ 70%，就把这类提示折叠到「可能有问题」里，不再在首页计数。纯计数，不需要模型。
- 存储：`PreferenceModelRecord`（device-local）存权重 JSON、样本量、验证准确率、训练时间、特征表版本。特征表版本变了就丢弃重训。

#### D.4 界面

- 设置页：「按我的习惯调整」开关（默认开，样本不足时显示「再处理 N 组后生效」），以及「重置学习记录」（清空反馈记录和偏好模型，需二次确认）。
- 留存理由里加一行，从权重最大且已启用的特征生成：「按你过去的选择，你更看重清晰度」。

### 阶段 E：端上大模型看图比较（iOS 27 / macOS 27+）

#### E.1 入口

- 工作台相似组里，有 `closeCall` 或用户打开组详情时，显示按钮「让 AI 比一比」。
- 用 `SystemLanguageModel.default` 检查可用性和视觉能力，不可用就不显示按钮（`#available(iOS 27, macOS 27, *)` 包裹，低版本整块编译排除）。
- 只在点按钮时运行，不在后台自动跑。

#### E.2 请求

- 最多 4 张，长边缩到 ≤ 1024 px，用 `Attachment(cgImage, orientation:)` 传入，`.label("p1")`…`.label("p4")`。
- 同时附上算法信号的文字摘要（每张的清晰度、曝光、睁眼、美学分），让模型的判断有依据。
- 指令用中文，要求只根据画面判断，给出简短理由。

```swift
@Generable
struct GroupVerdict {
    @Guide(description: "最值得留下的那张的标签，例如 p2")
    var best: String
    @Guide(description: "最多 3 条理由，每条不超过 30 个字")
    var reasons: [String]
    var issues: [ImageIssue]
    var confidence: VerdictConfidence
}

@Generable
struct ImageIssue {
    var label: String
    @Guide(description: "最多 2 条，例如 闭眼、主体模糊、过暗")
    var problems: [String]
}

@Generable
enum VerdictConfidence { case high, medium, low }
```

#### E.3 结果处理

- 校验：`best` 和 `issues[].label` 必须在本次传入的标签里，否则整个结果作废，显示「AI 暂时无法判断」。
- 结果显示在组详情的「AI 意见」区，包括理由和每张的问题。
- AI 倾向的那张和算法留存不同、且 `confidence != .low` 时，显示「AI 倾向第 N 张」和按钮「改留这张」。只有用户点了才改；改了就写一条 `changedKeeper` 反馈记录。
- AI 结果**从不**自动把照片放进待删除。
- 缓存：`AIVerdictRecord`（device-local），键是成员 id 排序后的指纹加上各自的 `sourceModificationDate`，命中就直接显示。
- 错误处理：护栏拒答、上下文超长、模型不可用，都显示「AI 暂时无法判断」并记日志，不弹错误框。

#### E.4 说明文案

模板文案仍是默认说明，AI 理由只出现在「AI 意见」区，并标注「由设备上的 Apple 智能生成」。

---

## 5. 任务拆分（接在 quality v2 的 Task 7 之后）

| 任务 | 内容 | 主要文件 | 测试 |
|------|------|----------|------|
| Task 8 | `QualityFeatureVector` 和组装函数 | `GroupReview.swift`（或新文件 `QualityFeatures.swift`） | 字段映射、缺失值 |
| Task 9 | `ReviewFeedbackRecord`、写入点、5000 行上限 | `Records.swift`、`PhotoStores.swift`、`MetadataRepository.swift` 或新 `FeedbackRepository.swift`、`ReviewCenterView.swift` | 追加不覆盖、超上限清理、写失败不抛 |
| Task 10 | `ReviewMetrics` 和 DEBUG「算法体检」 | 新 `ReviewMetrics.swift` | 四个指标、样本不足 |
| Task 11 | 评估夹具与 `EvalHarnessTests` | `Tests/EvalFixtures/`（忽略）、`EvalHarnessTests.swift` | 无夹具时跳过 |
| Task 12 | `ImageEmbeddingRecord`，特征向量 revision 2 持久化 | `Records.swift`、`VisionAnalysisService.swift` | 存取往返、修改日期失效、revision 不同不比较 |
| Task 13 | `shootingSessions` 与场次内候选 | `VisualMetrics.swift` 或新 `SimilarityGrouping.swift` | 10 分钟 / 1 km 切分、无日期、≤200 全配对 |
| Task 14 | 完全连接分组替换并查集 | 同上、`VisualAnalysisIndexer.swift` | A~B~C 但 A≁C 不同组、30 张切分、顺序无关 |
| Task 15 | `crossTimeDuplicateCandidates`，删 `bandCount` | 同上 | 抽屉原理召回、距离 7 能找到、截图 lane 留存规则 |
| Task 16 | `Tools/clip-export/` 转换脚本、两个候选模型、`ClipPrompts.json` | 新目录 | 余弦校验输出 |
| Task 17 | `ImageEmbedder`、`CoreMLImageEmbedder`、`ImageEmbeddingIndexer` | PhotoDataKit 新文件 | 假实现、版本不一致停用、过热暂停 |
| Task 18 | 场景第二票融合、CLIP-IQA、语义复核 | `CaptureQualityIndexer.swift`、quality v2 的场景纯函数、分组代码 | 4 张误判用例在两路信号下都不出提示；只靠 CLIP 的组不出可删除 |
| Task 19 | 用评估集选定模型并定阈值，结果写进本文第 7 节 | — | `EvalHarnessTests` 输出 |
| Task 20 | 成对逻辑回归训练、验证、启用条件 | 新 `PreferenceModel.swift`（PhotoLibraryKit） | 固定数据收敛、先验约束、样本 < 30 不训练、准确率不达标不启用 |
| Task 21 | 偏好接入 `selectKeeper`、提示折叠、设置页与重置 | `GroupReview.swift`、`ReviewCenterView.swift` | 收藏优先不变、竞争集不变、折叠计数 |
| Task 22 | Foundation Models 看图比较 | 新 `AIGroupVerdictService.swift`、`ReviewCenterView.swift` | 结果校验（非法标签作废）、缓存键、低版本编译排除 |
| Task 23 | 更新 `ROADMAP.md`、致谢页许可证 | 文档 | — |

可以并行的：Task 12–15 和 Task 16 互不依赖；Task 22 只依赖 Task 9。

---

## 6. 验证

- `swift test`：两个包全部通过。
- 4 张误判用例（quality v2 第 1 节）在 Task 18 后仍然不出提示。
- `EvalHarnessTests` 的数字和 Task 19 记录的基线比，留存一致率和可删除准确率都不能下降。
- 真机：1 万张图库完整扫描一遍，记录耗时、峰值内存、发热暂停次数，写进本文第 7 节。

---

## 7. 实测记录（Codex 完成 Task 19 后填写）

| 项 | 值 |
|----|----|
| 选定图文模型 | |
| `T_near` / `T_similar`（特征向量 r2） | |
| `T_clip` | |
| 评估集留存一致率（前 / 后） | |
| 评估集可删除准确率（前 / 后） | |
| 拍摄提示准确率 / 召回率（前 / 后） | |
| 1 万张扫描耗时 / 峰值内存 | |

---

## 8. 不做

- 任何云端模型，包括 Apple 私有云模型。
- MobileCLIP 权重。
- 用一句话搜照片（需要文本编码器）。
- 在设备上微调图文模型。
- 根据 AI 信号自动删除，或不经用户确认就改留存。
