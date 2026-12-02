import 'dart:convert';

import 'package:bilimusic/feature/player/logic/media_session/ios_media_diagnostics.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('diagnostic event serializes with strict allowlisted fields', () {
    final Map<String, dynamic> event =
        jsonDecode(
              IosMediaDiagnostics.encodeEvent(
                'test_event',
                <String, Object?>{
                  'playing': true,
                  'position_ms': 1250,
                  'title': 'private title',
                  'cookie': 'private cookie',
                  'failure_reason': 'private error text',
                },
                timestamp: DateTime.parse('2026-12-01T10:00:00+08:00'),
              ),
            )
            as Map<String, dynamic>;

    expect(event, <String, Object?>{
      'time': '2026-12-01T02:00:00.000Z',
      'event': 'test_event',
      'playing': true,
      'position_ms': 1250,
    });
  });

  test('diagnostic event filters nested notification data', () {
    final Map<String, dynamic> event =
        jsonDecode(
              IosMediaDiagnostics.encodeEvent('native_snapshot', <String, Object?>{
                'type': 'pause',
                'notification_counts': <String, Object?>{
                  'audio_interruption': 2,
                  'private_value': 99,
                  'audio_route_change': 'unexpected string',
                },
                'last_notification_values': <String, Object?>{
                  'interruption_type': 1,
                  'private_value': 123,
                  'route_change_reason': 'unexpected string',
                },
              }),
            )
            as Map<String, dynamic>;

    expect(event['type'], 'pause');
    expect(event['notification_counts'], <String, int>{'audio_interruption': 2});
    expect(event['last_notification_values'], <String, int>{'interruption_type': 1});
  });
}
