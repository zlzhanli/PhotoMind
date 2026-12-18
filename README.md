# PhotoMind

iPhone、iPad 和 Mac 上的本地照片清理工具。照片留在照片 App 里，PhotoMind 只保存分析结果和你的决定。

当前已实现只读照片网格、精确与相似照片扫描、质量建议、文档整理分流，以及仅针对暧昧候选的本机 Vision 复核和人物近照破平局。iPhone、iPad 与 Mac 使用底片式审核页（底片 / 确认 / 相册），可逐组选择保留项、检查删除清单、浏览整卷照片，并管理 PhotoMind 收藏和用户标签。静图、Live Photo、RAW、动图和连拍帧进入本地分析；普通视频可手动加入确认，删除按项执行。macOS 还可扫描本地文件夹（不导入 Photos）。扫描仅读取设备本地缩略图，分析建议不会自动删除照片。规则见 [Docs/DECISIONS.md](Docs/DECISIONS.md)，阶段计划见 [Docs/ROADMAP.md](Docs/ROADMAP.md)。

## macOS 下载（临时未公证）

可直接下载 [PhotoMind-macOS-unsigned.dmg](https://github.com/zlzhanli/PhotoMind/releases/latest/download/PhotoMind-macOS-unsigned.dmg)（macOS 14+，通用二进制）。

未做 Apple 公证，第一次打开请：把 `PhotoMind.app` 拖到「应用程序」→ **按住 Control 点击** App →「打开」→ 再确认「打开」。若仍被拦，到「系统设置 → 隐私与安全性」点「仍要打开」。

## 从源码打开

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

## 当前范围

- 静图、Live Photo、RAW、动图与连拍帧会进入整理；截图单独成组；白底文字页 / 文档进独立「文档整理」队列。
- 普通视频与音频只展示，不自动分析或建议删除；可手动加入确认清单。
- 删除要再次确认：Photos 资源进入「最近删除」，文件夹资源进入系统废纸篓。照片图库的 iCloud 同步交给照片 App。
- macOS 可通过本地文件夹扫描整理拷贝过来的素材；文件夹素材不导入 Photos，也不进入 CloudKit。
- 个人开发账号默认关闭 CloudKit 应用同步；付费 Team 配好容器后再开启。
