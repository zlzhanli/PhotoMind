# PhotoMind 清理闭环设计

日期：2026-12-10。产品决定的中文说明在 `Docs/DECISIONS.md`，阶段计划在 `Docs/ROADMAP.md`。

## 目标

在 iPhone、iPad 和 Mac 上，只靠本机照片库完成一次清理：看见 Live Photo 和静图，找出重复与明显质量问题，由用户确认后删除。

## 架构

共享规则放在两个 Swift Package。应用只负责窗口、授权触发和后续界面。

- `PhotoLibraryKit` 判断一张资源能不能分析、哈希读哪一份字节、一组里留哪张、哪些保护条件挡住自动删除。
- `PhotoDataKit` 把可重算的建议和用户决定分成两套记录，并用两个 `ModelContainer` 把元数据和人脸特征隔开。
- 照片字节不进入数据库。跨设备身份先看云标识，再看内容指纹；不确定就不合并。

## 数据流

1. PhotoKit 资源映射成 `MediaFacts`。
2. `classify` 得到分析或跳过。
3. 扫描只对分析结果、并且只对本地字节生成建议。
4. `MetadataRepository.replaceSuggestions` 替换建议。
5. `setDecision` 单独写入用户意图。
6. 删除只消费未受保护的删除候选，并在用户再次确认后调用 PhotoKit。

## 错误处理

- 本地没有原图：进入延迟队列，不打开网络下载。
- 体积未知：保留未知计数，界面不显示成 0。
- 删除失败：保留原来的决定。
- 身份证据不足：`IdentityComparison.uncertain`。

## 测试

纯规则用包内单元测试覆盖。PhotoKit 映射和界面要在真机或已授权的本机照片库里验证，不把个人照片放进测试夹具。
