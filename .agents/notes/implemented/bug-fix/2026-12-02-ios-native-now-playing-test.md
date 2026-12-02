# Agent Note: iOS 原生 AVPlayer Now Playing 隔离测试

Status: implemented

## Problem

iOS 15.4.1 上 `audio_service` 发布的 Now Playing 元数据存在且后台音频持续播放，但用户在锁屏和控制中心都看不到卡片。仅查看当前媒体信息无法判断问题是在 `media_kit`/`audio_service` 链路，还是系统级播放呈现。

## Decision

诊断页提供显式启动／停止的原生 `AVPlayer` Now Playing 隔离测试。测试使用固定的非个人媒体描述和本地生成的 440 Hz 低音量音频，不访问网络；开始前先暂停 Flutter 播放器，原生测试暂时接管音频会话与 Now Playing 信息，停止时释放播放器并尽力恢复测试前保存的媒体信息和会话配置。测试状态、阶段、播放进度、AVPlayer 状态、Now Playing 字段存在性、音频会话、路由和远程命令启用状态进入现有脱敏 JSONL 日志。它不注册新的远程命令 target，避免竞争 `audio_service`。

这个路径只用于区分原生 AVPlayer 与现有 Flutter 播放链路，不改变正式播放后端，也不自动启动。用户需先在 Flutter 播放器暂停时启动测试，等媒体项目 ready 且 AVPlayer 进入 playing 后检查锁屏／控制中心，再返回设置页停止测试。测试音仅本地生成，用户应在可听见声音的环境中确认播放是否正常。

## Alternatives considered

- 继续只读采样现有 `media_kit` 会话：不会干扰播放，但此前多轮日志已证明这些快照无法检验独立原生播放器路径。
- 直接替换正式播放器：会把诊断与产品行为混在一起，增加改动面且无法保持现有播放架构；因此仅增加用户显式操作的临时测试路径。
- 让 `AVPlayer` 注册系统远程命令：可进一步验证控制链路，但会与 `audio_service` 的 command target 竞争；本测试只比较 Now Playing 卡片呈现，不安装远程命令 target。

## Consequences

- 用户可在同一 iPhone、同一 iOS 版本、同一输出路由上测试原生 AVPlayer 是否能显示卡片，从而把可疑范围缩小到播放器集成链路或系统呈现侧。
- 测试会短暂覆盖系统 Now Playing 信息和 AVAudioSession，必须先暂停应用播放器且仅在测试中运行；恢复过程可能受 iOS 音频会话状态影响，因此日志记录恢复成功／失败。
- 测试音频仅本地生成、无网络和用户内容；固定元数据不含个人信息。
- Linux 环境无法构建 Swift 或验证 iOS UI。必须由 GitHub Actions/Xcode 构建并在 iPhone 真机确认启动、卡片显示、停止和日志导出。
- 原始只读诊断契约见 [iOS Now Playing 诊断日志](2026-12-01-ios-now-playing-diagnostics.md)；首版正式播放链路决策见 [iOS Now Playing 首版修复](2026-11-30-ios-now-playing.md)。
