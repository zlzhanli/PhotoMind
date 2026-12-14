# PhotoMind 二期：Vision 语义复核与人物近照破平局

日期：2026-12-11  
状态：供实现（一期由 Codex 落地后接续）  
父文档：`2026-12-11-explainable-quality-algorithms-design.md`  
文案语气：延续 **C**（短标签克制具体 / 主说明偏软可商量）  
约束：本机、不自动删、`isNetworkAccessAllowed = false`、不引入第三方 ML 包  
锁定依据：与设计草稿冲突时，以 `Docs/DECISIONS.md` 为准

## 0. 与 DECISIONS 对齐（实现前必读）

Codex 在一期核对时发现：**早期算法稿写过「优先合并连拍 / burstIdentifier」**，但 `Docs/DECISIONS.md` 已锁定：

> 连拍。即使连拍里包含 Live Photo，也先整组标成暂不支持。

**二期与一期实现必须遵守已锁定决定，不得用 burst 捷径推翻：**

| 项 | 要求 |
|----|------|
| 连拍资源 | **不进入自动分析**（`classify` 仍为暂不支持）；不进相似组、不做 Feature Print、不做脸部破平局、不进自动删除建议 |
| 成组输入 | 仅 **可分析** 静图 / Live 静帧 / 截图（按既有 lane） |
| 保守分组 | **同 `CleanupLane` + 拍摄时间窗候选 + 双哈希（dHash/pHash）+ 色彩门控**；最终以哈希与色调为准 |
| 禁止 | 用 `burstIdentifier` / `representsBurst` **优先并组**或把连拍拉进分析池 |
| 文案 | 避免「连拍优选」「同一次连拍已合并」等暗示系统连拍被分析的说法；改用「时间接近的相似照片」「近时序近重复」等 |

父文档 `2026-12-11-explainable-quality-algorithms-design.md` 里若仍出现「burst 优先并」，视为**已废止草稿**；以本条与 `DECISIONS.md` 为准。二期实现时顺手改掉代码/文案/测试里残留的 burst 成组逻辑。

「连拍优选」仍属 ROADMAP 远期能力，**不在二期范围**；若将来要做，必须先改 `DECISIONS.md` 再动代码。

## 1. 为何需要二期

一期用 **同 lane、时间窗候选 + dHash/pHash + 色调门控 + 分块质量**（在**非连拍**可分析资产上）处理近重复与可解释对比文案。仍会留下两类硬问题：

1. **哈希暧昧**：构图微变、滤镜、轻微裁切时，双哈希落在阈值边缘——并了可能误伤回忆，不并又漏组。  
2. **人物近照接近分**：两张清晰度/曝光几乎一样，但一张闭眼、一张睁眼；一期只能标「接近」，无法给出更准的留下建议。

二期只用 **Apple Vision 本机能力** 做「复核」与「破平局」，不替换一期主路径，也**不放宽连拍禁入分析**。

## 2. 目标与非目标

### 目标

- 对一期产出的**暧昧候选对/组**（仅可分析资产），用 Feature Print 距离决定并或拆。  
- 对组内 **close-call** 且像人物近照的成员，用脸/闭眼（及可选美学）打破平局，并写出可核对文案。  
- 扫描仍可取消、可增量缓存；热度可控（只对子集跑 Vision，不是全库）。  
- `analysisVersion` 升到 **3**（假设一期已用 2）；重扫替换旧建议。  
- 实现时核对并清除任何「burst 优先并组 / 连拍进分析」残留，与 `DECISIONS.md` 一致。

### 非目标

- 不跑全库两两 Feature Print（O(n²)）。  
- 不下载云端模型、不用 Core ML 自定义权重文件。  
- 不分析普通视频内容。  
- **不分析系统连拍（burst）**；不把连拍当相似组成组捷径。  
- 不因 Vision 失败而阻断一期结果：Vision 失败 → 保留一期结论并降级文案。  
- 不在模拟器上假装 Vision 可靠（见 §7 塌缩检测）。

## 3. 架构总览

```text
一期 VisualAnalysisIndexer.run()
  → 经典指标 + 双哈希成组 + qualityScore + 对比原因
  → [二期开关开启时]
       AmbiguousPairDetector     // 标出暧昧对
       FeaturePrintRefiner       // Vision Feature Print 并/拆
       CloseCallFaceResolver     // 人物近照破平局
       ReasonDiff 追加 vision 差异枚举
  → 写回 groups / suggestions / 可选缓存字段
```

建议模块边界（实现时可拆文件，名字可微调但职责固定）：

| 模块 | 建议位置 | 职责 |
|------|----------|------|
| `VisionFeaturePrintService` | `PhotoLibraryKit` 或 `PhotoDataKit`（偏基础设施） | 对 `CGImage`/`localIdentifier` 生成并缓存 print；算距离；塌缩检测 |
| `AmbiguousPairDetector` | `PhotoLibraryKit` 纯函数优先 | 根据双哈希距离/色调/时间窗标记暧昧对 |
| `FeaturePrintRefiner` | 同上或 Indexer 内 | 对暧昧对并/拆 Union-Find |
| `CloseCallFaceResolver` | `PhotoLibraryKit` + Vision | 对 close-call 组选 keeper 附加信号 |
| `VisionAnalysisFlags` | 常量 | 阈值、开关、版本号 |

**线程：** Vision `perform` 同步且重，必须在后台队列；UI/`@MainActor` Indexer 只调度与写库。可用 `Task.detached` / 专用 `actor`。

## 4. 暧昧对：何时才跑 Feature Print

一期已经成组或成对比较后，对**仍可能该并却未并**、或**已并但证据弱**的边做复核。

### 4.1 输入

对同一 `CleanupLane`、**均已通过「可分析」分类**（非连拍/非 RAW/非动图/非普通视频）、时间窗内的候选对 `(A, B)`：

- `dDist` = dHash Hamming  
- `pDist` = pHash Hamming  
- `colorDist` = 平均色距离（一期门控用的同一度量）  
- `timeDelta` = `|creationDateA - creationDateB|`（可选）

**不要**用 `burstIdentifier` 作为候选对的入选或强制并条件。若资产带连拍标识，本就不应出现在分析池；若异常混入，检测器应直接丢弃。

### 4.2 「暧昧」定义（初值，集中常量）

满足**任一**：

**漏并候选（未在同一组，但值得 Vision 复核是否该并）：**

- `timeDelta ≤ 30s`（同 lane 时间窗；**不是**系统连拍并组）  
- 且双哈希落在「灰色带」：例如  
  - `(dDist ∈ [4, 10] && pDist ∈ [5, 12])`  
  - 且 `colorDist` 未超过硬拒绝阈值（色调已明显不同则不送 Vision）

**弱并边（已在同一组，证据偏弱，值得 Vision 复核是否该拆）：**

- 组内某边：`dDist ≥ 6 || pDist ≥ 7`，但仍因时间窗候选被并在一起  
- 或组大小 ≥ 3 且存在「与组中位 print 距离过大」的成员（精炼阶段）

**明确不送 Vision：**

- 连拍 / RAW / 动图 / 普通视频，或任何 `classify` ≠ analyze 的资产  
- 精确字节重复组  
- 双哈希已落在「近重复」强档（例如 d≤3 且 p≤4）且色调通过——一期已够稳  
- 色调硬拒绝  
- 不同 lane（截图 vs 实拍）

### 4.3 预算与节流

- 单次扫描最多处理 `maxVisionPairs`（建议初值 **800** 对；超过则按时间最近优先）。  
- 批大小 `visionBatchSize`（建议 **16～32**），批间可 `Task.yield`。  
- 缩略图边长建议 **256**（与一期一致）；Feature Print 输入用已有 CGImage，不拉原图。  
- 仍 `isNetworkAccessAllowed = false`：无本地缩略图则跳过该资产，计 `deferredCount`，不拖垮整次扫描。

## 5. Feature Print 复核

### 5.1 API 用法

```swift
import Vision

let request = VNGenerateImageFeaturePrintRequest()
request.imageCropAndScaleOption = .scaleFill
let handler = VNImageRequestHandler(cgImage: cgImage, options: [:])
try handler.perform([request])
let print = request.results?.first as? VNFeaturePrintObservation

var distance: Float = 0
try printA.computeDistance(&distance, to: printB)
// 更小 = 更相似
```

### 5.2 距离阈值（初值，真机校准）

文献/实践常见尺度约 0～2：

| 判定 | 距离条件 | 动作 |
|------|----------|------|
| 强相似 | `distance ≤ 0.35` | **强制并组**（即使一期未并） |
| 弱相似 | `0.35 < distance ≤ 0.55` | 保持一期结果；若一期未并则仍不并（保守） |
| 不相似 | `distance > 0.55` | **拆对/移出组**（即使一期因时间窗并在一起） |

原则：**并组要更严，拆组可略积极**——符合「宁可不并，也不误并」。

弱相似档不新增并组，避免 Vision 把「同一地点不同瞬间」误并成回忆二选一。

### 5.3 组操作语义

- **并：** Union-Find `join(A,B)`；更新 group 成员与 suggestion。  
- **拆：** 若 A、B 仅因弱边相连，断开后重算连通分量；孤立成员若无其它伙伴则不再成组。  
- 拆后重新跑该组的 `planGroupReview` 与差异文案。

### 5.4 缓存

建议在 `PhotoAssetRecord`（或旁路缓存表）增加：

| 字段 | 类型 | 说明 |
|------|------|------|
| `featurePrintVersion` | Int | 与 `analysisVersion` 或独立 vision schema 对齐 |
| `featurePrintData` | Data? | `VNFeaturePrintObservation` 可序列化表示；若系统 API 不便稳定序列化，可改为会话内内存缓存 + 仅存「已算过」标记 |
| `featurePrintAssetRevision` | Date?/Int | `modificationDate` 变化则失效 |

**实现注意：** `VNFeaturePrintObservation` 跨版本二进制稳定性不保证。更稳妥的一期落地方式：

1. **优先：进程内 / 单次扫描内存缓存**（`[localIdentifier: VNFeaturePrintObservation]`）。  
2. 若要持久化：存储 Apple 文档允许的 data 表示，并在 `featurePrintVersion` bump 时清空；失败则重算。

不要把 print 写进用户可见建议文案。

## 6. 人物近照破平局

### 6.1 触发条件（全部满足）

组内已由一期标为 **close-call**（综合分接近、未预勾删除），且：

- 组大小 2…N（建议先支持 **2～6** 人组；更大组只对「当前 keeper vs 次优」比较）  
- 至少两张检测到人脸  
- 「人物近照」启发式（初值）：最大脸相对短边占比 ≥ **0.18**，或脸数 ≥ 1 且主体清晰块与脸框重叠

非人物风景接近组：不跑脸部破平局，保持一期「接近，请你决定」。

### 6.2 Vision 信号

使用本机 Vision（按可用性降级）：

1. **人脸框** `VNDetectFaceRectanglesRequest`（必选）  
2. **面部标志 / 闭眼**  
   - 优先：能读到眼睛开合的请求（如 `VNDetectFaceLandmarksRequest`，用眼部高度/开合启发式）  
   - 若系统版本有更直接的 blink/eyes-open API，优先用官方语义  
3. **可选美学** `VNCalculateImageAestheticsScoresRequest`（iOS 18+ / 对应 macOS）  
   - 仅作 tie-break 第三键；不可用则跳过  
4. **可选：** 脸区域裁剪后再算一次分块清晰度，作为「脸是否糊」信号

### 6.3 Keeper 附加排序键（插入一期 close-call 之后）

在「系统收藏 / 编辑」之后、「盲目认 qualityScore」之前，对 close-call 人物组：

1. 睁眼优于闭眼（`eyesOpenScore` 更高）  
2. 脸区清晰度更高  
3. （可选）美学分更高且差距 ≥ 小阈值  
4. 再回退一期 qualityScore / 像素

若信号冲突或置信低：**不改 keeper**，维持「接近」文案，不强推删。

### 6.4 删除建议

破平局成功且差距足够：

- 可将闭眼明显更差的一方加入 `deleteSuggestionIDs`（仍受保护规则约束）  
- 若仍接近：继续不预勾删

## 7. 模拟器与塌缩检测

**问题：** 部分模拟器上 Feature Print 对所有图返回几乎相同向量，距离恒为 ~0，会把整桶误并。

**检测（扫描开始抽检）：**

1. 取 3～5 张**一期已判定明显不相似**的样本（不同 pHash，距离应大）。  
2. 算两两 Feature Print 距离。  
3. 若几乎全部 `distance == 0` 或 `< 0.02`，判定 **collapsed**：  
   - 本次扫描跳过全部 Feature Print 复核与依赖 print 的拆/并  
   - `statusMessage` 提示：「当前环境 Vision 特征不可用，已跳过语义复核」  
   - 人物脸部请求可仍尝试；若同样异常再跳过

真机不跑此短路，除非同样触发。

单元测试：用假 `distance` 注入测并/拆逻辑，不依赖模拟器 Vision 质量。

## 8. 文案扩展（语气 C）

在一期差异枚举上增加 Vision 相关项（有序，主说明最多仍 3 条）：

| 枚举 | 短标签 (A) | 主说明片段 (B) |
|------|------------|----------------|
| `.eyesClosedLikely` | 闭眼 | 更可能闭着眼睛 |
| `.faceSofter` | 脸糊 | 面部更糊一些 |
| `.lowerAesthetics` | （通常不单独做短标签，避免空泛） | 整体观感稍弱 |
| `.visionDissimilar` | —（用于拆组，不展示在单格） | 组说明可改为「语义上不够像，已拆开」 |
| `.visionConfirmedSimilar` | — | 组理由可补「语义上也接近」 |

主说明模板仍偏软，例如：

- 「这张和留下的很像，但更可能闭着眼睛；不确定就先留着」  
- 「这两张质量很接近；留下的那张睁眼更清楚——若你更在意另一张的表情，请手动改」

禁止把「美学分低」写成羞辱性措辞。

组级 `reason` 字符串：

- 一期：「与同组照片画面相似」等  
- 二期可细化为：「时间接近且画面与语义都接近」/「时间接近但语义不够像，未与其它张合并」  
- **禁止**：「同一次连拍已合并」等暗示系统连拍被分析的文案

## 9. Indexer 集成步骤（给实现者的顺序）

1. 确认一期已合并：`analysisVersion == 2`、双哈希、qualityScore、close-call、对比文案；**成组仅为同 lane + 时间窗候选 + 双哈希 + 色彩门控**，无 burst 优先并。  
2. 扫一遍并删除/改写残留的 `burstIdentifier` 成组捷径、连拍进分析池、以及「连拍」误导文案/测试；与 `DECISIONS.md` 对齐。  
3. 增加 `VisionFeaturePrintService` + 塌缩检测。  
4. 实现 `AmbiguousPairDetector` 纯函数 + 单测（输入不含连拍；时间窗 ≠ burst）。  
5. 在 `VisualAnalysisIndexer.run()` 经典成组之后插入 Feature Print 精炼；版本改为 **3**。  
6. 实现 `CloseCallFaceResolver`；接入 `planGroupReview` 或后处理 keeper。  
7. 扩展 `ReviewReasonContext` / 差异枚举与文案测试。  
8. 确认页继续显示压缩主因（含闭眼等）。  
9. `Docs/ROADMAP.md` 补一句：二期 Vision 仅复核暧昧与破平局；**不修改** `DECISIONS.md` 中「连拍暂不分析」条款（除非产品正式改决定）。

### 建议开关

```swift
enum VisionRefinementConfig {
    static let isEnabled = true           // 或 Info/设置「深度语义复核」
    static let maxPairsPerScan = 800
    static let mergeMaxDistance: Float = 0.35
    static let splitMinDistance: Float = 0.55
    static let faceMinRelativeSize: CGFloat = 0.18
}
```

设置页可加一项「扫描时做语义复核（更准，稍慢）」默认开；关闭则完全走一期。

## 10. 测试清单

### 纯逻辑（不依赖真 Vision）

- 暧昧灰色带边界：刚好进入/不进入 detector  
- 距离 ≤0.35 并组；>0.55 拆组；中间带不新增并  
- close-call + 闭眼信号改变 keeper；保护照片仍不进删除建议  
- 塌缩检测触发后跳过精炼  
- 文案：闭眼短标签「闭眼」；主说明含软语气且含具体差异  

### 集成 / 真机

- 同场景微变两张：一期暧昧 → 二期并入同一组  
- 同秒不同场景：一期若误并 → 二期拆开  
- 双人自拍一张闭眼：建议留下睁眼；确认页看得到原因  
- 断网 + 仅 iCloud 占位：跳过无缩略图资产，不崩溃  
- 大库（>5k）：Vision 对数量受 `maxPairsPerScan` 限制，扫描可完成  

### 回归

- 精确重复路径、保护规则、一期质量文案语气 C 不被破坏  
- **连拍仍为暂不支持**：不进分析池、不成相似组、不进自动删除建议；带 `burstIdentifier` 的资产即使时间接近也不因二期被并入  

## 11. 性能与发热

- Vision 只打暧昧子集，不做全库。  
- 内存缓存 print；及时释放 CGImage。  
- 批处理 + yield；可响应 `Task.isCancelled`。  
- 状态文案可报：「语义复核 120/400 对…」  

## 12. 风险与缓解

| 风险 | 缓解 |
|------|------|
| 阈值导致误并 | 弱相似不新增并；宁可不并 |
| 模拟器全并 | 塌缩检测 |
| print 持久化不稳 | 先内存缓存；持久化带 version |
| 闭眼误报 | 低置信不改 keeper；文案用「更可能」 |
| 扫描变慢 | 开关 + maxPairs + 仅暧昧对 |
| API 系统版本差 | 美学等可选；`#available` 降级 |
| 误把连拍拉进分析 | 分类层拦截 + 检测器丢弃；回归测试锁住 DECISIONS |

## 13. 成功标准

- 开启二期后：可分析资产上，暧昧近时序漏并减少；明显不同场景的时间窗误并减少。  
- 人物近照 close-call：能稳定把「明显闭眼」标出来，并在短标签/主说明体现语气 C。  
- 关闭开关或塌缩环境：行为退回一期，无崩溃、无整库误并。  
- **连拍策略与 `DECISIONS.md` 一致**：仍不自动分析；无 burst 优先并组。  
- 单测覆盖并/拆/破平局/文案/连拍不入池；真机抽样可校准阈值常量。

## 14. 实现完成时需改动的主要文件（预期）

- `Packages/PhotoLibraryKit/.../VisualMetrics.swift` 或新 `AmbiguousPairing.swift`  
- 新：`VisionFeaturePrintService.swift`、`CloseCallFaceResolver.swift`（名称可调整）  
- `Packages/PhotoLibraryKit/.../ReviewReasoning.swift`、`GroupReview.swift`  
- `Packages/PhotoDataKit/.../VisualAnalysisIndexer.swift`（`analysisVersion = 3`）  
- `Packages/PhotoDataKit/.../Records.swift` / `MetadataRepository.swift`（若持久化 print）  
- 测试：`PhotoLibraryKitTests`、必要的 Indexer 级测试  
- `Docs/ROADMAP.md`、`Docs/DECISIONS.md` 各补简短决策  

## 15. 交给 Codex 的一句话指令（可复制）

> 按 `Docs/superpowers/specs/2026-12-11-phase2-vision-refinement-design.md` 实现二期：在一期「同 lane + 时间窗候选 + 双哈希 + 色彩门控」质量/文案之后，对暧昧对做 Vision Feature Print 并/拆复核，对人物近照 close-call 做闭眼/脸清晰破平局；含塌缩检测、预算上限、analysisVersion=3、语气 C 文案与单测。严格遵守 `Docs/DECISIONS.md`：连拍整组暂不分析，禁止 burstIdentifier 优先并组；实现时清掉设计稿残留的连拍成组逻辑。失败时降级回一期结果，不自动删除。
