# Agent Note: iOS Now Playing 诊断日志

Status: implemented

## Problem

iOS 锁屏时音频持续播放但系统 Now Playing 卡片缺失；Dart 侧媒体项重发已由用户实机验证无效。需要在真实 iPhone 上捕获 Flutter 状态、原生媒体中心内容和音频会话快照，而无需依赖 Mac Console。

## Decision

只为 iOS 记录 JSONL 诊断事件：Flutter 媒体字段以存在性布尔值表示，播放状态和进度仅在有意义的状态变化时记录；原生 Swift MethodChannel 只读 `MPNowPlayingInfoCenter`、远程命令启用位和 `AVAudioSession` 类别、模式、路由等快照。采集保持异步，不改变媒体中心或音频会话行为；后续诊断事件可记录固定错误分类、播放队列索引与引擎换源阶段。序列化层使用字段白名单排除曲名、艺人名、URL、Cookie、Authorization 和原始错误文本。日志写在 `Application Support/diagnostics/ios-now-playing.log`，达到 512 KiB 上限时按行移除较早的记录，通过 iOS 系统分享面板由用户主动保存。

## Verification

`git diff --check` 通过。诊断测试覆盖字段白名单和 UTC 时间戳，尚未运行；本地权限限制阻止了使用临时 Flutter SDK 进行分析和测试。真机验证步骤：开始播放，锁屏复现，再解锁并在应用设置导出日志。

## Alternatives considered

- 直接写系统 `MPNowPlayingInfoCenter`：会改变正在诊断的行为，并可能与 `audio_service` 的状态及清理竞争；因此快照保持只读。
- 开启整个 Documents 目录文件共享：会扩大其他本地数据的暴露面；因此用系统文件导出面板复制日志。
- 每次位置变化请求原生快照：会产生大量 I/O 和 MethodChannel 调用；因此只对媒体项、播放状态和生命周期边界采样。

## Consequences

- 导出的日志可判断 Dart 是否发布了媒体项、原生媒体中心是否已收到字段，以及后台切换时音频会话实际配置。
- 日志不自动上传，只有用户主动导出和分享时离开设备。应用内只保存有限大小的脱敏字段。
- 后台换歌状态边界和 `audio_session` 错误分类见 [iOS 后台换歌保持音频会话](2026-12-04-ios-background-track-transition.md)。
- 文件导出行为和 iOS 原生快照尚需 macOS 构建与真机验证；Linux 环境不能验证 Swift 编译、iOS 安装或系统卡片表现。
- 此诊断补丁用于收集证据，不宣称修复 Now Playing 卡片缺失。
- 首版行为修复背景见 [iOS Now Playing 首版修复](2026-11-30-ios-now-playing.md)。