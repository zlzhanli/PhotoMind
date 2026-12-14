# PhotoMind 阶段 0 与下一刀只读网格 Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** 把已锁定的清理规则做成可测试的双端工程，下一刀只增加不联网的只读网格。

**Architecture:** `PhotoLibraryKit` 持有媒体规则，`PhotoDataKit` 持有两个互不包含的 SwiftData 容器。应用层不复制这些规则。

**Tech Stack:** Swift 6、SwiftUI、PhotoKit、SwiftData、Swift Testing。iOS 17+、macOS 14+。

## Global Constraints

- 提交需要用户在当轮对话里明确要求；没有明确要求时不执行 `git commit`。
- 分析读取必须 `isNetworkAccessAllowed = false`。
- Live Photo 在 iOS 和 macOS 都进入分析；连拍、RAW、动图、普通视频只显示暂不支持。
- 替换建议不得修改 `DecisionRecord`。
- `FaceObservationRecord` 只能放进设备本地容器。
- 不实现 iCloud 照片开关模式，不实现相机文件夹导入。

---

### Task 1: 媒体分类、哈希计划和审核规则

**Files:**

- Create: `Packages/PhotoLibraryKit/Sources/PhotoLibraryKit/MediaClassification.swift`
- Create: `Packages/PhotoLibraryKit/Sources/PhotoLibraryKit/HashPlan.swift`
- Create: `Packages/PhotoLibraryKit/Sources/PhotoLibraryKit/GroupReview.swift`
- Test: `Packages/PhotoLibraryKit/Tests/PhotoLibraryKitTests/MediaRulesTests.swift`

**Interfaces:**

- Consumes: 无
- Produces: `classify(_:) -> MediaClassification`，`exactHashPlan(hasUserAdjustments:) -> ExactHashPlan`，`planGroupReview(_:) -> GroupReviewPlan?`

- [x] **Step 1: 写出分类、哈希和组审核测试**
- [x] **Step 2: 实现规则并通过 `swift test --package-path Packages/PhotoLibraryKit`**

规则的当前文本以 `Docs/DECISIONS.md` 为准。测试要锁住：Live Photo 可分析、连拍优先于 Live Photo、精确哈希不包含配对视频、受保护照片不进删除建议。

### Task 2: 建议与决定、两个数据库

**Files:**

- Create: `Packages/PhotoDataKit/Sources/PhotoDataKit/Records.swift`
- Create: `Packages/PhotoDataKit/Sources/PhotoDataKit/PhotoStores.swift`
- Create: `Packages/PhotoDataKit/Sources/PhotoDataKit/MetadataRepository.swift`
- Create: `Packages/PhotoDataKit/Sources/PhotoDataKit/IdentityMatch.swift`
- Test: `Packages/PhotoDataKit/Tests/PhotoDataKitTests/MetadataRulesTests.swift`

**Interfaces:**

- Consumes: 无
- Produces: `PhotoStores.makeMetadataContainer`，`PhotoStores.makeDeviceLocalContainer`，`MetadataRepository.replaceSuggestions`，`MetadataRepository.setDecision`，`compareIdentity`

- [x] **Step 1: 测试「替换建议后决定仍在」和「两套 schema 互不包含」**
- [x] **Step 2: 实现模型、仓库和身份比较**

两个容器的 `cloudKitDatabase` 都传 `.none`。

### Task 3: 双端壳

**Files:**

- Create: `PhotoMind.xcodeproj`
- Create: `PhotoMind.xcworkspace`
- Create: `Apps/PhotoMind-iOS/PhotoMindApp.swift`
- Create: `Apps/PhotoMind-macOS/PhotoMindApp.swift`
- Create: `Apps/PhotoMind-macOS/PhotoMind-macOS.entitlements`

- [x] **Step 1: 两个应用都链接上述 package，并显示同一个授权页**
- [ ] **Step 2: 同意 Xcode 许可后分别运行两个 scheme**

期望：授权页写明 Live Photo 会整理，普通视频暂不分析，删除后进入最近删除。

### Task 4: 只读网格（下一刀，尚未写代码）

**Files:**

- Create: `Packages/PhotoLibraryKit/Sources/PhotoLibraryKit/LocalThumbnailRequest.swift`
- Modify: `Packages/PhotoLibraryKit/Sources/PhotoLibraryKit/LibraryAccessView.swift`
- Test: `Packages/PhotoLibraryKit/Tests/PhotoLibraryKitTests/LocalThumbnailRequestTests.swift`

**Interfaces:**

- Consumes: `classify(_:)`，`PerceptualHashPlan.thumbnailLongEdge`
- Produces: `LocalThumbnailRequest.imageOptions`

- [ ] **Step 1: Write the failing test**

```swift
import Testing
@testable import PhotoLibraryKit

@Test func thumbnailRequestStaysOnDevice() {
    let options = LocalThumbnailRequest.imageOptions
    #expect(options.isNetworkAccessAllowed == false)
    #expect(options.deliveryMode == .opportunistic)
    #expect(options.resizeMode == .fast)
    #expect(LocalThumbnailRequest.longestEdge == PerceptualHashPlan.thumbnailLongEdge)
}
```

- [ ] **Step 2: Run test to verify it fails**

Run: `swift test --package-path Packages/PhotoLibraryKit --filter thumbnailRequestStaysOnDevice`

Expected: FAIL，找不到 `LocalThumbnailRequest`

- [ ] **Step 3: Write minimal implementation**

```swift
import Photos

public enum LocalThumbnailRequest {
    public static let longestEdge = PerceptualHashPlan.thumbnailLongEdge

    public static var imageOptions: PHImageRequestOptions {
        let options = PHImageRequestOptions()
        options.isNetworkAccessAllowed = false
        options.deliveryMode = .opportunistic
        options.resizeMode = .fast
        options.isSynchronous = false
        return options
    }

    public static var targetSize: CGSize {
        CGSize(width: longestEdge, height: longestEdge)
    }
}
```

- [ ] **Step 4: Run test to verify it passes**

Run: `swift test --package-path Packages/PhotoLibraryKit --filter thumbnailRequestStaysOnDevice`

Expected: PASS

- [ ] **Step 5: 在网格里使用这个请求**

枚举 `PHAsset` 时先做 `MediaFacts(asset:)` 和 `classify`。`.skip` 进「暂不支持」列表，`.analyze` 进网格。Live Photo 的 `kind == .livePhoto` 显示角标。截图的 `lane == .screenshots` 可以被筛出。网格不调用删除 API。
