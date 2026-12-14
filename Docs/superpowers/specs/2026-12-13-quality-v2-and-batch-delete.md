# PhotoMind 质量算法 v2 与相册批量删除

日期：2026-12-13  
状态：待实现（交给 Codex）  
相关：`Docs/DECISIONS.md`、`2026-12-11-explainable-quality-algorithms-design.md`、`VisualMetrics.swift`、`CaptureQualityIndexer.swift`、`ReviewCenterView.swift`、`PhotoLibraryDeletion.swift`

> 实现约束：按任务顺序 TDD；未经用户明确要求，不 git commit / push / 建分支。  
> **测试环境**：本机 `swift test` 需要沙箱外权限。若出现 `sandbox_apply: Operation not permitted`，对 Shell/`swift test` 申请 `all`（或等价「禁用沙箱」）权限再跑；不要停在 Task 中间等待。Task 4（组内美学分破平局 + faceCaptureQuality）已在工作区实现并通过测试，可从 **Task 5** 继续。

---

## 0. 一句话

现在的拍摄质量只看「整张灰度图的像素统计」，不知道照片拍的是什么，所以会把文档白底当过曝、把夜景当欠曝、把机翼和屋檐当地平线。v2 先用系统自带的 Vision 判断**场景**（文档 / 夜景 / 有没有真正的地平线），再在**主体区域**上算曝光和清晰度；两路信号一致才给出提示。同时相册页支持多选，并且一次系统确认删除多张。

---

## 1. 试用中暴露的误判（验收用例）

| # | 照片 | 当前提示 | 实际 | 根因 |
|---|------|----------|------|------|
| A | 白底长文图（1179×2018，像截图被裁过） | 疑似过曝，74% 接近纯白 | 文档，白底是正常的 | 没识别「文档 / 文字图」，纯白占比直接判过曝 |
| B | 飞机窗外机翼 | 疑似地平线倾斜 8° | 机翼本来就是斜的，画面里没有要拉正的地平线 | `VNDetectHorizonRequest` 对任何长直线都会给角度，没有场景门控 |
| C | 屋顶与江边 | 疑似地平线倾斜 7° | 屋檐透视，不是地平线 | 同上 |
| D | 天坛夜景 | 疑似欠曝，79% 接近纯黑 | 夜景，主体（祈年殿）曝光正常 | 用整张图的黑像素占比，没区分夜景和主体 |

这四张在 v2 下都**不能**再出提示（用合成信号写单测锁住，见第 6 节）。

---

## 2. 调研结论（GitHub 与 Apple 文档）

### 2.1 同类开源 iOS 清理工具怎么做

| 项目 | 做法 | 对我们的启发 |
|------|------|--------------|
| [SPerekrestova/iphone-cleaner](https://github.com/SPerekrestova/iphone-cleaner)（MIT） | 感知哈希 + LSH、Feature Print、拉普拉斯模糊、`VNRecognizeTextRequest` 文字覆盖率判「文字图」、`VNCalculateImageAestheticsScoresRequest` 判低质量 | 文字图单独成类，不进模糊 / 曝光判断 |
| [Acker-Cloud/pictr](https://github.com/Acker-Cloud/pictr)（MIT） | 拉普拉斯清晰度**与 Vision 美学分交叉验证**；用 `isUtility` 找文档和票据 | 两路信号一致才判模糊，误报少 |
| [grifjef/bide-ios](https://github.com/grifjef/bide-ios)（MIT，iOS 17+） | 模糊候选**排除有人脸的照片**；相似组给推荐和理由；先进「复核篮」，两步确认 | 模糊判断要保守；人像不走全图模糊规则 |
| [ModernAmusements/sift](https://github.com/ModernAmusements/sift)（MIT） | dHash + Feature Print；模糊用保守阈值 | 与我们一期思路一致，没有更强的质量算法 |
| [idealo/imagededup](https://github.com/idealo/imagededup)（Apache-2.0，Python） | pHash / dHash / wHash / aHash + CNN 近重复 | 可参考 wHash；我们已有 pHash + dHash + Feature Print，暂不需要 |

结论：开源同类里质量判断最可靠的都是「**Apple Vision 场景 / 美学信号 + 经典像素指标兜底**」，没有哪个在端上跑大型 IQA 模型。

### 2.2 学术 / 通用 IQA

| 来源 | 说明 | 是否采用 |
|------|------|----------|
| [chaofengc/IQA-PyTorch (pyiqa)](https://github.com/chaofengc/IQA-PyTorch) | MUSIQ、TOPIQ、CLIP-IQA、BRISQUE、NIQE 等无参考质量模型的统一实现 | 只作算法参考 |
| [86Cao/IQA-ONNX-Models](https://huggingface.co/86Cao/IQA-ONNX-Models) | 预转 ONNX：MUSIQ 约 104 MB，CLIP-IQA 约 146 MB | **不采用**：包体太大，需要自转 CoreML 并对齐精度，与「本期不上大模型」冲突 |
| [idealo/image-quality-assessment (NIMA)](https://github.com/idealo/image-quality-assessment) | MobileNet 美学 / 技术质量 | 不采用，理由同上；Apple 系统美学分能覆盖 |
| Crete 等，[The blur effect](https://doi.org/10.1117/12.702790)（[scikit-image `blur_effect`](https://scikit-image.org/docs/stable/auto_examples/filters/plot_blur_effect.html)） | 再模糊对比：原图与再模糊图差别越小，原图越糊；0～1，便宜、可解释 | **采用**，作为第二路模糊信号 |
| [PyImageSearch FFT 模糊检测](https://pyimagesearch.com/2020/06/15/opencv-fast-fourier-transform-fft-for-blur-detection-in-images-and-video-streams/) | 去掉低频后的高频能量 | 可选；先用 Crete，效果不够再加 |
| Mertens 等，[Exposure Fusion](https://www.cs.princeton.edu/courses/archive/spring14/cos426/papers/Mertens07.pdf) | 每像素 well-exposedness = exp(−(i−0.5)² / (2·0.2²)) | **采用**，在主体区域上算曝光好坏 |

### 2.3 Apple Vision 端上能力（无需打包模型）

| API | 系统 | 用途 |
|-----|------|------|
| `VNClassifyImageRequest` | iOS 13 / macOS 10.15 | 场景标签。已确认存在：`document`、`printed_page`、`receipt`、`whiteboard`、`screenshot`、`night_sky`、`fireworks`、`concert`、`nightclub`、`candle`、`ocean`、`lake`、`beach`、`shore`、`water`、`desert`、`mountain`、`sunset_sunrise`、`aircraft`、`airplane`、`roof`、`building`、`interior_room`、`cityscape`。运行时用 `supportedIdentifiers()` 校验 |
| `VNGenerateAttentionBasedSaliencyImageRequest` | iOS 13 / macOS 10.15 | 主体区域，用来只在主体上算曝光 / 清晰度 |
| `VNRecognizeTextRequest`（`.fast`） | iOS 13 / macOS 10.15 | 文字框覆盖率，判「文字图」 |
| `VNDetectFaceCaptureQualityRequest` | iOS 13 / macOS 10.15 | 同一人多张之间比较脸部光线、清晰度、居中（0～1，**只做相对比较**） |
| [`VNCalculateImageAestheticsScoresRequest`](https://developer.apple.com/documentation/vision/vncalculateimageaestheticsscoresrequest) | **iOS 18 / macOS 15** | `overallScore`（−1～1，综合模糊、曝光等）和 `isUtility`（截图、票据、文档这类「不是回忆」的照片）。见 [WWDC24 10163](https://developer.apple.com/videos/play/wwdc2024/10163/) |

`VNDetectLensSmudgeRequest`（镜头脏污）只在开源 README 里看到，标注 iOS 26+，**未在 Apple 文档核实**，本期不做。

---

## 3. 已确认的决定：允许系统美学分（2026-12-13）

`DECISIONS.md` 原先写着「第一版不做……审美模型」。`VNCalculateImageAestheticsScoresRequest` 是系统自带、端上运行、不打包模型。用户已确认允许使用，限定用法：

1. `isUtility` 只用来把照片归到「文档 / 票据类」，不当作删除理由。
2. `overallScore` 只在两个地方用：拍摄质量提示的**第二路确认**、相似组内**接近分破平局**。不单独据此建议删除。
3. iOS 17 / macOS 14 没有这个 API，走纯经典指标，功能降级但不报错。

`DECISIONS.md` 已加「质量 v2」一节写明上述三条，不需要额外开关。

---

## 4. 算法设计

### 4.1 总流程（每张照片，拍摄质量扫描）

```text
缩略图（长边 256，已按 EXIF 转正）
  → 场景信号 SceneSignals
      labels（VNClassifyImageRequest，取置信度 ≥ 0.3 的标签）
      textCoverage（VNRecognizeTextRequest .fast，文字框面积占比）
      saliencyRect（主体框，失败则用中心 60% 区域）
      aesthetics（iOS 18+：overallScore / isUtility，可空）
  → 像素信号 PixelSignals（全图 + 主体区域各一份）
      clipping dark / bright、均值、Mertens well-exposedness
      拉普拉斯分块清晰度、Crete 模糊值
  → horizon（只在场景允许时才请求，见 4.4）
  → CaptureQualityPolicy.evaluate(scene, pixels, horizon) -> [CaptureFinding]
```

`CaptureQualityPolicy` 是**纯函数**，放在 `PhotoLibraryKit`，不依赖 Vision / PhotoKit，便于单测。Vision 调用只在 `PhotoDataKit` 的分析器里做，把结果填进信号结构。

### 4.2 场景分类（先于一切判断）

```swift
public enum CaptureScene: String, Sendable {
    case utility      // 文档、票据、白板、文字图、截图类
    case night        // 夜景、烟花、演出、烛光
    case normal
}
```

判定顺序：

1. `utility`：满足任一
   - 标签含 `document`、`printed_page`、`receipt`、`whiteboard`、`screenshot`
   - `textCoverage ≥ 0.12`
   - iOS 18+ 且 `aesthetics.isUtility == true`
2. `night`：标签含 `night_sky`、`fireworks`、`concert`、`nightclub`、`candle`，或「全图均值 ≤ 60 且主体区域均值 ≥ 全图均值 + 25」（暗背景、亮主体）
3. 其余为 `normal`

### 4.3 各类提示规则

**utility**：不出过曝、欠曝、模糊、倾斜提示。可选出一条中性说明「看起来是文档或文字截图，未做拍摄质量判断」，**默认不显示**，不写入建议。

**过曝**（仅 `normal`）——三条都满足：

- 主体区域亮部裁切 ≥ 0.30
- 主体区域 Mertens well-exposedness 均值 < 0.35
- iOS 18+ 有美学分时还要 `overallScore < 0`；没有美学分时把裁切阈值提到 0.40

**欠曝**——

- `night`：只看主体区域。主体暗部裁切 ≥ 0.45 且主体 well-exposedness < 0.25 才提示，文案写「夜景主体偏暗」。用例 D 的主体是亮的，不会触发。
- `normal`：同过曝的对称规则。

**模糊**（`normal` 与 `night`）——

- 人像景深（`.depthEffect`）或检测到人脸：**只在主体框 / 脸框内**算，不看全图（背景虚化是有意的）。
- 两路都要同意：主体区域分块清晰度低（沿用现有 `blockSharpness` 阈值），并且 Crete 模糊值 ≥ 0.45（初值，待校准）。
- iOS 18+：再加 `overallScore < -0.2` 才提示。

### 4.4 地平线倾斜（最严格）

只在**同时满足**时才发 `VNDetectHorizonRequest`：

- 场景是 `normal`
- 标签至少含一个：`ocean`、`lake`、`beach`、`shore`、`water`、`desert`、`sunset_sunrise`
- 标签不含：`aircraft`、`airplane`、`roof`、`building`、`interior_room`、`cityscape`

再要求：horizon 置信度 ≥ 0.9，角度在 3°～20°。

用例 B（`airplane` / `aircraft`）和 C（`roof` / `building`）在门控阶段就被拦下，不会请求 horizon。

### 4.5 相似组内排序（小改）

- 每张照片的 `qualityScore` 保留，作为组内主排序依据。
- iOS 18+：组内综合分差 < 8 时，`overallScore` 差 ≥ 0.15 先于闭眼 / 面部信号破平局。
- 所有系统：有人脸时，用 `VNDetectFaceCaptureQualityRequest` 的结果替换现有自算的 `faceSharpnessScore`（同为 0～1，只在组内相对比较；阈值沿用 `closeFaceSharpnessDifference = 0.15`）。人脸派生值按 DECISIONS 只写**设备本地容器**。
- `selectKeeper` 的结构不变（先圈接近最高分的候选，再破平局），只是多一路信号。

### 4.6 文案

每条提示必须带「看了什么、为什么」。示例：

- 过曝：「主体区域约 41% 接近纯白，高光细节可能丢失。」
- 夜景欠曝：「夜景里主体也偏暗，约 52% 接近纯黑。」
- 模糊：「主体区域边缘细节偏弱，再模糊后几乎没有变化。」
- 倾斜：「检测到水平线约 6° 倾斜，可以检查是否需要拉正。」

拍摄质量提示仍然只是**提示**，不自动进入删除建议，不改变现有保护规则。

---

## 5. 相册批量删除

### 5.1 现状问题

- 相册页（照片 / 截图 / 视频）只能长按单张删除，一次一张。
- `ReviewCenterModel.confirmDeletion()` 和相册单删都逐张调用 `PhotoLibraryDeletion.delete(localIdentifier:)`，每张一次 `performChanges`。**删 N 张，iOS 弹 N 次系统确认**。

### 5.2 交互

1. 相册页标题右侧加「选择」按钮，进入选择模式；按钮变成「完成」。
2. 选择模式下：
   - 点格子 = 勾选 / 取消，不再打开预览；格子右下角显示勾选态（复用现有 `checkmark.circle.fill`）。
   - 标题下方显示「已选 N 项」，以及「全选本分栏 / 取消全选」。
   - 支持在网格上**拖动连续选择**（可选，第二步做；第一步先保证点选可用）。
3. 底部 dock 的操作按钮在选择模式下替换为两个：
   - **删除 N 项**（主操作，破坏性样式）
   - **加入待删除**（把选中项并入 `selectedIdentifiers`，跳到确认页）
4. 点「删除 N 项」→ App 内确认框：「将 N 项移到照片 App 的最近删除，30 天内可恢复。」若含系统收藏或用户相册成员，加一行「其中 K 项已收藏或在你的相册里」→ 确认后**只触发一次**系统删除确认。
5. 隐藏照片不允许被选中（沿用现有规则）。
6. 切换分栏时清空选择；退出选择模式时清空选择。

### 5.3 实现要点

- `PhotoLibraryDeletion` 新增：

  ```swift
  public static func delete(localIdentifiers: [String]) async throws -> [String]
  ```

  一次 `PHAsset.fetchAssets(withLocalIdentifiers:)`，过滤掉已不存在的；在**同一个** `performChanges` 里 `deleteAssets(fetchResult)`；返回实际提交删除的 identifier。`performChanges` 是原子的：用户在系统框里取消或失败时整体抛错，不做部分成功处理。
- 单张删除改为调用批量版本（数组长度 1），删除旧的单张实现，避免两套逻辑。
- `ReviewCenterModel`：
  - `confirmDeletion()` 改为一次批量删除；成功后批量写删除记录。
  - 新增 `deleteFromLibrary(localIdentifiers: [String]) async`，相册批量删除复用。
- `MetadataRepository` 新增 `recordSuccessfulDeletions(_ items: [DeletionRecordInput])`：一次 fetch、批量插入或更新、**一次** `save`；失败时 `rollback` 并把错误抛给调用方。状态栏写「照片已删除，但删除记录保存失败」，不吞错。
- 选择状态放在 `ReviewLibraryPage` 的 `@State`（`isSelecting`、`librarySelection: Set<String>`），不复用确认清单的 `selectedIdentifiers`，避免两边互相污染。

---

## 6. 任务拆分（Codex 按顺序做）

### Task 1：场景与策略纯函数（PhotoLibraryKit）

文件：

- 新建 `Packages/PhotoLibraryKit/Sources/PhotoLibraryKit/CaptureQualityPolicy.swift`
- 测试 `Packages/PhotoLibraryKit/Tests/PhotoLibraryKitTests/CaptureQualityPolicyTests.swift`

内容：

- `SceneSignals`、`PixelSignals`（全图 + 主体）、`HorizonSignal`、`AestheticsSignal?`、`CaptureScene`、`CaptureFinding`（kind + 中文 reason）
- `classifyScene(_:) -> CaptureScene`
- `shouldRequestHorizon(scene:labels:) -> Bool`
- `CaptureQualityPolicy.evaluate(...) -> [CaptureFinding]`
- 阈值集中放到 `CaptureQualityThresholds`

先写失败测试：

- 用例 A：labels 含 `document`、全图亮部裁切 0.74 → 无提示
- 用例 A'：无标签但 `textCoverage = 0.3` → 无提示
- 用例 B：labels 含 `airplane`、`sky` → `shouldRequestHorizon == false`，且即使传入 8° horizon 也无倾斜提示
- 用例 C：labels 含 `roof`、`building`、`water` → 不请求 horizon
- 用例 D：labels 含 `night_sky`，全图暗部 0.79，主体均值高、主体暗部 0.1 → 无欠曝
- 正例：labels 含 `ocean`，horizon 6°、置信度 0.95 → 倾斜提示
- 正例：`normal`、主体亮部 0.45、well-exposedness 0.2、无美学分 → 过曝提示
- 正例：`night`、主体暗部 0.6、well-exposedness 0.15 → 「夜景主体偏暗」
- 美学分门控：其它条件满足但 `overallScore = 0.4` → 无过曝提示
- 人像：`isPortrait = true` 时模糊只看主体信号

### Task 2：像素指标（PhotoLibraryKit）

文件：`VisualMetrics.swift`（或新建 `PixelQualityMetrics.swift`）+ 测试

- `wellExposedness(grayscale:)`：Mertens 公式，灰度归一化到 0～1，σ = 0.2，返回均值
- `creteBlurEffect(grayscale:width:height:hSize: 11)`：按 Crete 2007（参考 scikit-image `blur_effect` 实现）；水平、垂直各算一次取最大
- `crop(grayscale:width:height:rect:)`：按归一化矩形裁出主体区域
- 测试：清晰棋盘格的 Crete 值明显小于盒式模糊后的同图；中灰图 well-exposedness 接近 1，纯黑 / 纯白接近 0

### Task 3：Vision 信号采集（PhotoDataKit）

文件：`CaptureQualityIndexer.swift`（重写 `CaptureQualityAnalyzer`），必要时新建 `SceneSignalCollector.swift`

- 同一个 `VNImageRequestHandler` 一次执行：classify + saliency + text（`.fast`，`usesLanguageCorrection = false`）
- 先算场景，只在 `shouldRequestHorizon` 为真时再跑 horizon
- iOS 18 / macOS 15：`if #available` 内跑美学请求，低版本系统跳过
- 任一请求失败只让对应信号为 `nil`，按「没有该信号」处理，不中断扫描；`deferred` 只用于缩略图不可用的情况
- 拍摄质量建议的 `analysisVersion` 升到 2

### Task 4：组内排序接入（可与 Task 3 并行）

文件：`GroupReview.swift`、`VisualAnalysisIndexer.swift`、`VisionAnalysisService.swift`、`DeviceLocalRepository.swift`、`Records.swift`

- `ReviewCandidate` 增加 `aestheticsScore: Double?`
- `selectKeeper` 在接近候选内：美学分（若有）→ 闭眼 → 脸部质量 → 像素 → id
- `faceSignal` 改用 `VNDetectFaceCaptureQualityRequest` 产出 `faceSharpnessScore`
- `aestheticsScore` 存元数据库 `PhotoAssetRecord`（不是人脸数据）；脸部质量仍只进设备本地库
- 视觉分析 `analysisVersion` 升到 4
- 测试：接近分时美学分差 ≥ 0.15 决定留下项；没有美学分时行为与现在一致（现有测试全部保持通过）

### Task 5：批量删除底座

文件：`PhotoLibraryDeletion.swift`、`MetadataRepository.swift`、`ReviewCenterView.swift`（`ReviewCenterModel`）

- `delete(localIdentifiers:)` 单次 `performChanges`
- `recordSuccessfulDeletions` 单次 `save`，失败 `rollback`
- `confirmDeletion()` 与单张删除都改走批量路径
- 测试（PhotoDataKit，内存容器）：批量记录 3 项后都有 `.deleted` 决定；已有记录的资产不重复插入

### Task 6：相册多选 UI

文件：`ReviewCenterView.swift`（`ReviewLibraryPage`、`ReviewLibraryTile`、`ReviewDock` 入参）

- 按第 5.2 节实现；长按菜单保留单张删除
- 提示文案改为「点『选择』可多选批量删除」
- 手测清单：截图分栏选 5 张 → 删除 → 只出现一次系统确认 → 回到相册时网格刷新、选择清空

### Task 7：文档与验证

- 用户确认后更新 `DECISIONS.md`（第 3 节）
- 跑测试：

  ```bash
  swift test --package-path Packages/PhotoLibraryKit
  swift test --package-path Packages/PhotoDataKit
  ```

- 真机回归：重新跑拍摄质量扫描，第 1 节四张照片都不再出提示；再挑 3 张确实过曝 / 欠曝 / 模糊的照片，确认仍能提示

---

## 7. 不做

- 不打包 MUSIQ / CLIP-IQA / NIMA 等 CoreML 模型（包体 100 MB 以上，需自转并对齐精度）。
- 不做镜头脏污检测（API 未核实）。
- 拍摄质量提示不自动进删除建议。
- 不改连拍、RAW、视频的分析范围。

## 8. 阈值校准

上文数字都是**初值**。Task 3 完成后，在 DEBUG 构建里把每张照片的场景标签、主体框、各项像素值、美学分写一行日志（不含人脸框和特征向量），用户在自己图库里挑 30～50 张标注后再调阈值。日志只在本机，不上传。
