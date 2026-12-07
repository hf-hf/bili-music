import 'dart:async';

import 'package:media_kit/media_kit.dart';

Future<void> replaceContinuousSource(
  Player player,
  Media media, {
  required bool Function() isCurrent,
  required void Function(String) record,
  required void Function() onSourceStarted,
  required Future<void> sourceStarted,
}) async {
  final NativePlayer native = player.platform as NativePlayer;
  await native.waitForPlayerInitialization;
  await NativePlayer.lock.synchronized(() async {
    if (!isCurrent()) return;
    await native.setProperty('gapless-audio', 'yes');
    if (!isCurrent()) return;
    await native.setProperty('pause', 'yes');
    if (!isCurrent()) return;
    native.current = <Media>[media];
    native.isPlayingStateChangeAllowed = false;
    native.isBufferingStateChangeAllowed = true;
    final Playlist playlist = Playlist(<Media>[media]);
    native.state = native.state.copyWith(
      playlist: playlist,
      completed: false,
      playing: false,
      position: Duration.zero,
      duration: Duration.zero,
      buffering: true,
    );
    Future<void> onLoad() async {
      Timer.run(() {
        if (isCurrent()) {
          native.state = native.state.copyWith(completed: false);
          onSourceStarted();
        }
      });
    }
    native.onLoadHooks.add(onLoad);
    try {
      record('engine_source_replace_command_started');
      await native.command(<String>['loadfile', media.uri, 'replace']);
      record('engine_source_replace_command_completed');
      await sourceStarted.timeout(const Duration(seconds: 5));
      if (!isCurrent()) return;
      native.isPlayingStateChangeAllowed = true;
    } finally {
      native.onLoadHooks.remove(onLoad);
    }
  });
}
