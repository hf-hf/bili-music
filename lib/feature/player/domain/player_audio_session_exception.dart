class PlayerAudioSessionException implements Exception {
  const PlayerAudioSessionException({this.code});

  final int? code;

  @override
  String toString() => '无法激活音频会话，请返回应用后重试播放。';
}
