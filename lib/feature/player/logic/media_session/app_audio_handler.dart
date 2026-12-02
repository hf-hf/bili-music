import 'dart:async';

import 'package:audio_service/audio_service.dart';
import 'package:bilimusic/feature/player/logic/media_session/ios_media_diagnostics.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

final Provider<AppAudioHandler> appAudioHandlerProvider =
    Provider<AppAudioHandler>((Ref ref) {
      return PlayerAudioService.handler;
    });

abstract interface class PlayerCommandTarget {
  Future<void> play();
  Future<void> pause();
  Future<void> stop();
  Future<void> seek(Duration position);
  Future<void> skipToNext();
  Future<void> skipToPrevious();
}

class PlayerAudioService {
  PlayerAudioService._();

  static AppAudioHandler? _handler;

  static AppAudioHandler get handler {
    final AppAudioHandler? handler = _handler;
    if (handler == null) {
      throw StateError('PlayerAudioService has not been initialized.');
    }
    return handler;
  }

  static Future<void> initialize() async {
    if (_handler != null) {
      return;
    }

    if (IosMediaDiagnostics.isSupported) {
      AudioService.asyncError.listen((Object error) {
        IosMediaDiagnostics.record(
          'audio_service_platform_error',
          IosMediaDiagnostics.errorFields(error),
        );
      });
      IosMediaDiagnostics.record('diagnostics_started');
    }
    final AudioHandler audioHandler = await AudioService.init(
      builder: AppAudioHandler.new,
      config: const AudioServiceConfig(
        androidNotificationChannelId: 'com.example.bilimusic.channel.audio',
        androidNotificationChannelName: 'Bilimusic Playback',
        androidNotificationOngoing: true,
      ),
    );

    _handler = audioHandler as AppAudioHandler;
    unawaited(IosMediaDiagnostics.captureNative('audio_service_initialized'));
  }
}

class AppAudioHandler extends BaseAudioHandler with QueueHandler, SeekHandler {
  PlayerCommandTarget? _target;
  Timer? _nativeSnapshotTimer;
  int _remoteEventsSeen = 0;

  void attachTarget(PlayerCommandTarget target) {
    _target = target;
  }

  void detachTarget(PlayerCommandTarget target) {
    if (identical(_target, target)) {
      _target = null;
    }
  }

  @override
  Future<void> updateQueue(List<MediaItem> queue) async {
    this.queue.add(List<MediaItem>.unmodifiable(queue));
  }

  void updateCurrentMediaItem(MediaItem? item) {
    mediaItem.add(item);
    if (!IosMediaDiagnostics.isSupported) return;

    IosMediaDiagnostics.record('media_item_updated', <String, Object?>{
      'has_media_item': item != null,
      'has_title': item?.title.isNotEmpty ?? false,
      'has_artist': item?.artist?.isNotEmpty ?? false,
      'has_artwork': item?.artUri != null,
      'has_duration': item?.duration != null,
    });
    _scheduleNativeSnapshot('media_item_updated');
  }

  void updatePlaybackSnapshot({
    required bool isPlaying,
    required bool isBuffering,
    required bool hasPrevious,
    required bool hasNext,
    required Duration position,
    required Duration bufferedPosition,
    required int? queueIndex,
    required double speed,
    required AudioProcessingState processingState,
  }) {
    final PlaybackState? previousState = playbackState.value;
    final MediaItem? currentItem = mediaItem.value;
    if (isPlaying && previousState?.playing != true && currentItem != null) {
      mediaItem.add(currentItem);
      IosMediaDiagnostics.record('media_item_republished');
    }

    final List<MediaControl> controls = <MediaControl>[
      if (hasPrevious) MediaControl.skipToPrevious,
      isPlaying ? MediaControl.pause : MediaControl.play,
      if (hasNext) MediaControl.skipToNext,
      MediaControl.stop,
    ];

    final bool shouldRecord =
        IosMediaDiagnostics.isSupported &&
        (previousState == null ||
            previousState.playing != isPlaying ||
            previousState.processingState != processingState ||
            previousState.queueIndex != queueIndex);
    playbackState.add(
      PlaybackState(
        controls: controls,
        systemActions: const <MediaAction>{
          MediaAction.seek,
          MediaAction.seekForward,
          MediaAction.seekBackward,
          MediaAction.play,
          MediaAction.pause,
          MediaAction.stop,
          MediaAction.skipToNext,
          MediaAction.skipToPrevious,
        },
        androidCompactActionIndices: _compactActionIndices(controls),
        processingState: processingState,
        playing: isPlaying,
        updatePosition: position,
        bufferedPosition: bufferedPosition,
        speed: speed,
        queueIndex: queueIndex,
      ),
    );
    if (shouldRecord) {
      IosMediaDiagnostics.record('playback_state_published', <String, Object?>{
        'playing': isPlaying,
        'processing_state': processingState.name,
        'position_ms': position.inMilliseconds,
        'buffered_position_ms': bufferedPosition.inMilliseconds,
        'position_delta_ms': previousState == null
            ? 0
            : (position - previousState.updatePosition).inMilliseconds,
        'queue_index': queueIndex,
        'has_media_item': currentItem != null,
        'has_duration': currentItem?.duration != null,
        'has_artwork': currentItem?.artUri != null,
        'speed_milli': (speed * 1000).round(),
        'has_play_control': controls.any(
          (control) => control.action == MediaAction.play,
        ),
        'has_pause_control': controls.any(
          (control) => control.action == MediaAction.pause,
        ),
        'has_stop_control': controls.any(
          (control) => control.action == MediaAction.stop,
        ),
        'has_seek_action': true,
        'has_skip_next_control': hasNext,
        'has_skip_previous_control': hasPrevious,
      });
      _scheduleNativeSnapshot('playback_state_changed');
    }
  }

  void _scheduleNativeSnapshot(String trigger) {
    _nativeSnapshotTimer?.cancel();
    _nativeSnapshotTimer = Timer(const Duration(milliseconds: 300), () {
      unawaited(IosMediaDiagnostics.captureNative(trigger));
    });
  }

  List<int> _compactActionIndices(List<MediaControl> controls) {
    final List<int> indices = <int>[];
    for (int index = 0; index < controls.length; index++) {
      final MediaAction action = controls[index].action;
      if (action == MediaAction.skipToPrevious ||
          action == MediaAction.play ||
          action == MediaAction.pause ||
          action == MediaAction.skipToNext) {
        indices.add(index);
      }
    }
    return indices.take(3).toList(growable: false);
  }

  @override
  Future<void> play() => _runCommand('play', (target) => target.play());

  @override
  Future<void> pause() => _runCommand('pause', (target) => target.pause());

  @override
  Future<void> stop() => _runCommand('stop', (target) => target.stop());

  @override
  Future<void> seek(Duration position) =>
      _runCommand('seek', (target) => target.seek(position));

  @override
  Future<void> skipToNext() =>
      _runCommand('next', (target) => target.skipToNext());

  @override
  Future<void> skipToPrevious() =>
      _runCommand('previous', (target) => target.skipToPrevious());

  Future<void> _runCommand(
    String command,
    Future<void> Function(PlayerCommandTarget) run,
  ) async {
    final PlayerCommandTarget? target = _target;
    _remoteEventsSeen++;
    IosMediaDiagnostics.record('remote_command_received', <String, Object?>{
      'command': command,
      'has_target': target != null,
      'remote_events_seen': _remoteEventsSeen,
    });
    if (target == null) return;

    try {
      await run(target);
      IosMediaDiagnostics.record('remote_command_completed', <String, Object?>{
        'command': command,
      });
    } on Object catch (error) {
      IosMediaDiagnostics.record('remote_command_failed', <String, Object?>{
        'command': command,
        ...IosMediaDiagnostics.errorFields(error),
      });
      rethrow;
    }
  }
}

AudioProcessingState mapAudioProcessingState(String processingStateName) {
  return switch (processingStateName) {
    'idle' => AudioProcessingState.idle,
    'loading' => AudioProcessingState.loading,
    'buffering' => AudioProcessingState.buffering,
    'ready' => AudioProcessingState.ready,
    'completed' => AudioProcessingState.completed,
    _ => AudioProcessingState.idle,
  };
}
