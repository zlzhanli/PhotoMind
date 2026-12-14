# PhotoMind 三栏信息架构：收敛分析入口

日期：2026-12-13  
状态：待实现（交给 Codex）  
范围：UI/导航、扫描入口、**相册三栏批量选择与删除**。扫描算法与分组逻辑不改；删除须走批量 `performChanges`（见质量 v2 文档第 5 节）。可与质量 v2 / AI roadmap 并行；导航冲突时本 spec 优先于旧「分析工具 6 Tab」交互。  
相关：`ReviewCenterView.swift`、`LibraryBrowser.swift`（`LibraryAccessView`）、`ReviewSettingsView`、`PhotoLibraryDeletion.swift`  
依赖：`Docs/superpowers/specs/2026-12-13-quality-v2-and-batch-delete.md` **§5 相册批量删除**（Task 5 底座 + Task 6 UI；若尚未实现，Task IA-9 须一并完成该节）

> 实现约束：TDD 能测的尽量测（纯函数、Model 计算属性）；未经用户明确要求，不 git commit / push / 建分支。用户可见文案简体中文。

---

## 0. 目标

用户扫完图库后，**不打开任何 sheet** 就能在 **底片** 处理：完全重复、相似、单张拍摄质量；待删项只在 **确认** 集中删除；**相册** 浏览照片 / 截图 / 视频，且**三个分栏都支持批量选择与批量删除**。去掉相册右上角「分析工具」里 6 个分段。

---

## 1. 三栏职责（不变）

底部 Dock 保持 **底片 | 确认 | 相册**，禁止改成两栏或把确认并进底片。

| 栏 | 职责 |
|----|------|
| **底片** | 扫描入口、扫描结果摘要、处理重复组 / 相似组 / 单张画质 |
| **确认** | 待删除清单与「确认删除」；分段 **待删除 | 已留下**（现有逻辑保留：已留下不显示确认删除） |
| **相册** | 照片 / 截图 / 视频网格、预览、**三栏均需批量选择与批量删除** |

---

## 2. 要删除的交互

1. **相册页**（`ReviewLibraryPage`）移除右上角 `sparkle.magnifyingglass` 按钮，以及 `isShowingAnalysisBrowser` + 弹出 `LibraryAccessView` 的 sheet。
2. **`LibraryAccessView` 不再作为产品入口**。可以删除该 struct，或保留最小实现仅供预览/测试；**用户路径里不得再出现** `navigationTitle("分析工具")` 和 `BrowserFilter` 六分段 Picker。
3. 扫描动作**不得**再藏在相册 sheet 的 `⋯` 菜单里。

---

## 3. 底片改造

### 3.1 队列模式 `FilmQueueMode`

在 `ReviewCenterModel`（或 `ReviewTypes`）增加：

```swift
enum FilmQueueMode: String, CaseIterable, Identifiable {
    case groups          // 完全重复 + 相似（现有 ReviewGroupSnapshot）
    case captureQuality  // 单张拍摄质量建议
}
```

`@Published var filmQueueMode: FilmQueueMode = .groups`

### 3.2 单张画质列表

```swift
var captureQualityQueue: [ReviewAssetSnapshot] {
    // 有 SuggestionKind.captureQuality 建议；
    // decision 不是 ignore / deleted；
    // 仍能在 PhotoKit 里找到。
    // 按 suggestions 的 createdAt 或 creationDate 降序。
}
```

与 `groups` 并列，**不要求** groupID。

### 3.3 扫描摘要 `ScanSummary`（纯函数或 Model 计算属性）

扫描结束（`startFullLibraryScan` 或设置里等价流程）后更新：

| 字段 | 含义 |
|------|------|
| `duplicateGroupCount` | `groups` 里标题含「完全重复」的组数 |
| `similarGroupCount` | 其余 `groups` 组数 |
| `captureQualityCount` | `captureQualityQueue.count` |
| `unsupportedCount` | 见 5.2（可选，扫描时若能 cheap 统计则填） |

底片顶部（空状态或工作台上方）显示 **摘要条**（可点击）：

- 文案示例：`3 组完全重复 · 12 组相似 · 8 张拍摄质量待看`
- 点「完全重复/相似」→ `filmQueueMode = .groups`，选中第一组
- 点「拍摄质量」→ `filmQueueMode = .captureQuality`，`focusedAssetID = captureQualityQueue.first`

若 `groups` 与 `captureQualityQueue` 都为空，摘要条隐藏，只显示 `statusMessage`。

### 3.4 空状态「开始扫描」

保留 `CompactFilmPage` 的 `startPage`，文案微调为：

- 说明：在本机分析重复、相似与拍摄质量；不会自动删除。
- 主按钮：**开始扫描**（行为不变：确认对话框 → `startFullLibraryScan`）。
- 次按钮：**仅检查拍摄质量** → 调用现有 `startCaptureQualityScan()`。
- 移除或改写「去相册看看整卷」：可保留为切 Dock 到相册。

**扩展 `startFullLibraryScan`（产品行为，二选一实现，推荐 A）：**

- **A（推荐）**：对话框增加 Toggle「包含拍摄质量扫描」，默认 **开**；开则在 exact + visual 之后自动 `CaptureQualityIndexer.run`，摘要里含 `captureQualityCount`。
- **B**：完整扫描仍只做 exact + visual；拍摄质量只靠「仅检查拍摄质量」或设置页单独触发。

任选一种写进 `statusMessage` 收尾文案，并更新摘要。

### 3.5 iPhone（compact）组列表

`CompactFilmPage` 在 `filmQueueMode == .groups` 且 `!groups.isEmpty` 时：

- 工作台**上方**增加横向 `ScrollView` 组卡片（复用 `RegularFilmPage` 侧栏信息的缩小版：标题、张数、一行缩略图），点击切换 `activeGroupID`。
- 保留「上一组 / 下一组」。

`filmQueueMode == .captureQuality` 时：

- 横向条显示画质队列缩略图；左右切换 `focusedAssetID`。
- 主区复用现有大图 + 理由 UI：`captureQualityReasons` / `asset.suggestions` 里 `captureQuality` 的 `reason` 列表展示（与组内理由区风格一致）。

### 3.6 画质模式底栏 Dock

`filmQueueMode == .captureQuality` 时，底片 Dock 按钮逻辑：

| 状态 | 标题 | 动作 |
|------|------|------|
| 未在 `selectedIdentifiers` | 加入待删除 | 同 `performFilmDockAction` 的加入待删除（无组时 `confirmationGroupIDs[id] = nil`） |
| 已在待删除 | 移出待删除 | 移除 |
| — | **暂不处理**（次要，可放导航栏） | `setDecision(.ignore)` 并跳下一张 |

加入待删除后 **不强制**切确认页（与组内一致）；`statusMessage` 提示去确认页。

隐藏画质队列里 **无** `captureQuality` 建议的项（数据刷新后自动跳）。

### 3.7 Mac（regular）

`RegularFilmPage` 左侧列表上方增加分段 Picker：**重复与相似 | 拍摄质量**（绑定 `filmQueueMode`）。

- `groups` 模式：左侧列表现有组列表。
- `captureQuality` 模式：左侧列出 `captureQualityQueue`（日期 + 第一条 reason），右侧单张大图 + 理由 + Dock 同上。

### 3.8 设置入口

底片页眉区域（与「标签与设置」并列或仅在设置内）：扫描进行中时顶栏已有进度，**不必**再要放大镜。

---

## 4. 确认页（基本不动）

- 仍为 Dock 第二项；`待删除 | 已留下` 分段不变。
- Dock 上确认项旁数字 = `selectedIdentifiers` 中待删照片/视频数量（现有逻辑可对齐）。
- 从底片「加入待删除」后，用户自行切确认；可选增强：摘要条加「N 张待删除 → 去确认」按钮，`destination = .confirmation`（不强制自动跳转，避免打扰）。

**验收**：已留下分段无「确认删除」主按钮（现有 `isConfirmationPendingPane` 逻辑保持）。

---

## 5. 相册页

- 仅 **照片 | 截图 | 视频** 分段 + 网格（现有 `ReviewLibraryPage`）。
- **无**分析工具按钮、无扫描菜单。
- （可选，本期可做可不做）缩略图角标：若 `localIdentifier` 在任一组或 `captureQualityQueue` 中，显示小圆点；点小图仍只预览，角标旁不要求跳转底片。

### 5.1 三栏批量选择与删除（必做）

**照片、截图、视频三个分栏交互必须一致**，用户在哪一栏都能多选并批量删，不能只实现照片或截图。

实现细节与底座 API 以 `2026-12-13-quality-v2-and-batch-delete.md` **§5** 为准（`delete(localIdentifiers:)` 单次 `performChanges`、`librarySelection` 与确认清单 `selectedIdentifiers` 分离等）。本节只补充三栏一致性与视频分栏注意点。

#### 进入选择模式

1. 相册标题行右侧：**选择** / **完成**（与移除分析按钮后的布局并列，例如标题左、计数中、选择右）。
2. 三个分栏下 hint 统一提到批量能力，示例：  
   - 照片：「点『选择』可多选，批量删除或加入待删除。」  
   - 截图：同上  
   - 视频：「点『选择』可多选视频，批量删除或加入待删除。」

#### 选择模式下（`photos` | `screenshots` | `videos` 相同）

| 行为 | 说明 |
|------|------|
| 点格子 | 勾选 / 取消，**不**打开预览 |
| 勾选 UI | 格子右下角 `checkmark.circle.fill`（与现有 tile 样式一致） |
| 标题下 | 「已选 N 项」+ **全选本分栏** / **取消全选**（只选当前 `displayedAssets`，不跨分栏） |
| 隐藏项 | `PHAsset.isHidden` 不可勾选，尝试选中时忽略 |
| 切换分栏 | 清空 `librarySelection`，退出选择模式或保持选择模式但清空（推荐：**保持选择模式、清空选中**，避免误删另一分栏） |
| 点「完成」 | 退出选择模式并清空 `librarySelection` |

#### 底部 Dock（`destination == .library` 且 `isLibrarySelecting == true`）

替换相册默认空操作，显示两个按钮（文案随 N 变化）：

1. **删除 N 项**（破坏性强调）→ App 内二次确认 → `model.deleteFromLibrary(localIdentifiers: Array(librarySelection))` → **一次**系统照片删除确认。  
2. **加入待删除** → 将选中 id **并入** `selectedIdentifiers`（可提示「已在确认清单」），清空 `librarySelection` 并退出选择模式；用户到 **确认** 页统一删。

未进入选择模式时，相册 Dock **不**显示上述按钮（与现有一致）。

#### 非选择模式

- 点格子：预览 / 播放（Live Photo、视频照旧）。
- **长按** context menu：保留 **删除这一张**（内部走 `delete(localIdentifiers: [id])` 批量 API，长度 1）。
- **视频分栏**：取消「点格子即 toggle `manualVideos` / `selectedIdentifiers`」的单独逻辑；视频只在 **选择模式**下通过 `librarySelection` 勾选。非选择模式下仅预览。`manualVideos` 仍作为视频列表数据源，但不与相册多选混用两套选中态。

#### 验收用例（手测 + 尽量自动化底座）

| 分栏 | 操作 | 期望 |
|------|------|------|
| 照片 | 选择 5 张 → 删除 N 项 | 只弹 **1 次** 系统删除确认；回到网格已刷新 |
| 截图 | 选择 5 张 → 删除 N 项 | 同上 |
| 视频 | 选择 3 段 → 删除 N 项 | 同上；视频从网格消失 |
| 任一分栏 | 选择若干 → 加入待删除 | 确认页「待删除」出现对应项；相册选择清空 |
| 任一分栏 | 切换 照片↔截图 | 选中项清空，不误删另一分栏 |

---

## 6. 设置页补充

在 `ReviewSettingsView` 增加块 **「扫描」**（在「分析数据」之上）：

| 控件 | 行为 |
|------|------|
| 开始完整扫描 | 同底片，需 `onScan`/`onVisualAnalysis` 从 `ReviewCenterView` 注入到 Settings（通过 model 闭包或 Environment，避免 Settings 直接依赖 App 层） |
| 仅检查拍摄质量 | `startCaptureQualityScan()` |
| 说明 | 扫描在后台进行，可切换三栏，进度在顶栏 |

增加块 **「图库说明」**（替代原「暂不支持」Tab）：

- 静态文案：视频、连拍、RAW、动图等不参与自动分析（引用 `PhotoAccess.livePhotoNote` / `SkipReason` 标题）。
- 可选：显示 `unsupportedCount`——在 `load()` 时轻量统计（对 `libraryPhotos` 用 `classify(MediaFacts)`，`case .skip` 计数），仅数字 + 「可在系统照片 App 中查看」，**不要**再做一个全屏列表 Tab。

移除 `LibraryAccessView` 后，**批量把画质勾进确认**的旧 UI 删除；等价能力：

- 底片画质模式逐张「加入待删除」；或
- 画质模式导航栏按钮 **「将全部画质建议加入待删除」**（调用现有 `addCaptureQualityToConfirmation(captureQualityQueue.map(\.localIdentifier))`，跳过受保护）。

---

## 7. `LibraryBrowser.swift` 清理

| 项 | 处理 |
|----|------|
| `BrowserFilter` 六分段 | 删除或 `private` 且无任何引用 |
| `LibraryAccessView` | 删除，或缩减为 `ScanProgressPlaceholder` 仅测试用 |
| `LibraryBrowserModel` | 若相册/设置不再用，保留给单元测试或删除；`classify` + `SkipReason` 仍在 PhotoLibraryKit |
| 相册 sheet 专用参数 | `enqueueExactScan`、`captureQualityReasons` 等从公共 API 删掉 |

若 Mac/iOS App 曾单独展示 `LibraryAccessView`，改为打开 `ReviewCenterView`。

---

## 8. 任务拆分

### Task IA-1：Model 与摘要

- `FilmQueueMode`、`captureQualityQueue`、`ScanSummary`
- 扩展 `startFullLibraryScan`（选 A 或 B 并写测试/文档一句）
- 测试：`captureQualityQueue` 过滤 ignore、排序

### Task IA-2：移除相册分析 sheet

- `ReviewLibraryPage` 去掉按钮与 sheet
- 确认无 `LibraryAccessView` 产品引用

### Task IA-3：底片 compact 组条 + 画质工作台

- 横向组列表、画质队列、`filmDock` 画质分支
- 「暂不处理」→ `.ignore`

### Task IA-4：底片 regular 双模式侧栏

- 分段 Picker + 画质详情布局

### Task IA-5：摘要条 UI + 扫描对话框 Toggle（若选 A）

- 点击跳转模式与首项

### Task IA-6：设置页扫描 + 图库说明 + 画质批量加入待删除

- 注入扫描闭包到 `ReviewCenterModel`（例如 `var runFullScan: (() -> Void)?` 由 `FilmReviewHome` 赋值）

### Task IA-7：清理 `LibraryBrowser.swift`

- 删除死代码；`swift test` 全绿

### Task IA-8：文档

- `Docs/ROADMAP.md` 一句：分析入口收敛到底片三栏

### Task IA-9：相册三栏批量选择与删除

- 实现本文 **§5.1**；若 `PhotoLibraryDeletion.delete(localIdentifiers:)`、`deleteFromLibrary` 批量路径尚未存在，按质量 v2 **Task 5** 先做。
- 文件：`ReviewLibraryPage`、`ReviewDock`（library + 选择模式入参）、`ReviewLibraryTile`
- 视频分栏去掉与非选择模式混用的 `toggleManualVideo` 点选删除路径（见 §5.1）
- 手测：§5.1 验收表四行；`swift test` 覆盖批量删除记录（质量 v2 Task 5 已有测试可复用）

---

## 9. 验收清单

- [ ] 相册页看不到「分析工具」和 6 分段。
- [ ] **照片、截图、视频** 均可「选择 → 删除 N 项 / 加入待删除」，批量删除只触发 **一次** 系统确认。
- [ ] 扫完后在 **底片** 能看到摘要，并能进入重复/相似组与画质队列。
- [ ] iPhone 底片有多组时能横向点选组，不靠猜「上一组/下一组」。
- [ ] 确认仍为 Dock 第二项；待删除可删，已留下无确认删除。
- [ ] 暂不支持说明在设置「图库说明」，无独立 Tab。
- [ ] `swift test`（PhotoLibraryKit + PhotoDataKit）通过。

---

## 10. 不做

- 不改 Dock 为两栏。
- 不在相册恢复完整重复/相似网格浏览器。
- 本期不做语义搜索、不做相册角标（若未做可选节可跳过）。