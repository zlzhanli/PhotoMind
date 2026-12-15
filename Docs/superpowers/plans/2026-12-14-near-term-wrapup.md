# PhotoMind 近端收尾 Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** 交付「在照片 App 中打开（仅启动）」、元数据同步子集（决定/标签/组审核 + 身份确认），以及真机验证清单；不实现远期功能。

**Architecture:** `PhotoLibraryKit` 提供跨平台 `OpenInPhotosApp`。`PhotoDataKit` 新增 CloudKit **sync** 容器（仅 `Synced*` 模型）；现有 metadata / deviceLocal 保持 `.none`。本机 UI 仍用 `assetID` 决定/标签；写入时双写 sync；启动后 `SyncReconciler` + `compareIdentity` 映射，uncertain 进确认队列。

**Tech Stack:** Swift 6、SwiftUI、PhotoKit、SwiftData、CloudKit（SwiftData `.private`）、Swift Testing。iOS 17+、macOS 14+。

**Design spec:** `Docs/superpowers/specs/2026-12-14-near-term-wrapup-design.md`

## Global Constraints

- 遵守 `Docs/DECISIONS.md`；与本 plan 冲突时先改 DECISIONS 再改代码。
- 分析读取必须 `isNetworkAccessAllowed = false`。
- 禁止带 `localIdentifiers`（或任何资产定位参数）的 Photos URL。
- 不同步原图、缩略图、人脸/Vision、建议、扫描 cursor、质量分。
- 设备本地容器始终 `cloudKitDatabase: .none`。
- 未经用户当轮明确要求，禁止 `git commit` / `push` / 新建分支。
- 不做地点、人物、文件夹导入、连拍优选、视频画质、小组件、壁纸相册。

## File map

| 文件 | 职责 |
|------|------|
| `Packages/PhotoLibraryKit/.../OpenInPhotosApp.swift` | 启动 Photos.app |
| `Packages/PhotoLibraryKit/.../PhotosLaunchURL.swift` | 可测的 URL 构造（禁止资产参数） |
| `Packages/PhotoDataKit/.../SyncRecords.swift` | `Synced*` 模型 |
| `Packages/PhotoDataKit/.../SyncIdentityKey.swift` | `recordKey` / `IdentityEvidence` 转换 |
| `Packages/PhotoDataKit/.../PhotoStores.swift` | 增加 sync 容器；`AppStores` 扩展 |
| `Packages/PhotoDataKit/.../SyncRepository.swift` | sync upsert / fetch |
| `Packages/PhotoDataKit/.../SyncReconciler.swift` | 远端 → 本机映射与确认队列 |
| `Packages/PhotoDataKit/.../MetadataRepository.swift` | 双写决定/标签；维护 `PhotoIdentityRecord` |
| `Packages/PhotoDataKit/.../ReviewCenterView.swift` | 打开按钮、设置同步区、确认 UI |
| `Apps/PhotoMind-iOS/PhotoMind-iOS.entitlements` | iCloud + CloudKit |
| `Apps/PhotoMind-macOS/PhotoMind-macOS.entitlements` | 同上 |
| `PhotoMind.xcodeproj/project.pbxproj` | iOS 挂 entitlements；CloudKit capability |
| `Docs/ROADMAP.md` / `Docs/DECISIONS.md` | 与设计对齐 |
| `Docs/superpowers/plans/2026-12-14-device-verification-checklist.md` | 人工验证清单 |

**iCloud 容器 ID（两端相同）：** `iCloud.com.photomind`

---

### Task 1: Photos 启动 URL 纯函数 + OpenInPhotosApp

**Files:**
- Create: `Packages/PhotoLibraryKit/Sources/PhotoLibraryKit/PhotosLaunchURL.swift`
- Create: `Packages/PhotoLibraryKit/Sources/PhotoLibraryKit/OpenInPhotosApp.swift`
- Test: `Packages/PhotoLibraryKit/Tests/PhotoLibraryKitTests/OpenInPhotosAppTests.swift`

**Interfaces:**
- Consumes: 无
- Produces:
  - `public enum PhotosLaunchURL { public static func iOSLaunchURL() -> URL; public static func macOSApplicationURL() -> URL }`
  - `public enum OpenInPhotosError: Error, Equatable { case cannotFormURL; case openFailed }`
  - `public enum OpenInPhotosApp { @MainActor public static func open() async -> Result<Void, OpenInPhotosError> }`

- [ ] **Step 1: 写失败测试**

```swift
import Testing
@testable import PhotoLibraryKit
import Foundation

@Test func iOSLaunchURLHasNoAssetParameters() {
    let url = PhotosLaunchURL.iOSLaunchURL()
    #expect(url.scheme == "photos-redirect")
    #expect(url.host == nil || url.host?.isEmpty == true)
    #expect(url.path.isEmpty || url.path == "/")
    #expect(url.query == nil)
    #expect(!url.absoluteString.lowercased().contains("localidentifier"))
}

@Test func macOSApplicationURLPointsAtPhotosApp() {
    let url = PhotosLaunchURL.macOSApplicationURL()
    #expect(url.isFileURL)
    #expect(url.path.contains("Photos.app"))
}
```

- [ ] **Step 2: 跑测确认失败**

```bash
swift test --package-path Packages/PhotoLibraryKit --filter OpenInPhotosAppTests
```

Expected: 编译失败或测试失败（符号不存在）。

- [ ] **Step 3: 实现纯函数与 open()**

`PhotosLaunchURL.swift`:

```swift
import Foundation

public enum PhotosLaunchURL {
    /// iOS：仅启动 Photos，禁止任何资产定位参数。
    public static func iOSLaunchURL() -> URL {
        URL(string: "photos-redirect://")!
    }

    public static func macOSApplicationURL() -> URL {
        URL(fileURLWithPath: "/System/Applications/Photos.app")
    }
}
```

`OpenInPhotosApp.swift`: 用 `#if os(iOS)` / `#elseif os(macOS)` 分别 `UIApplication.shared.open` / `NSWorkspace.shared.open`；失败返回 `.openFailed`。

- [ ] **Step 4: 跑测通过**

```bash
swift test --package-path Packages/PhotoLibraryKit --filter OpenInPhotosAppTests
```

Expected: PASS

- [ ] **Step 5: 若用户要求再 commit**（默认跳过）

---

### Task 2: 审核 UI 接入「在照片 App 中查看」

**Files:**
- Modify: `Packages/PhotoDataKit/Sources/PhotoDataKit/ReviewCenterView.swift`
  - `ReviewZoomCover` 工具栏或底部加按钮
  - `RegularFilmDetail` / compact 单张菜单加同一按钮
  - `ReviewCenterModel` 增加 `statusMessage` 更新方法（若已有则复用）

**Interfaces:**
- Consumes: `OpenInPhotosApp.open()`
- Produces: 用户可见入口与状态文案

- [ ] **Step 1: 在 model 增加打开动作**

```swift
func openInPhotosApp() {
    Task { @MainActor in
        let result = await OpenInPhotosApp.open()
        switch result {
        case .success:
            statusMessage = "已打开照片 App。系统未提供跳到单张的公开接口，请自行定位。"
        case .failure:
            statusMessage = "无法打开照片 App。"
        }
    }
}
```

- [ ] **Step 2: UI 按钮文案统一为「在照片 App 中查看」**，调用 `model.openInPhotosApp()`。至少两处：放大预览、组内单张菜单。

- [ ] **Step 3: 编译**

```bash
swift build --package-path Packages/PhotoDataKit
```

Expected: 成功（或按现有工程方式用 xcodebuild）。

- [ ] **Step 4: 手动点一次按钮**（模拟器即可）：应出现成功或失败文案，且打开 URL **不含** localIdentifier。

---

### Task 3: Sync 模型与三容器

**Files:**
- Create: `Packages/PhotoDataKit/Sources/PhotoDataKit/SyncRecords.swift`
- Create: `Packages/PhotoDataKit/Sources/PhotoDataKit/SyncIdentityKey.swift`
- Modify: `Packages/PhotoDataKit/Sources/PhotoDataKit/PhotoStores.swift`
- Test: `Packages/PhotoDataKit/Tests/PhotoDataKitTests/SyncIdentityKeyTests.swift`

**Interfaces:**
- Consumes: `IdentityEvidence`
- Produces:
  - `SyncedDecisionRecord`, `SyncedTagRecord`, `SyncedTagAssignmentRecord`, `SyncedGroupReviewRecord`, `SyncedIdentitySkipRecord`
  - `public enum SyncIdentityKey { public static func recordKey(for evidence: IdentityEvidence) -> String?; public static func tagKey(name: String) -> String }`
  - `PhotoStores.makeSyncContainer(inMemory:)`；`AppStores.sync: ModelContainer`

- [ ] **Step 1: 写 recordKey 测试**

```swift
@Test func recordKeyPrefersCloudIdentifier() {
    let key = SyncIdentityKey.recordKey(for: IdentityEvidence(cloudIdentifier: "c1", contentFingerprint: "fp", pixelWidth: 10, pixelHeight: 10))
    #expect(key == "cloud:c1")
}

@Test func recordKeyFallsBackToFingerprintAndSize() {
    let key = SyncIdentityKey.recordKey(for: IdentityEvidence(contentFingerprint: "abc", pixelWidth: 100, pixelHeight: 80))
    #expect(key == "fp:abc:100x80")
}

@Test func recordKeyNilWhenInsufficient() {
    #expect(SyncIdentityKey.recordKey(for: IdentityEvidence()) == nil)
}

@Test func tagKeyNormalizes() {
    #expect(SyncIdentityKey.tagKey(name: "  旅行  ") == "tag:旅行")
}
```

- [ ] **Step 2: 实现 `SyncIdentityKey` 与 `SyncRecords`**

`SyncedDecisionRecord` 字段至少：`recordKey: String`、`intentRaw: String`、`reviewedAt: Date`、`note: String`、`cloudIdentifier: String`、`contentFingerprint: String`、`pixelWidth: Int`、`pixelHeight: Int`。

其余 `Synced*` 按 design spec。SwiftData `@Model` 类；**不要**把本机 `assetID: UUID` 放进 sync 模型。

- [ ] **Step 3: 扩展 PhotoStores**

```swift
public static func makeSyncContainer(inMemory: Bool = false) throws -> ModelContainer {
    let schema = Schema(Self.syncModels)
    let configuration = ModelConfiguration(
        "PhotoMindSync",
        schema: schema,
        isStoredInMemoryOnly: inMemory,
        cloudKitDatabase: inMemory ? .none : .private("iCloud.com.photomind")
    )
    return try ModelContainer(for: schema, configurations: [configuration])
}
```

`AppStores` 增加 `public let sync: ModelContainer`，init 中创建；创建失败时的策略见 Task 7（可先 `throws`，应用层已有 Result）。

**注意：** metadata 与 deviceLocal **保持** `cloudKitDatabase: .none`。metadata 模型列表**不要**移除本机 `DecisionRecord`/`TagRecord`（双写需要）。

- [ ] **Step 4: 跑测**

```bash
swift test --package-path Packages/PhotoDataKit --filter SyncIdentityKeyTests
```

Expected: PASS

---

### Task 4: SyncRepository 双写 + 本机身份维护

**Files:**
- Create: `Packages/PhotoDataKit/Sources/PhotoDataKit/SyncRepository.swift`
- Modify: `Packages/PhotoDataKit/Sources/PhotoDataKit/MetadataRepository.swift`
- Modify: `Packages/PhotoDataKit/Sources/PhotoDataKit/ReviewCenterView.swift`（构造 repository 时传入 sync context，若需要）
- Modify: `Apps/PhotoMind-iOS/PhotoMindApp.swift`、`Apps/PhotoMind-macOS/PhotoMindApp.swift`
- Test: `Packages/PhotoDataKit/Tests/PhotoDataKitTests/SyncRepositoryTests.swift`

**Interfaces:**
- Consumes: `SyncIdentityKey`, sync `ModelContext`, metadata `ModelContext`
- Produces:
  - `SyncRepository.upsertDecision(evidence:intent:reviewedAt:note:)`
  - `upsertTag` / `upsertTagAssignment` / `upsertGroupReview` / `recordSkip`
  - `MetadataRepository` 在 `setDecision` / `clearDecision` / `createTag` / `deleteTag` / `assignTag` 成功后调用 sync upsert（sync context 可选；nil 则跳过）

- [ ] **Step 1: 写双写测试（内存双容器）**

```swift
@Test @MainActor func setDecisionAlsoUpsertsSyncedDecisionWhenIdentitySufficient() throws {
    let metadata = try PhotoStores.makeMetadataContainer(inMemory: true)
    let sync = try PhotoStores.makeSyncContainer(inMemory: true)
    let metaRepo = MetadataRepository(context: metadata.mainContext, syncContext: sync.mainContext)
    // insert PhotoAssetRecord + PhotoIdentityRecord with cloud id
    // setDecision(assetID:intent: .favorite)
    // fetch SyncedDecisionRecord from sync → intent favorite, recordKey cloud:...
}
```

另写：身份不足时本机决定仍写入，sync 无新行。

- [ ] **Step 2: 实现 `SyncRepository` 与 `MetadataRepository` 可选 `syncContext`**

构造：

```swift
public init(context: ModelContext, syncContext: ModelContext? = nil)
```

在 `setDecision(assetID:intent:note:)` 保存本机后：

1. 读取或创建 `PhotoIdentityRecord`（若尚无 cloud/fingerprint，用 asset 的 `exactHash` 与宽高填 fingerprint 侧）。
2. `SyncIdentityKey.recordKey` 非 nil 则 upsert `SyncedDecisionRecord`。

`clearDecision`：删除本机决定；若有 recordKey，删除对应 `SyncedDecisionRecord`。

标签：创建/删除/赋值时同步 `SyncedTag*`。

- [ ] **Step 3: 组审核 keeper**  
在 `ReviewCenterModel.chooseKeeper` / 保留推荐路径里，成功 `setDecision(.keep)` 后，对组成员身份计算 `memberFingerprint`（可用现有组 `memberFingerprint` 若已有；否则对成员 recordKey 排序 join），upsert `SyncedGroupReviewRecord`。

- [ ] **Step 4: App 注入 sync**

```swift
ReviewCenterView(
    context: stores.metadata.mainContext,
    syncContext: stores.sync.mainContext,
    ...
)
.modelContainer(stores.metadata)
.environment(\.deviceLocalContainer, stores.deviceLocal)
```

- [ ] **Step 5: 跑测**

```bash
swift test --package-path Packages/PhotoDataKit --filter SyncRepositoryTests
swift test --package-path Packages/PhotoDataKit
```

Expected: 相关测试 PASS；既有 MetadataRulesTests 仍绿。

---

### Task 5: SyncReconciler + uncertain 队列

**Files:**
- Create: `Packages/PhotoDataKit/Sources/PhotoDataKit/SyncReconciler.swift`
- Test: `Packages/PhotoDataKit/Tests/PhotoDataKitTests/SyncReconcilerTests.swift`

**Interfaces:**
- Consumes: `compareIdentity`, sync + metadata contexts, `MetadataRepository.setDecision` / tag APIs
- Produces:
  - `public struct IdentityConfirmationItem: Identifiable, Equatable`（含 syncRecordKey、intent 摘要、候选本机 localIdentifier 列表）
  - `public struct SyncReconcileResult`（appliedCount、pendingConfirmations、unmatchedCount）
  - `public final class SyncReconciler` with `func reconcile() throws -> SyncReconcileResult`
  - `func confirm(item:boundLocalIdentifier:)` / `func skip(item:)`

- [ ] **Step 1: 写 reconciler 测试**

覆盖：

1. 远端 favorite + 本机同 cloud id → 本机出现 `.favorite`。
2. 同 fingerprint 不同像素 → pending confirmation，本机无决定。
3. skip 后再次 reconcile 不再进入 pending。
4. 本机 `reviewedAt` 更新时不覆盖较新本机决定。

- [ ] **Step 2: 实现 Reconciler**

伪代码要点：

```swift
for decision in syncedDecisions {
    if skipped.contains(decision.recordKey) { continue }
    let evidence = decision.asEvidence()
    let matches = localIdentities.filter { compareIdentity(evidence, $0.evidence) == .same }
    if matches.count == 1 {
        // if local decision newer, skip apply
        try meta.setDecision(assetID: matches[0].assetID, intent: ...)
    } else if uncertainOrMultiple {
        pending.append(IdentityConfirmationItem(...))
    }
}
```

缩略图请求禁止网络。

- [ ] **Step 3: 在 `ReviewCenterModel.load` / 启动后调用 `reconcile()`**，保存 `pendingConfirmations`。

- [ ] **Step 4: 跑测 PASS**

---

### Task 6: 设置页同步说明 + 确认 UI

**Files:**
- Modify: `Packages/PhotoDataKit/Sources/PhotoDataKit/ReviewCenterView.swift`（`ReviewSettingsView` + 新 `IdentityConfirmationView`）

- [ ] **Step 1: 设置增加「跨设备同步」块**

文案：

- 「同步收藏、标签、决定和组审核结果。不同步照片、缩略图和人脸数据。」
- 同步不可用时显示原因（无 sync 容器 / iCloud）。
- 按钮：「待确认的匹配 (N)」→ sheet 列表。

- [ ] **Step 2: 确认 sheet**

每项：摘要 + 候选缩略图；「就是这张」「都不是」「稍后」。

- [ ] **Step 3: 「清空全部记录」同时清空 sync 容器中 `Synced*`（经 `SyncRepository.clearAll()`）。`clearAnalysisAndSuggestions` 不动 sync。**

- [ ] **Step 4: 编译两端 target（Xcode 或 xcodebuild）。**

---

### Task 7: Entitlements 与 CloudKit 工程配置

**Files:**
- Create: `Apps/PhotoMind-iOS/PhotoMind-iOS.entitlements`
- Modify: `Apps/PhotoMind-macOS/PhotoMind-macOS.entitlements`
- Modify: `PhotoMind.xcodeproj/project.pbxproj`（iOS `CODE_SIGN_ENTITLEMENTS`）

- [ ] **Step 1: entitlements 内容（两端）**

保留现有 photos/sandbox 项，并增加：

```xml
<key>com.apple.developer.icloud-container-identifiers</key>
<array>
    <string>iCloud.com.photomind</string>
</array>
<key>com.apple.developer.icloud-services</key>
<array>
    <string>CloudKit</string>
</array>
```

macOS 另保留 `com.apple.security.app-sandbox` 与 photos-library。若 CloudKit 需要 network client，按签名要求补 `com.apple.security.network.client`。

- [ ] **Step 2: iOS target 设置 `CODE_SIGN_ENTITLEMENTS = Apps/PhotoMind-iOS/PhotoMind-iOS.entitlements`**

- [ ] **Step 3: 开发者账号下创建 iCloud 容器 `iCloud.com.photomind`**（需在 Xcode Signing & Capabilities 勾选 iCloud/CloudKit；若 CI 无账号，代码与 entitlements 仍提交，清单注明需人工开容器）。

- [ ] **Step 4: `makeSyncContainer(inMemory: false)` 失败时**  
`AppStores` 可降级：`sync` 改为内存 `.none` 容器并设 `syncAvailabilityMessage`，保证本机可启动。

---

### Task 8: 文档对齐

**Files:**
- Modify: `Docs/DECISIONS.md`
- Modify: `Docs/ROADMAP.md`
- Create: `Docs/superpowers/plans/2026-12-14-device-verification-checklist.md`

- [ ] **Step 1: DECISIONS 增加**

- 允许无资产参数的 Photos 启动 URL；禁止资产 deep link。
- 仅 sync 子集上云；metadata 分析库与 deviceLocal 不上云。
- uncertain 身份须用户确认。

- [ ] **Step 2: ROADMAP 更新阶段 4/6 实现状态**（打开入口已实现但仅启动 App；阶段 6 为同步子集）。

- [ ] **Step 3: 写入验证清单**（见附录原文）。

---

### Task 9: 包级回归

- [ ] **Step 1:**

```bash
swift test --package-path Packages/PhotoLibraryKit
swift test --package-path Packages/PhotoDataKit
```

Expected: 全部 PASS。

- [ ] **Step 2: 按附录清单在模拟器/真机勾选能勾的项；CloudKit 双机项在有容器后测。**

---

## 附录：设备验证清单

完整可勾选副本写入 `Docs/superpowers/plans/2026-12-14-device-verification-checklist.md`：

1. 有限权限只显示已授权资源；拒绝权限时授权文案正确。
2. 飞行模式下滚动/扫描不触发 iCloud 原图下载。
3. 同一静图两份 → 精确重复同组；编辑副本不与原图精确合并；中断扫描再开不重算已完成项。
4. 近时序相似静图成组；原因含「更清晰」或「明显过曝」类表述。
5. 确认前不调用删除；删 Live Photo 进最近删除；受保护项默认不进删除列表。
6. 「在照片 App 中查看」能启动 Photos；文案不承诺跳到单张；URL 无 localIdentifier。
7. 双机同 iCloud：A 收藏/标签/决定 → B 可见；人脸与分析建议不同步；uncertain 走确认。
8. 清空分析保留决定/标签/收藏（含已同步项）。

---

## Spec coverage（自检）

| 设计项 | 任务 |
|--------|------|
| 打开 Photos（无 deep link） | Task 1–2 |
| sync 子集模型 + 三容器 | Task 3 |
| 双写决定/标签/组审核 | Task 4 |
| compareIdentity / uncertain UI | Task 5–6 |
| entitlements / 降级 | Task 7 |
| ROADMAP/DECISIONS/清单 | Task 8 |
| 回归 | Task 9 |
| 远期功能 | 明确不做 |
