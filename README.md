# PhotoMind

iPhone、iPad 和 Mac 上的本地照片清理工具。照片留在照片 App 里，PhotoMind 只保存分析结果和你的决定。

当前已实现只读照片网格、精确与相似照片扫描、质量建议，以及仅针对暧昧候选的本机 Vision 复核和人物近照破平局。iPhone、iPad 与 Mac 使用底片式审核页，可逐组选择保留项、检查删除清单、浏览整卷照片，并管理 PhotoMind 收藏和用户标签。普通视频可手动加入确认，删除按项执行。扫描仅读取设备本地缩略图，分析建议不会自动删除照片。连拍仍暂不分析。规则见 [Docs/DECISIONS.md](Docs/DECISIONS.md)，阶段计划见 [Docs/ROADMAP.md](Docs/ROADMAP.md)。

## 打开

先同意 Xcode 许可：

```bash
sudo xcodebuild -license
```

然后打开 `PhotoMind.xcworkspace`，运行 PhotoMind-iOS 或 PhotoMind-macOS。

包测试：

```bash
swift test --package-path Packages/PhotoLibraryKit
swift test --package-path Packages/PhotoDataKit
```

## 第一版范围

- 静图和 Live Photo 会进入整理。截图单独成组。
- 连拍、RAW、动图和普通视频显示为暂不支持，不会被自动建议删除。
- 删除要再次确认，并进入照片 App 的「最近删除」。照片图库的 iCloud 同步交给照片 App。
- 从相机、大疆、DJI Pocket 或影石拷到 Mac 的文件夹，留到后续版本。
