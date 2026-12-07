import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' show AppLifecycleState;

import 'package:bilimusic/feature/player/domain/player_audio_session_exception.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';

class IosMediaDiagnostics {
  IosMediaDiagnostics._();

  static const String fileName = 'ios-now-playing.log';
  static const int _maxBytes = 512 * 1024;
  static const MethodChannel _channel = MethodChannel(
    'bilimusic/ios_media_diagnostics',
  );
  static Future<File>? _file;
  static Future<void> _writes = Future<void>.value();
  static Timer? _nativeTestSnapshotTimer;
  static bool _nativeTestActive = false;
  static bool _nativeEventHandlerInstalled = false;

  static bool get isSupported => !kIsWeb && Platform.isIOS;

  static const Set<String> _safeFields = <String>{
    'platform_version',
    'app_state',
    'trigger',
    'category',
    'mode',
    'mix_with_others',
    'other_audio_playing',
    'audio_route',
    'has_now_playing_info',
    'system_playback_state',
    'now_playing_info_key_count',
    'has_title',
    'has_artist',
    'has_artwork',
    'has_duration',
    'native_playing',
    'playback_rate',
    'elapsed_seconds',
    'protected_data_available',
    'succeeded',
    'playing',
    'processing_state',
    'position_ms',
    'queue_index',
    'has_media_item',
    'has_play_control',
    'has_pause_control',
    'has_stop_control',
    'has_seek_action',
    'has_skip_next_control',
    'has_skip_previous_control',
    'has_target',
    'has_queue',
    'has_active_item',
    'active_queue_index',
    'queue_length',
    'is_ready',
    'is_loading',
    'is_buffering',
    'is_playing',
    'has_audio_stream',
    'has_art_uri',
    'has_play_command',
    'has_pause_command',
    'has_toggle_command',
    'error_type',
    'error_code',
    'command',
    'volume_percent',
    'notification_count',
    'remote_events_seen',
    'begin',
    'type',
    'player_is_playing',
    'devices_added_count',
    'devices_removed_count',
    'interruption_type',
    'interruption_options',
    'route_change_reason',
    'audio_interruption_count',
    'audio_route_change_count',
    'audio_media_services_reset_count',
    'audio_silence_hint_count',
    'now_playing_change_count',
    'last_interruption_type',
    'last_interruption_options',
    'last_route_change_reason',
    'native_test_active',
    'native_test_player_status',
    'native_test_time_control_status',
    'native_test_time_ms',
    'native_test_duration_ms',
    'native_test_item_ready',
    'native_test_session_category',
    'native_test_session_mode',
    'native_test_audio_route',
    'native_test_now_playing',
    'native_test_playback_rate',
    'native_test_playback_state',
    'native_test_remote_play_enabled',
    'native_test_remote_pause_enabled',
    'native_test_protected_data_available',
    'native_test_error_type',
    'notification_name',
    'media_item_tested',
    'remote_play_command_count',
    'remote_pause_command_count',
    'remote_toggle_command_count',
    'remote_next_command_count',
    'remote_previous_command_count',
    'remote_seek_command_count',
    'position_delta_ms',
    'buffered_position_ms',
    'speed_milli',
    'app_audio_session_active',
    'notification_counts',
    'last_notification_values',
    'generation',
    'retry_count',
    'source_generation',
    'source_kind',
    'error_kind',
    'duration_ms',
    'diagnostic_version',
    'source_transition',
  };
  static const Set<String> _safeMapFields = <String>{
    'notification_counts',
    'last_notification_values',
  };
  static const Set<String> _safeStringFields = <String>{
    'platform_version',
    'app_state',
    'trigger',
    'category',
    'mode',
    'processing_state',
    'command',
    'type',
    'notification_name',
    'native_test_player_status',
    'native_test_time_control_status',
    'native_test_session_category',
    'native_test_session_mode',
    'native_test_playback_state',
    'error_type',
    'audio_route',
    'source_kind',
    'error_kind',
  };
  static const Set<String> _safeNotificationCountKeys = <String>{
    'audio_interruption',
    'audio_route_change',
    'audio_media_services_reset',
    'audio_silence_hint',
    'now_playing_info_changed',
  };
  static const Set<String> _safeNotificationValueKeys = <String>{
    'interruption_type',
    'interruption_options',
    'route_change_reason',
  };

  static Future<File> _openFile() async {
    final Directory support = await getApplicationSupportDirectory();
    final File file = File('${support.path}/diagnostics/$fileName');
    await file.parent.create(recursive: true);
    if (!await file.exists()) {
      await file.create();
    }
    return file;
  }

  static void record(String event, [Map<String, Object?> details = const {}]) {
    if (!isSupported) return;

    final DateTime timestamp = DateTime.now();
    _writes = _writes.then((_) async {
      try {
        final List<int> bytes = utf8.encode(
          '${encodeEvent(event, details, timestamp: timestamp)}\n',
        );
        final File file = await (_file ??= _openFile());
        final int length = await file.length();
        if (length + bytes.length > _maxBytes) {
          final List<int> content = await file.readAsBytes();
          final int midpoint = content.length ~/ 2;
          final int lineStart = content.indexOf(10, midpoint);
          final List<int> retained = lineStart < 0
              ? <int>[]
              : content.sublist(lineStart + 1);
          await file.writeAsBytes(retained, mode: FileMode.write);
        }
        await file.writeAsBytes(bytes, mode: FileMode.append, flush: true);
      } on Object catch (error) {
        _file = null;
        debugPrint('[NowPlayingDiagnostics] 写入失败：${error.runtimeType}');
      }
    });
  }

  @visibleForTesting
  static String encodeEvent(
    String event,
    Map<String, Object?> details, {
    DateTime? timestamp,
  }) => jsonEncode(<String, Object?>{
    'time': (timestamp ?? DateTime.now()).toUtc().toIso8601String(),
    'event': event,
    for (final MapEntry<String, Object?> entry in details.entries)
      if (_safeFields.contains(entry.key) &&
          (entry.value is! String || _safeStringFields.contains(entry.key)) &&
          (entry.value is! Map || _safeMapFields.contains(entry.key)))
        entry.key: entry.value is Map
            ? _safeMapValue(entry.key, entry.value as Map)
            : entry.value,
  });

  static Map<String, int> _safeMapValue(String field, Map value) {
    final Set<String> allowedKeys = switch (field) {
      'notification_counts' => _safeNotificationCountKeys,
      'last_notification_values' => _safeNotificationValueKeys,
      _ => const <String>{},
    };
    return <String, int>{
      for (final MapEntry<Object?, Object?> entry in value.entries)
        if (entry.key is String &&
            allowedKeys.contains(entry.key) &&
            entry.value is int)
          entry.key! as String: entry.value! as int,
    };
  }

  static bool get isNativeNowPlayingTestActive => _nativeTestActive;

  static void installNativeEventHandler() {
    if (!isSupported || _nativeEventHandlerInstalled) return;
    _nativeEventHandlerInstalled = true;
    _channel.setMethodCallHandler((MethodCall call) async {
      if (call.method != 'nativeDiagnosticEvent') return;
      final Map<Object?, Object?>? arguments =
          call.arguments as Map<Object?, Object?>?;
      final Object? event = arguments?['event'];
      final Object? details = arguments?['details'];
      if (event is String && details is Map) {
        record(event, <String, Object?>{
          for (final MapEntry<Object?, Object?> entry in details.entries)
            if (entry.key is String) entry.key! as String: entry.value,
        });
      }
    });
  }

  static Future<void> startNativeNowPlayingTest() async {
    if (!isSupported || _nativeTestActive) return;
    installNativeEventHandler();
    record('native_now_playing_test_requested');
    try {
      await _channel.invokeMethod<void>('startNativeNowPlayingTest');
      _nativeTestActive = true;
      record('native_now_playing_test_started');
      _nativeTestSnapshotTimer?.cancel();
      _nativeTestSnapshotTimer = Timer.periodic(
        const Duration(seconds: 2),
        (_) {
          unawaited(captureNative('native_test_periodic'));
          unawaited(_recordNativeTestPlayerProgress());
        },
      );
      unawaited(_recordNativeTestPlayerProgress());
      unawaited(captureNative('native_test_started'));
    } on Object catch (error) {
      _nativeTestActive = false;
      record('native_now_playing_test_start_failed', errorFields(error));
      rethrow;
    }
  }

  static Future<void> _recordNativeTestPlayerProgress() async {
    try {
      final Map<String, Object?>? snapshot = await _channel
          .invokeMapMethod<String, Object?>('nativeTestPlayerSnapshot')
          .timeout(const Duration(seconds: 2));
      record('native_test_player_progress', snapshot ?? const {});
    } on Object catch (error) {
      record('native_test_player_snapshot_failed', errorFields(error));
    }
  }

  static Future<void> stopNativeNowPlayingTest() async {
    if (!isSupported || !_nativeTestActive) return;
    _nativeTestSnapshotTimer?.cancel();
    _nativeTestSnapshotTimer = null;
    record('native_now_playing_test_stop_requested');
    try {
      await _channel.invokeMethod<void>('stopNativeNowPlayingTest');
      record('native_now_playing_test_stopped');
      unawaited(captureNative('native_test_stopped'));
    } on Object catch (error) {
      record('native_now_playing_test_stop_failed', errorFields(error));
      rethrow;
    } finally {
      _nativeTestActive = false;
    }
  }

  static void recordLifecycle(AppLifecycleState state) {
    if (!isSupported) return;
    record('app_lifecycle', <String, Object?>{'trigger': state.name});
    if (state == AppLifecycleState.inactive ||
        state == AppLifecycleState.paused ||
        state == AppLifecycleState.resumed) {
      unawaited(captureNative('app_${state.name}'));
    }
  }

  static Future<void> captureNative(String trigger) async {
    if (!isSupported) return;

    try {
      final Map<String, Object?>? snapshot = await _channel
          .invokeMapMethod<String, Object?>('snapshot')
          .timeout(const Duration(seconds: 2));
      record('native_snapshot', <String, Object?>{
        'trigger': trigger,
        ...?snapshot,
      });
    } on Object catch (error) {
      record('native_snapshot_failed', <String, Object?>{
        'trigger': trigger,
        ...errorFields(error),
      });
    }
  }

  static Map<String, Object?> errorFields(Object error) => <String, Object?>{
    'error_type': error.runtimeType.toString(),
    if (error is PlatformException && int.tryParse(error.code) != null)
      'error_code': int.parse(error.code),
    if (error is PlayerAudioSessionException && error.code != null)
      'error_code': error.code,
  };

  static Future<String?> export() async {
    if (!isSupported) return null;
    await captureNative('before_export');
    final read = _writes.then((_) async {
      final File file = await (_file ??= _openFile());
      return file.readAsBytes();
    });
    _writes = read.then<void>((_) {}, onError: (Object error, StackTrace _) {
      _file = null;
    });
    final bytes = await read;
    if (bytes.isEmpty) throw const FileSystemException('诊断日志为空');

    final String? path = await _channel.invokeMethod<String>(
      'exportLog',
      <String, Object>{'fileName': fileName, 'bytes': bytes},
    );
    if (path == null) return null;
    return path;
  }
}
