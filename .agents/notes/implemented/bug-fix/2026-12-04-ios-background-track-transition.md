# Agent Note: iOS 后台换歌保持音频会话

Status: implemented

## Problem

iOS 15.4.1 锁屏播放时，自动下一首会先推进队列，随后 AVAudioSession 激活报错 `560557684` (`CannotInterruptOthers`) 并出现 mpv 引擎错误。日志 `/logs/ios-now-playing(5).log` 显示 98 次会话激活失败及多次连续跳曲。iOS 版本锁定的 media_kit/libmpv 在 `open()` 前先 stop；mpv AudioUnit 输出销毁时会停用 AVAudioSession，后台再激活不可混音会话会被系统拒绝。相关 Now Playing 单一发布者决策见 [首版修复](2026-11-30-ios-now-playing.md)，日志白名单契约见 [诊断日志](2026-12-01-ios-now-playing-diagnostics.md)，诊断对照约束见 [原生隔离测试](2026-12-02-ios-native-now-playing-test.md)。

## Decision

iOS 音源切换通过 media_kit 原生播放器的 `loadfile <uri> replace` 命令替换当前条目，不先调用 `stop()` 或 `open()`。`gapless-audio=yes` 让 mpv 尽量跨连续音源复用当前 AudioUnit 输出。复用 media_kit 的播放器锁、`onLoadHooks`、当前媒体列表和播放状态流，保持请求头映射及统一播放器所有权。暂停、停止、销毁或新换源会使旧换源 generation 失效；旧请求不得恢复旧状态。其他平台沿用既有 `stop()` + `open()` 路径。

换源时对 `audio_service` 保持 loading 状态，避免底层短暂 idle 使 Dart 插件停止媒体服务。激活失败会转为明确错误，不继续调用播放，也不把会话故障当作当前歌曲不可用而跳曲。混音继续关闭。

## Alternatives considered

- 仅在 iOS 设置 `gapless-audio=yes`：可让 mpv 在相邻连续音频间复用 AudioUnit，但不能阻止 media_kit 的 `open()` 显式执行 stop，所以不单独采用。
- 在 AVAudioSession 错误后等待前台再重试：能避免快速跳曲，但锁屏场景仍无法切换并播放下一首。
- 开启 `mixWithOthers` 或 `audio-stream-silence`：前者会使本项目的 Now Playing 卡片消失；后者不解决 mpv STOP/uninit 路径且官方不推荐用作保活，因此不采用。
- 原生接管 AVAudioSession 生命周期：可以跨 AudioUnit 销毁保留激活状态，但需要维护另一个原生会话所有者，改动和冲突面更大；先验证直接替换路径。

## Consequences

- 换曲避免经过 mpv stop/unload 与 AudioUnit 销毁的窗口，预期让后台非混音会话连续有效；`gapless-audio` 可能沿用首曲输出参数，格式不同的相邻音频可能由 mpv 转换。
- 诊断日志记录队列 generation、源类型、替换命令边界、激活错误码、固定引擎错误分类及播放进度开始推进的确认点，不记录 URL、请求头、曲名或原始错误文本。
- 自动化测试覆盖替换命令、请求头映射、取消、服务状态和激活错误不跳曲。Linux 工作区没有 Flutter/Dart/Xcode，因此当前未能格式化、分析、运行测试或构建 iOS；mpv AudioUnit 是否在真实 iPhone 上跨 `loadfile replace` 保持激活，仍须用户锁屏实测并回传诊断日志。
