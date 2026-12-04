import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:linkx_flutter/calls/call_controller.dart';
import 'package:linkx_flutter/im/openim_service.dart';

import 'call_controller_test.dart' show FakeCallMedia;
import 'support/fakes.dart';

Future<void> flush(WidgetTester tester) async {
  for (var index = 0; index < 12; index++) {
    await tester.pump(const Duration(microseconds: 1));
  }
}

void main() {
  for (final outcome in ['accepted', 'status-accepted', 'idle', 'unknown']) {
    testWidgets('invitation timeout $outcome never sends destructive end', (
      tester,
    ) async {
      final fixture = ApiFixture((request) {
        if (request.path.endsWith('/initiate')) {
          return ok({'roomName': 'room-a'});
        }
        if (request.path.endsWith('/signal')) {
          return outcome == 'accepted'
              ? ok({'status': 'in_call', 'roomName': 'room-a'})
              : outcome == 'idle'
              ? ok({'status': 'idle'})
              : reply({}, status: 502);
        }
        if (request.path.endsWith('/status')) {
          return outcome == 'status-accepted'
              ? ok({'status': 'in_call', 'roomName': 'room-a'})
              : reply({}, status: 502);
        }
        return ok();
      });
      fixture.vault.session = session();
      final media = FakeCallMedia();
      final call = CallController(
        api: fixture.api,
        im: OpenImService(fixture.origins, 2)
          ..ready = true
          ..userId = 'user-a',
        media: media,
        requestPermissions: (_) async {},
      );
      unawaited(call.start(userId: 'peer', name: '好友', withVideo: false));
      await flush(tester);
      expect(call.phase, CallPhase.calling);
      await tester.pump(const Duration(seconds: 60));
      await flush(tester);
      expect(
        fixture.adapter.requests.where((r) => r.path.endsWith('/end')),
        isEmpty,
      );
      final signals = fixture.adapter.requests.where(
        (r) => r.path.endsWith('/signal'),
      );
      expect(signals.single.data, {'action': 'no_reply', 'roomName': 'room-a'});
      final accepted = outcome.endsWith('accepted');
      expect(call.phase, accepted ? CallPhase.connected : CallPhase.idle);
      expect(media.closes, accepted ? 0 : greaterThan(0));
      call.dispose();
      await flush(tester);
      await media.controller.close();
    });
  }

  testWidgets(
    'timeout confirmation is single-flight and cannot clear replacement room',
    (tester) async {
      final delayed = Completer<ResponseBody>();
      var initiated = 0;
      final fixture = ApiFixture((request) {
        if (request.path.endsWith('/initiate')) {
          return ok({'roomName': 'room-${++initiated}'});
        }
        if (request.path.endsWith('/signal')) return delayed.future;
        return ok({'status': 'calling', 'roomName': 'room-1'});
      })..vault.session = session();
      final media = FakeCallMedia();
      final call = CallController(
        api: fixture.api,
        im: OpenImService(fixture.origins, 2)
          ..ready = true
          ..userId = 'user-a',
        media: media,
        requestPermissions: (_) async {},
      );
      unawaited(call.start(userId: 'peer', name: '好友', withVideo: false));
      await flush(tester);
      await tester.pump(const Duration(seconds: 60));
      await flush(tester);
      unawaited(call.synchronize());
      await flush(tester);
      expect(
        fixture.adapter.requests.where((r) => r.path.endsWith('/signal')),
        hasLength(1),
      );
      unawaited(call.reset());
      await flush(tester);
      unawaited(call.start(userId: 'peer', name: '新通话', withVideo: false));
      await flush(tester);
      final closes = media.closes;
      delayed.complete(ok({'status': 'idle'}));
      await flush(tester);
      expect(call.room, 'room-2');
      expect(call.phase, CallPhase.calling);
      expect(media.closes, closes);
      call.dispose();
      await flush(tester);
      await media.controller.close();
    },
  );

  testWidgets(
    'accepted status wins over an older pending timeout confirmation',
    (tester) async {
      final delayed = Completer<ResponseBody>();
      final fixture = ApiFixture((request) {
        if (request.path.endsWith('/initiate')) {
          return ok({'roomName': 'room-a'});
        }
        if (request.path.endsWith('/signal')) return delayed.future;
        return ok({'status': 'in_call', 'roomName': 'room-a'});
      })..vault.session = session();
      final media = FakeCallMedia();
      final call = CallController(
        api: fixture.api,
        im: OpenImService(fixture.origins, 2)
          ..ready = true
          ..userId = 'user-a',
        media: media,
        requestPermissions: (_) async {},
      );
      unawaited(call.start(userId: 'peer', name: '好友', withVideo: false));
      await flush(tester);
      await tester.pump(const Duration(seconds: 60));
      await flush(tester);
      expect(
        fixture.adapter.requests.where((r) => r.path.endsWith('/signal')),
        hasLength(1),
      );
      unawaited(call.synchronize());
      await flush(tester);
      expect(call.phase, CallPhase.connected);
      delayed.complete(ok({'status': 'idle'}));
      await flush(tester);
      expect(call.phase, CallPhase.connected);
      expect(media.closes, 0);
      expect(
        fixture.adapter.requests.where((r) => r.path.endsWith('/end')),
        isEmpty,
      );
      call.dispose();
      await flush(tester);
      await media.controller.close();
    },
  );

  testWidgets(
    'timeout failure after account replacement cannot query as the new user',
    (tester) async {
      final delayed = Completer<ResponseBody>();
      final fixture = ApiFixture((request) {
        if (request.path.endsWith('/initiate')) {
          return ok({'roomName': 'room-a'});
        }
        if (request.path.endsWith('/signal')) return delayed.future;
        return ok({'status': 'in_call', 'roomName': 'other-room'});
      })..vault.session = session();
      final media = FakeCallMedia();
      final call = CallController(
        api: fixture.api,
        im: OpenImService(fixture.origins, 2)
          ..ready = true
          ..userId = 'user-a',
        media: media,
        requestPermissions: (_) async {},
      );
      unawaited(call.start(userId: 'peer', name: '好友', withVideo: false));
      await flush(tester);
      await tester.pump(const Duration(seconds: 60));
      await flush(tester);
      expect(
        fixture.adapter.requests.where((r) => r.path.endsWith('/signal')),
        hasLength(1),
      );
      // clear invalidates identity synchronously; do not run app cleanup yet.
      unawaited(fixture.vault.clear());
      fixture.vault.session = session(user: 'other-user');
      delayed.complete(reply({}, status: 502));
      await flush(tester);
      expect(
        fixture.adapter.requests.where(
          (r) => r.path.endsWith('/status') || r.path.endsWith('/end'),
        ),
        isEmpty,
      );
      call.dispose();
      await flush(tester);
      await media.controller.close();
    },
  );
}
