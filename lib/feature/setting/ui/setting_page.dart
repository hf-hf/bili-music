import 'package:bilimusic/common/util/format_util.dart';
import 'package:bilimusic/common/util/platform_util.dart';
import 'package:bilimusic/core/cache/cache_util.dart';
import 'package:bilimusic/core/layout/app_layout.dart';
import 'package:bilimusic/feature/player/logic/media_session/ios_media_diagnostics.dart';
import 'package:bilimusic/feature/player/logic/player_controller.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

class SettingPage extends ConsumerStatefulWidget {
  const SettingPage({super.key});

  @override
  ConsumerState<SettingPage> createState() => _SettingPageState();
}

class _SettingPageState extends ConsumerState<SettingPage> {
  late Future<int> _cacheSizeFuture;
  bool _isExportingDiagnostics = false;
  bool _isStartingNativeTest = false;

  @override
  void initState() {
    super.initState();
    _cacheSizeFuture = CacheUtil.getTotalCacheSizeBytes();
  }

  Future<void> _reloadCacheSize() async {
    setState(() {
      _cacheSizeFuture = CacheUtil.getTotalCacheSizeBytes();
    });
  }

  Future<void> _exportDiagnostics() async {
    if (_isExportingDiagnostics) return;
    setState(() => _isExportingDiagnostics = true);
    try {
      final String? path = await IosMediaDiagnostics.export();
      if (!mounted || path == null) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('诊断日志已导出')));
    } on Exception {
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('导出诊断日志失败，请重试')));
    } finally {
      if (mounted) setState(() => _isExportingDiagnostics = false);
    }
  }

  Future<void> _startNativeNowPlayingTest() async {
    if (_isStartingNativeTest) return;
    setState(() => _isStartingNativeTest = true);
    try {
      IosMediaDiagnostics.record('native_now_playing_test_pause_player');
      await ref.read(playerControllerProvider.notifier).pause();
      await IosMediaDiagnostics.startNativeNowPlayingTest();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('原生播放测试已开始：请检查锁屏和控制中心，再返回此处停止测试'),
          duration: Duration(seconds: 8),
        ),
      );
    } on Object catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('启动原生播放测试失败')),
      );
    } finally {
      if (mounted) setState(() => _isStartingNativeTest = false);
    }
  }

  Future<void> _stopNativeNowPlayingTest() async {
    try {
      await IosMediaDiagnostics.stopNativeNowPlayingTest();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('原生播放测试已停止')),
      );
    } on Object catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('停止原生播放测试失败')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);

    return Scaffold(
      appBar: AppBar(
        title: const Text('设置'),
        automaticallyImplyLeading: AppLayoutScope.of(context) != AppLayout.car,
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
        children: <Widget>[
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.palette_outlined),
            title: const Text('外观设置'),
            subtitle: Text('外观,主题选择', style: theme.textTheme.bodySmall),
            trailing: const Icon(Icons.chevron_right_rounded),
            onTap: () => context.push('/settings/theme'),
          ),
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.multitrack_audio_outlined),
            title: const Text('播放器设置'),
            subtitle: Text('后台播放与音频策略', style: theme.textTheme.bodySmall),
            trailing: const Icon(Icons.chevron_right_rounded),
            onTap: () => context.push('/settings/player'),
          ),
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.import_export_rounded),
            title: const Text('数据导入导出'),
            subtitle: Text('导出或导入收藏与应用设置', style: theme.textTheme.bodySmall),
            trailing: const Icon(Icons.chevron_right_rounded),
            onTap: () => context.push('/settings/app-transfer'),
          ),
          if (PlatformUtil.isDesktop)
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.keyboard_command_key_rounded),
              title: const Text('快捷键设置'),
              subtitle: Text('全局播放控制与窗口显示隐藏', style: theme.textTheme.bodySmall),
              trailing: const Icon(Icons.chevron_right_rounded),
              onTap: () => context.push('/settings/hotkeys'),
            ),
          FutureBuilder<int>(
            future: _cacheSizeFuture,
            builder: (context, snapshot) {
              return ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.pie_chart_outline),
                title: const Text('缓存管理'),
                subtitle: Text(
                  '管理图片、音频、歌词与元信息缓存 · ${formatBytes(snapshot.data ?? 0)}',
                  style: theme.textTheme.bodySmall,
                ),
                trailing: const Icon(Icons.chevron_right_rounded),
                onTap: () async {
                  await context.push('/settings/cache');
                  if (!mounted) {
                    return;
                  }
                  await _reloadCacheSize();
                },
              );
            },
          ),

          if (IosMediaDiagnostics.isSupported) ...<Widget>[
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.play_circle_outline),
              title: const Text('测试 iOS 原生播放卡片'),
              subtitle: const Text(
                '暂停应用播放后启动本地低音量测试，再检查锁屏和控制中心',
              ),
              trailing: IosMediaDiagnostics.isNativeNowPlayingTestActive
                  ? const Icon(Icons.stop_circle_outlined)
                  : _isStartingNativeTest
                  ? const SizedBox(
                      width: 20,
                      height: 20,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : null,
              onTap: _isStartingNativeTest
                  ? null
                  : IosMediaDiagnostics.isNativeNowPlayingTestActive
                  ? _stopNativeNowPlayingTest
                  : _startNativeNowPlayingTest,
            ),
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.bug_report_outlined),
              title: const Text('导出 iOS 播放诊断日志'),
              subtitle: Text(
                '记录播放状态与音频会话，不包含曲名、链接或 Cookie',
                style: theme.textTheme.bodySmall,
              ),
              trailing: _isExportingDiagnostics
                  ? const SizedBox(
                      width: 20,
                      height: 20,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : null,
              onTap: _isExportingDiagnostics ? null : _exportDiagnostics,
            ),
          ],
          const Divider(height: 24),
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.info_outline_rounded),
            title: const Text('关于'),
            subtitle: Text('关于应用', style: theme.textTheme.bodySmall),
            trailing: const Icon(Icons.chevron_right_rounded),
            onTap: () => context.push('/settings/about'),
          ),
        ],
      ),
    );
  }
}
