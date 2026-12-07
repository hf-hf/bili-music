import 'dart:async';

import 'package:bilimusic/feature/player/logic/playback/player_audio_engine.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:media_kit/media_kit.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('连续换源使用 loadfile replace 且保留媒体请求头', () async {
    final _NativePlayer native = _NativePlayer();
    final PlayerAudioEngine engine = PlayerAudioEngine(
      player: Player(platformPlayer: native),
      useContinuousReplacement: true,
    );
    addTearDown(engine.dispose);

    await engine.prepareForSourceReplacement();
    await engine.setRemoteSource(
      uri: Uri.parse('https://example.com/audio.m4a'),
      headers: const <String, String>{'Referer': 'https://example.com'},
    );

    expect(native.stopCalls, 0);
    expect(native.openCalls, 0);
    expect(native.properties['gapless-audio'], 'yes');
    expect(native.commands.single, <String>[
      'loadfile', 'https://example.com/audio.m4a', 'replace',
    ]);
    expect(native.current.single.httpHeaders?['Referer'], 'https://example.com');
    expect(native.onLoadHooks, isEmpty);
    expect(engine.processingState, PlayerEngineProcessingState.ready);
    await engine.play();
    expect(native.state.playing, isTrue);
  });

  test('停止会取消等待中的换源，不恢复已取消的音源状态', () async {
    final _NativePlayer native = _NativePlayer()..notifyLoad = false;
    final PlayerAudioEngine engine = PlayerAudioEngine(
      player: Player(platformPlayer: native),
      useContinuousReplacement: true,
    );
    addTearDown(engine.dispose);
    final Future<Duration?> opening = engine.setRemoteSource(
      uri: Uri.parse('https://example.com/audio.m4a'),
    );
    await native.commandStarted.future;
    await engine.stop();
    await opening;
    expect(native.stopCalls, 1);
    expect(native.onLoadHooks, isEmpty);
    expect(engine.processingState, PlayerEngineProcessingState.idle);
  });

  test('其他平台保留 stop 和 open 路径', () async {
    final _NativePlayer native = _NativePlayer();
    final PlayerAudioEngine engine = PlayerAudioEngine(
      player: Player(platformPlayer: native),
      useContinuousReplacement: false,
    );
    addTearDown(engine.dispose);
    await engine.prepareForSourceReplacement();
    await engine.setFileSource(filePath: '/test/audio.m4a');
    expect(native.stopCalls, 1);
    expect(native.openCalls, 1);
    expect(native.commands, isEmpty);
  });
}

class _NativePlayer extends PlatformPlayer implements NativePlayer {
  _NativePlayer() : super(configuration: const PlayerConfiguration());

  @override
  List<Media> current = <Media>[];
  @override
  bool isPlayingStateChangeAllowed = false;
  @override
  bool isBufferingStateChangeAllowed = true;
  @override
  final List<Future<void> Function()> onLoadHooks = <Future<void> Function()>[];

  final Map<String, String> properties = <String, String>{};
  final List<List<String>> commands = <List<String>>[];
  int stopCalls = 0;
  int openCalls = 0;
  bool notifyLoad = true;
  final Completer<void> commandStarted = Completer<void>();

  @override
  Future<void> get waitForPlayerInitialization => Future<void>.value();

  @override
  Future<void> setProperty(
    String property,
    String value, {
    bool waitForInitialization = true,
  }) async {
    properties[property] = value;
  }

  @override
  Future<void> command(
    List<String> command, {
    bool waitForInitialization = true,
  }) async {
    commands.add(command);
    if (!commandStarted.isCompleted) commandStarted.complete();
    if (notifyLoad) {
      state = state.copyWith(buffering: false);
      for (final Future<void> Function() hook in
          List<Future<void> Function()>.of(onLoadHooks)) {
        await hook();
      }
    }
  }

  @override
  Future<void> pause({bool synchronized = true}) async {
    state = state.copyWith(playing: false);
  }

  @override
  Future<void> play({bool synchronized = true}) async {
    state = state.copyWith(playing: true);
  }

  @override
  Future<void> stop({
    bool open = false,
    bool notify = true,
    bool synchronized = true,
  }) async {
    stopCalls++;
  }

  @override
  Future<void> open(
    Playable playable, {
    bool play = true,
    bool synchronized = true,
  }) async {
    openCalls++;
  }

  @override
  Future<void> dispose({bool synchronized = true}) => super.dispose();

  @override
  noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
