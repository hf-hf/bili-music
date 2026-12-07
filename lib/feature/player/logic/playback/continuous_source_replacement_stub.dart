import 'package:media_kit/media_kit.dart';

Future<void> replaceContinuousSource(
  Player player,
  Media media, {
  required bool Function() isCurrent,
  required void Function(String) record,
  required void Function() onSourceStarted,
  required Future<void> sourceStarted,
}) => throw UnsupportedError('Continuous source replacement requires libmpv.');
