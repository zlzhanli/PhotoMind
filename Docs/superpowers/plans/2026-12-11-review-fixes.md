# PhotoMind 审阅问题修复计划

> **For agentic workers:** 按任务顺序用 TDD 实施。每项先写失败测试，再写最小实现。

**Goal:** 修复审阅中的 Critical/核心 Important 问题，使近似成组、精确哈希、连拍与审核语义正确。

**Architecture:** 将近似分桶抽成 PhotoLibraryKit 纯函数以便测试；MetadataRepository 明确 `exactHash == nil` 保留语义；连拍判定集中到可测辅助函数；审核侧补 sharpness / clearDecision / 保护过滤。

**Tech Stack:** Swift, Swift Testing, PhotoKit, SwiftData

## Global Constraints

- 遵守 Docs/DECISIONS.md：建议/决定分离、禁网分析、连拍整组跳过、组内排序含清晰度
- 不擅自 git commit
- 不引入未证实的 Photos URL scheme

---

## Task 1: 近似重复 LSH 分桶

**Files:**
- Create/modify: `Packages/PhotoLibraryKit/Sources/PhotoLibraryKit/VisualMetrics.swift`（导出纯分组函数）
- Modify: `Packages/PhotoDataKit/Sources/PhotoDataKit/VisualAnalysisIndexer.swift`（调用该函数）
- Test: `Packages/PhotoLibraryKit/Tests/PhotoLibraryKitTests/MediaRulesTests.swift`

- [x] 写失败测试：两枚距离 1–8 的哈希应成组；距离很大且无公共 band 不成组；截图与库照片分 lane
- [x] 实现按 band 单独建桶 + Hamming≤8 + union-find
- [x] 跑 `swift test --package-path Packages/PhotoLibraryKit`

## Task 2: exactHash nil 保留

**Files:**
- Modify: `MetadataRepository.swift` upsertScannedAsset
- Test: `MetadataRulesTests.swift`

- [x] 写失败测试：先写入 exactHash，再 upsert `exactHash: nil` + `hasUserAdjustments: true`，哈希仍在
- [x] 修实现：nil 不改哈希；仅非 nil 时更新（含显式 `""`）
- [x] 跑 PhotoDataKit 测试

## Task 3: 连拍识别

**Files:**
- Modify: `PhotoKitMediaFacts.swift`
- Optionally extract helper in MediaClassification or PhotoKitMediaFacts
- Test: MediaRulesTests 测辅助函数

- [x] 写失败测试：`representsBurst=false` 但 `burstIdentifier` 非空 → isBurst true
- [x] 实现并接到 MediaFacts(asset:)
- [x] 跑测试

## Task 4: sharpness 持久化并传入 planGroupReview

**Files:**
- Modify: `Records.swift`（加 sharpnessScore）
- Modify: VisualAnalysisIndexer / MetadataRepository upsert
- Modify: ReviewCenterView ReviewCandidate 构造
- ReviewTypes / snapshot 若需要

- [x] 测试：有 sharpness 时 keeper 选更清晰者（已有 planGroupReview 测；补 repository 写入/读出）
- [x] 实现字段写入与 UI 传入

## Task 5: clearDecision + 取消收藏语义

**Files:**
- MetadataRepository + ReviewCenterView
- Test: MetadataRulesTests

- [x] 写失败测试：setDecision favorite 后 clearDecision，decision 为 nil
- [x] UI：取消收藏/取消保留调用 clearDecision，不写 ignore

## Task 6: 确认清单保护过滤 + 曝光 assetID

**Files:**
- ReviewCenterView load/confirmDeletion
- VisualAnalysisIndexer exposure draft

- [x] 过滤：非手动视频且有保护的从 selectedIdentifiers 移除
- [x] 曝光草稿用 item.assetID

## Task 7: 全量包测试

```bash
swift test --package-path Packages/PhotoLibraryKit
swift test --package-path Packages/PhotoDataKit
```
