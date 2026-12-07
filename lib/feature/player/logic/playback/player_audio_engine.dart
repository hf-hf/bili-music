import 'dart:async';

import 'package:bilimusic/feature/player/logic/media_session/ios_media_diagnostics.dart';
import 'package:bilimusic/feature/player/logic/playback/continuous_source_replacement.dart';
import 'package:flutter/foundation.dart';
import 'package:media_kit/media_kit.dart' as media_kit;

class PlayerAudioEngine {
  PlayerAudioEngine({media_kit.Player? player, bool? useContinuousReplacement})
    : _player = player ?? media_kit.Player(),
      _useContinuousReplacement =
          useContinuousReplacement ??
          (!kIsWeb && defaultTargetPlatform == TargetPlatform.iOS) {
    _subscriptions.addAll(<StreamSubscription<dynamic>>[
      _player.stream.playing.listen((_) => _emitPlayerState()),
      _player.stream.buffering.listen((_) => _emitPlayerState()),
      _player.stream.completed.listen((_) => _emitPlayerState()),
      _player.stream.position.listen((Duration position) {
        if (_awaitingPlaybackProgress &&
            _player.state.playing &&
            position > _playRequestedAt + const Duration(milliseconds: 250)) {
          _awaitingPlaybackProgress = false;
          _playbackProgressTimer?.cancel();
          _recordBoundary('engine_playback_progress_confirmed');
        }
      }),
    ]);
  }

  final media_kit.Player _player;
  final bool _useContinuousReplacement;
  final StreamController<PlayerEngineState> _playerStateController =
      StreamController<PlayerEngineState>.broadcast();
  final List<StreamSubscription<dynamic>> _subscriptions =
      <StreamSubscription<dynamic>>[];
  bool _hasSource = false;
  bool _isOpening = false;
  int _sourceGeneration = 0;
  Completer<void>? _pendingSourceStart;
  bool _awaitingPlaybackProgress = false;
  Duration _playRequestedAt = Duration.zero;
  Timer? _playbackProgressTimer;

  bool get supportsContinuousSourceReplacement => _useContinuousReplacement;

  void _cancelPendingSourceOpen() {
    if (_pendingSourceStart != null) {
      IosMediaDiagnostics.record('engine_source_open_cancelled', <String, Object?>{
        'source_generation': _sourceGeneration,
      });
    }
    _sourceGeneration++;
    _awaitingPlaybackProgress = false;
    _playbackProgressTimer?.cancel();
    final Completer<void>? pending = _pendingSourceStart;
    _pendingSourceStart = null;
    if (pending != null && !pending.isCompleted) pending.complete();
  }

  Future<void> prepareForSourceReplacement() async {
    if (!supportsContinuousSourceReplacement) {
      await stop();
      return;
    }
    _cancelPendingSourceOpen();
    _hasSource = false;
    _isOpening = true;
    await _player.pause();
    _emitPlayerState();
    _recordBoundary('engine_source_replacement_prepared');
  }

  bool get playing => _player.state.playing;
  double get volume => _player.state.volume / 100.0;
  Duration get position => _player.state.position;
  PlayerEngineProcessingState get processingState => _processingState;

  Stream<Duration> get positionStream => _player.stream.position;
  Stream<Duration> get bufferedPositionStream => _player.stream.buffer;
  Stream<Duration?> get durationStream => _player.stream.duration.map(
    (Duration duration) => duration == Duration.zero ? null : duration,
  );
  Stream<PlayerEngineException> get errorStream =>
      _player.stream.error.map((String message) {
        final PlayerEngineException error = PlayerEngineException(message);
        IosMediaDiagnostics.record('engine_error_classified', <String, Object?>{
          'source_generation': _sourceGeneration,
          'error_kind': error.isAudioOutputFailure ? 'audio_output' : 'other',
        });
        return error;
      });
  Stream<double> get volumeStream => _player.stream.volume.map(
    (double volume) => (volume / 100.0).clamp(0.0, 1.0).toDouble(),
  );
  Stream<PlayerEngineState> get playerStateStream =>
      _playerStateController.stream;

  Future<Duration?> setRemoteSource({
    required Uri uri,
    Map<String, String>? headers,
    Duration? initialPosition,
  }) async {
    await _openMedia(
      media_kit.Media(uri.toString(), httpHeaders: headers),
      initialPosition: initialPosition,
      sourceKind: 'remote',
    );
    return _durationOrNull;
  }

  Future<Duration?> setFileSource({
    required String filePath,
    Duration? initialPosition,
  }) async {
    await _openMedia(
      media_kit.Media(Uri.file(filePath).toString()),
      initialPosition: initialPosition,
      sourceKind: 'file',
    );
    return _durationOrNull;
  }

  Future<void> play() async {
    _playbackProgressTimer?.cancel();
    _playRequestedAt = _player.state.position;
    _awaitingPlaybackProgress = true;
    _recordBoundary('engine_play_started');
    try {
      await _player.play();
      _recordBoundary('engine_play_completed');
    } on Object catch (error) {
      _awaitingPlaybackProgress = false;
      _recordBoundary('engine_play_failed');
      rethrow;
    }
    _playbackProgressTimer = Timer(const Duration(seconds: 3), () {
      if (_awaitingPlaybackProgress) {
        _awaitingPlaybackProgress = false;
        IosMediaDiagnostics.record(
          'engine_playback_progress_timeout',
          <String, Object?>{
            'source_generation': _sourceGeneration,
            'playing': _player.state.playing,
            'position_ms': _player.state.position.inMilliseconds,
          },
        );
        unawaited(IosMediaDiagnostics.captureNative('playback_progress_timeout'));
      }
    });
  }

  Future<void> pause() {
    if (_pendingSourceStart != null) {
      _cancelPendingSourceOpen();
      _isOpening = false;
      _hasSource = false;
    } else {
      _awaitingPlaybackProgress = false;
      _playbackProgressTimer?.cancel();
    }
    return _player.pause();
  }

  Future<void> stop() async {
    _playbackProgressTimer?.cancel();
    _cancelPendingSourceOpen();
    _recordBoundary('engine_stop_started');
    await _player.stop();
    _recordBoundary('engine_stop_completed');
    _hasSource = false;
    _isOpening = false;
    _emitPlayerState();
  }

  Future<void> seek(Duration position) {
    return _player.seek(position);
  }

  Future<void> setVolume(double volume) {
    return _player.setVolume(volume.clamp(0.0, 1.0) * 100.0);
  }

  // 依赖 mpv 的 speed 是 player 级属性（换源不重置），故 open 后不重放速率。
  // ponytail: 若某平台实测换源后回到 1.0x，在 _openMedia 里补一次 setRate。
  Future<void> setRate(double rate) {
    return _player.setRate(rate);
  }

  Future<void> dispose() async {
    _playbackProgressTimer?.cancel();
    _cancelPendingSourceOpen();
    for (final StreamSubscription<dynamic> subscription in _subscriptions) {
      await subscription.cancel();
    }
    await _playerStateController.close();
    await _player.dispose();
  }

  Future<void> _openMedia(
    media_kit.Media media, {
    Duration? initialPosition,
    required String sourceKind,
  }) async {
    _cancelPendingSourceOpen();
    final int generation = _sourceGeneration;
    IosMediaDiagnostics.record('engine_source_open_started', <String, Object?>{
      'source_generation': _sourceGeneration,
      'source_kind': sourceKind,
    });
    _hasSource = false;
    _isOpening = true;
    _emitPlayerState();
    try {
      if (_useContinuousReplacement) {
        final Completer<void> started = Completer<void>();
        _pendingSourceStart = started;
        await replaceContinuousSource(
          _player,
          media,
          isCurrent: () => generation == _sourceGeneration,
          record: _recordBoundary,
          sourceStarted: started.future,
          onSourceStarted: () {
            if (!started.isCompleted) started.complete();
          },
        );
        if (generation != _sourceGeneration) return;
        _pendingSourceStart = null;
        _recordBoundary('engine_source_replaced');
      } else {
        await _player.open(media, play: false);
        if (generation != _sourceGeneration) return;
        _recordBoundary('engine_source_open_completed');
      }
      if (generation != _sourceGeneration) return;
      _hasSource = true;
      final Duration? position = initialPosition;
      if (position != null && position > Duration.zero) {
        // 等待音频就绪
        if (_player.state.duration <= Duration.zero) {
          await _player.stream.duration
              .firstWhere((Duration value) => value > Duration.zero)
              .timeout(
                const Duration(seconds: 5),
                onTimeout: () => Duration.zero,
              );
        }
        if (generation != _sourceGeneration) return;
        await _player.seek(position);
      }
    } on Object catch (error) {
      if (generation != _sourceGeneration) return;
      IosMediaDiagnostics.record('engine_source_open_failed', <String, Object?>{
        'source_generation': _sourceGeneration,
        ...IosMediaDiagnostics.errorFields(error),
      });
      rethrow;
    } finally {
      if (generation == _sourceGeneration) {
        _pendingSourceStart = null;
        _isOpening = false;
        _emitPlayerState();
        _recordBoundary('engine_source_open_finished');
      }
    }
  }

  void _recordBoundary(String event) {
    IosMediaDiagnostics.record(event, <String, Object?>{
      'source_generation': _sourceGeneration,
      'playing': _player.state.playing,
      'processing_state': _processingState.name,
      'position_ms': _player.state.position.inMilliseconds,
      'duration_ms': _player.state.duration.inMilliseconds,
      'source_transition': _isOpening,
    });
    unawaited(IosMediaDiagnostics.captureNative(event));
  }

  Duration? get _durationOrNull {
    final Duration duration = _player.state.duration;
    return duration == Duration.zero ? null : duration;
  }

  PlayerEngineProcessingState get _processingState {
    final media_kit.PlayerState state = _player.state;
    if (_isOpening) {
      return PlayerEngineProcessingState.loading;
    }
    if (state.completed) {
      return PlayerEngineProcessingState.completed;
    }
    if (state.buffering) {
      return PlayerEngineProcessingState.buffering;
    }
    if (!_hasSource) {
      return PlayerEngineProcessingState.idle;
    }
    return PlayerEngineProcessingState.ready;
  }

  void _emitPlayerState() {
    if (_playerStateController.isClosed) {
      return;
    }
    _playerStateController.add(
      PlayerEngineState(
        playing: _player.state.playing,
        processingState: _processingState,
      ),
    );
  }
}

class PlayerEngineState {
  const PlayerEngineState({
    required this.playing,
    required this.processingState,
  });

  final bool playing;
  final PlayerEngineProcessingState processingState;
}

class PlayerEngineException implements Exception {
  const PlayerEngineException(this.message, {this.code});

  final String message;
  final Object? code;

  bool get isAudioOutputFailure {
    final String normalized = message.toLowerCase();
    return normalized.contains('audio output') ||
        normalized.contains('audio device') ||
        normalized.contains('audiounit') ||
        normalized.contains('audio unit') ||
        normalized.contains('avaudiosession');
  }

  @override
  String toString() {
    if (code == null) {
      return message;
    }
    return '$message (code: $code)';
  }
}

enum PlayerEngineProcessingState { idle, loading, buffering, ready, completed }

extension PlayerEngineProcessingStateX on PlayerEngineProcessingState {
  bool get isBuffering {
    return this == PlayerEngineProcessingState.loading ||
        this == PlayerEngineProcessingState.buffering;
  }

  bool get isReady {
    return this != PlayerEngineProcessingState.idle &&
        this != PlayerEngineProcessingState.loading;
  }
}
