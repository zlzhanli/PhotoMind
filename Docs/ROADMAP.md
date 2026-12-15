# PhotoMind 开发计划

日期：2026-12-15。阶段 0 至阶段 5 已实现主要业务代码和 iPhone、iPad、Mac 审核页面。近端收尾设计与实现计划见 `Docs/superpowers/specs/2026-12-14-near-term-wrapup-design.md` 与 `Docs/superpowers/plans/2026-12-14-near-term-wrapup.md`：阶段 4「在照片 App 中打开」按「仅启动 App、不 deep link 单张」交付；阶段 6 按「同步子集」而非整库 CloudKit 交付。R1 审核体验已改：空状态「开始整理」、单组工作台、短标签与理由、点图放大、设置页相纸换皮；App 图标另定。审核删除行为、照片库权限和真实照片数据仍需在模拟器或设备上试用（清单：`Docs/superpowers/plans/2026-12-14-device-verification-checklist.md`）。

本轮已实现质量分流与媒体扩面：静图、Live Photo、RAW、动图及连拍帧进入本地静图分析；连拍优选只用系统 `burstIdentifier` 分组。白底文字页 / 文档进入独立「文档整理」队列，不参加近重复分组；分流以纸面亮度与 OCR 证据为准，Vision 弱标签与人脸/夜景不得单独推进文档队列（见 `Docs/DECISIONS.md`）。macOS 可通过 security-scoped bookmark 扫描本地文件夹，图片就地分析，视频供预览和手动整理，确认后移入系统废纸篓。文件夹素材不导入 Photos，也不进入 CloudKit。个人开发账号下 `isCloudKitSyncEnabled = false`，不启用 iCloud 同步容器签名。

此前视觉分析使用经典指标筛选相似候选，再对暧昧对运行本机 Feature Print 复核，并对 close-call 人物近照尝试眼部信号破平局。面部信号保存在设备本地容器。完整 Xcode scheme 构建仍需在正常 Xcode 环境复核。

分析入口收敛到底片、确认、相册三栏，扫描、结果摘要和拍摄质量审核统一放在底片。

打开工程前，先在本机同意 Xcode 许可：`sudo xcodebuild -license`。然后打开 `PhotoMind.xcworkspace`。

## 阶段 0：框架（已完成）

仓库里现在有：

- `PhotoMind.xcworkspace`，包含 iOS 和 macOS 两个应用。
- `Packages/PhotoLibraryKit`：媒体分类、哈希策略、组内保留建议、授权说明、授权页。
- `Packages/PhotoDataKit`：建议与决定分离的模型、两个数据库容器、身份比较。

完成标准：

- 静图、Live Photo、RAW、动图和连拍帧可分析；普通视频仍只支持手动加入确认清单。
- 精确哈希计划不允许联网，并且不把 Live Photo 配对视频算进哈希。
- 替换建议之后，用户决定还在。
- 人脸模型只出现在设备本地容器。

验证命令（同意 Xcode 许可之后）：

```bash
swift test --package-path Packages/PhotoLibraryKit
swift test --package-path Packages/PhotoDataKit
```

再用 Xcode 分别运行 PhotoMind-iOS 和 PhotoMind-macOS，确认授权页能出现，并说明 Live Photo 会整理、普通视频暂不分析。

## 阶段 1：只读网格

目标：授权之后能看到照片，还不能删除。

改这些位置：

- 在 `PhotoLibraryKit` 增加缩略图请求。请求必须带 `isNetworkAccessAllowed = false`。取不到本地图时显示占位，不能触发 iCloud 下载。
- 增加资源枚举。每张资源先变成 `MediaFacts`，再调用已有的 `classify`。
- iOS 和 macOS 共用一个网格状态模型：可分析照片进网格，Live Photo 显示角标，截图可以筛出来，暂不支持的资源单独列表并写出 `SkipReason.title`。
- 网格单元显示拍摄日期和像素尺寸。点开一张时能播放 Live Photo 的静图；配对视频能本地播放就播放，不能本地播放就只显示静图。

完成标准：有限照片权限下只出现已授权资源。飞行模式下滚动网格不会开始下载原图。一张 Live Photo 在两端都显示角标。一张普通视频出现在「暂不支持」里，不出现在清理候选里。

## 阶段 2：索引和精确重复

目标：对已经在本地的静图计算 SHA-256，并把它写成建议，而不是决定。

- `AnalysisVersion` 使用整数。第一版精确重复的版本号定成 1。
- 按 `exactHashPlan` 选择 `PHAssetResourceType.photo` 或 `.fullSizePhoto`。渲染图不存在时，这张照片进入延迟队列，禁止改哈希原始图。
- Live Photo 再读取 `.pairedVideo` 的本地字节数，只写入体积估计。字节数未知就记未知，界面不能把未知显示成 0。
- 扫描以固定批次提交，每批写 `ScanTaskRecord.cursor`。进程杀掉之后从 cursor 继续。
- 相同指纹的照片写入 `DuplicateGroupRecord`。组的 `memberFingerprint` 用排序后的资源标识计算，避免下次扫描换成一个新组就丢掉上下文。
- 调用 `MetadataRepository.replaceSuggestions` 写「精确重复」建议。已有决定必须原样保留。

实现状态：已提供扫描入口、精确重复组浏览、分批游标与延迟资源记录。包级 macOS 和 iOS Simulator 构建通过。仍需在模拟器或有授权的照片库验证资源读取和扫描恢复。

构建验证：PhotoMind-iOS 的 iOS Simulator 构建和 PhotoMind-macOS 构建通过。仍需实际运行验证资源读取和扫描恢复。

完成标准：把同一张静图复制两份进照片库后，它们出现在同一组。编辑过的副本不要和未编辑原图合成精确重复。中断扫描再打开，已完成的照片不会重算。

## 阶段 3：近似、清晰度和曝光

目标：在精确重复之外给出可解释的清理建议。

- 感知哈希使用长边 256 的本地缩略图，先分桶再比较，禁止全库两两比较。
- 清晰度用拉普拉斯方差，并同时记录边缘密度。输出等级和一句话原因，不把天空、夜景直接判成废片。
- 曝光读取亮度直方图，只标记明显过曝或欠曝。
- 截图写入截图组，不塞进模糊组。
- 排序只用清晰度、曝光、像素、是否编辑、是否系统收藏。不计算美学分。

实现状态：本地 256 像素分析包含 dHash/pHash、同 lane 30 秒候选窗、RGB 均色门控、分块清晰度、曝光裁切、对比度和归一化分辨率评分。截图与普通照片分开写建议。二期对限定灰区调用 Feature Print，检测塌缩后保留一期分组，并对接近质量的人物近照使用眼部与脸区清晰度信号。读取缩略图禁止网络访问，分析只写建议和分组，不改用户决定。

验证状态：iOS Simulator 和 macOS 应用构建通过。照片库中的分组准确度、质量阈值和断网行为仍需在有照片权限的环境试用后校准。

完成标准：一组连拍以外的相似静图能成组。原因文案能指出「更清晰」或「明显过曝」，而不是一个无法解释的总分。

## 阶段 4：审核和安全删除

实现状态：已加入重复组审核、按设备尺寸适配的底片页面、受保护照片过滤、普通视频手动加入、确认清单及 PhotoKit 逐项删除。删除成功后记录 `.deleted`，并区分照片删除失败与删除记录保存失败。近端收尾计划交付「在照片 App 中查看」：仅启动系统照片应用，不使用带资产参数的 deep link；文案不承诺跳到单张。

目标：第一次真正删除一张照片。

- 用已有的 `planGroupReview` 决定组内推荐保留的一张，以及可以进入删除建议的其余照片。
- 审核页支持并排、放大、在照片 App 中查看（仅启动）。Mac 快捷键：保留、跳过、下一张。
- 确认页列出张数、缩略图和体积。体积使用 `StorageEstimate`：有未知字节时明确说「大小未知」，不把它显示成 0 字节。
- 确认文案使用 `DeletionCopy.recentlyDeleted`。
- 逐张调用 PhotoKit 删除。失败的保持原决定，成功的记成已删除。
- 普通视频仍然不分析，但可以手动放进这次确认。连拍优选与 RAW/动图可进入分析；文档进文档整理，不进拍摄质量。

完成标准：受保护的照片不会出现在默认删除列表里。确认前不调用删除接口。删掉一张 Live Photo 时，静图和配对视频作为同一个资源进入最近删除。

## 阶段 5：收藏和标签

实现状态：已加入独立 PhotoMind 收藏决定、标签创建/关联/删除，以及仅清理分析和系统建议并保留用户决定与标签的设置入口。系统照片收藏不会被回写。

- 收藏写入 `ReviewIntent.favorite`，默认不回写照片 App 的系统收藏。
- 标签只表示用户标签。删除标签时删掉关联，不删照片。
- 设置里可以只清空分析和建议，保留决定、收藏和标签。

## 阶段 6：元数据同步验证

不作为阶段 4 能使用的前提。实现计划：`Docs/superpowers/plans/2026-12-14-near-term-wrapup.md`。

实现状态：已加入独立 sync 容器和决定、标签关联、组审核记录的双写，以及按身份比较的启动 reconciliation 与待确认队列。metadata 与 deviceLocal 继续使用 `cloudKitDatabase: .none`。默认 `PhotoStores.isCloudKitSyncEnabled = false`（个人 Team 无法挂 iCloud）；打开开关并配置付费 Team 容器后，才走 `.private("iCloud.com.photomind")`。CloudKit 容器签名、双设备同步和真机交互仍需按验证清单手动完成。

- 本机 UI 仍按 `assetID` 读写决定与标签；写入时双写 `Synced*`（同步启用时）。
- 启动后用 `compareIdentity` 映射到本机资产；`uncertain` 或多候选时进入确认队列，禁止静默合并。
- 不同步原图、缩略图、人脸特征、文件夹 bookmark。

## 以后单独开计划

- 地点和旅行。做之前先写明地理编码会把坐标发给 Apple。
- 人物。人脸数据留在设备本地容器。默认宁拆不并。
- 普通视频画质分析、审美模型、小组件和壁纸相册。
