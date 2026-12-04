import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import '../integration_test/file_upload_probe_test.dart' as probe;

void main() {
  final origin = Uri.parse('https://test.linkx.buzz');
  final terminal = <String, Object>{
    'stage': 'sdkSend',
    'outcome': 'failure',
    'category': 'timeout',
  };
  PlatformException native(String text) =>
      PlatformException(code: '10005', message: text);
  const initTimeout =
      'Post "https://test.linkx.buzz/object/initiate_multipart_upload": '
      'context deadline exceeded (Client.Timeout exceeded while awaiting headers)';

  bool allowed(
    Object error, {
    Map<String, Object>? failure,
    bool sending = false,
  }) => probe.isTerminalUploadFailureForOfflineProbe(
    error: error,
    failure: failure ?? terminal,
    sending: sending,
    apiOrigin: origin,
  );

  test(
    'terminal native pre-send timeout may enter strict offline retry gate',
    () {
      expect(allowed(native(initTimeout)), isTrue);
    },
  );

  test('Dart watchdog never authorizes native work to be resent', () {
    expect(allowed(TimeoutException(initTimeout)), isFalse);
    expect(allowed(native(initTimeout), sending: true), isFalse);
  });

  test('missing terminal facts and ACK timeout remain unknown', () {
    expect(allowed(native(initTimeout), failure: {}), isFalse);
    expect(
      allowed(
        native(initTimeout),
        failure: {'stage': 'acknowledge', 'outcome': 'failure'},
      ),
      isFalse,
    );
    expect(
      allowed(
        native(
          'Post "https://test.linkx.buzz/msg/send_msg": context deadline exceeded',
        ),
      ),
      isFalse,
    );
  });

  test('foreign route, response bodies and generic timeout cannot pass', () {
    for (final text in [
      initTimeout.replaceFirst('test.linkx.buzz', 'untrusted.example'),
      'response body: $initTimeout',
      'network timeout',
      '{"error":"$initTimeout"}',
    ]) {
      expect(allowed(native(text)), isFalse);
    }
  });
}
