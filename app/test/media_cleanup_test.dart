import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:linkx_flutter/calls/tencent_call_media.dart';

void main() {
  test('media cleanup always attempts remaining phases and preserves first failure', () async {
    final phases = <String>[];
    final first = StateError('unpublish');
    final cleanup = releaseMediaResources([
      () {
        phases.add('unpublish');
        throw first;
      },
      () async {
        phases.add('disconnect');
        throw StateError('disconnect');
      },
      () async {
        phases.add('dispose');
      },
      () {
        phases.add('screenService');
      },
      () {
        phases.add('callService');
      },
    ]);
    await expectLater(cleanup, throwsA(same(first)));
    expect(phases, [
      'unpublish',
      'disconnect',
      'dispose',
      'screenService',
      'callService',
    ]);
  });

  test('a stalled release phase cannot skip native service cleanup', () async {
    final stalled = Completer<void>();
    var released = false;
    final cleanup = releaseMediaResources([
      () => stalled.future,
      () {
        released = true;
      },
    ], phaseTimeout: const Duration(milliseconds: 5));
    await expectLater(cleanup, throwsA(isA<TimeoutException>()));
    expect(released, true);
    stalled.complete();
  });
}
