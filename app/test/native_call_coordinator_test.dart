import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:linkx_flutter/calls/call_controller.dart';
import 'package:linkx_flutter/calls/native_call_coordinator.dart';
import 'package:linkx_flutter/core/business_api.dart';
import 'package:linkx_flutter/im/openim_service.dart';

import 'call_controller_test.dart' show FakeCallMedia;
import 'support/fakes.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('test/callkit');
  late Json status;
  late List<MethodCall> native;
  setUp(() {
    status = {
      'owner': 'user-a',
      'active': {},
      'controls': {},
      'events': [],
      'audioActive': true,
      'interrupted': false,
    };
    native = [];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          native.add(call);
          if (call.method == 'status') return status;
          if (call.method == 'ack') {
            status['events'] = (status['events'] as List)
                .where((e) => e['id'] != call.arguments['id'])
                .toList();
          }
          return null;
        });
  });
  tearDown(
    () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null),
  );
  Future<(NativeCallCoordinator, CallController, ApiFixture)> setup({
    bool Function()? ready,
    Handler? handler,
  }) async {
    final fixture = ApiFixture(handler ?? (_) => ok({'roomName': 'room-a'}));
    await fixture.vault.save(session());
    final im = OpenImService(fixture.origins, 1)
      ..ready = true
      ..userId = 'user-a';
    final media = FakeCallMedia();
    final calls = CallController(
      api: fixture.api,
      im: im,
      media: media,
      requestPermissions: (_) async {},
    );
    final coordinator = NativeCallCoordinator(
      calls: calls,
      ready: ready ?? () => true,
      userId: () => 'user-a',
      channel: channel,
      ios: true,
    );
    addTearDown(() async {
      await coordinator.stop();
      calls.dispose();
      await media.controller.close();
    });
    return (coordinator, calls, fixture);
  }

  Json event(
    String action, {
    String owner = 'user-a',
    String room = 'room-a',
  }) => {
    'id': 'event-$action',
    'action': action,
    'owner': owner,
    'createdAt': DateTime.now().millisecondsSinceEpoch,
    'payload': {'roomName': room},
  };

  test('cold CallKit accept waits for authenticated IM readiness', () async {
    var ready = false;
    status['events'] = [event('accept')];
    final (coordinator, calls, fixture) = await setup(
      ready: () => ready,
      handler: (request) => ok(
        request.path.endsWith('/status')
            ? {
                'status': 'ringing',
                'roomName': 'room-a',
                'peerID': 'peer',
                'callType': 'c101',
              }
            : {'roomName': 'room-a'},
      ),
    );
    await coordinator.start();
    expect(fixture.adapter.requests, isEmpty);
    expect(status['events'], hasLength(1));
    ready = true;
    await coordinator.start();
    final mutations = fixture.adapter.requests.where((r) => r.method == 'POST');
    expect(mutations.single.uri.path, '/front/api/call/respond');
    expect(mutations.single.data, {'roomName': 'room-a', 'action': 'accept'});
    expect(calls.phase, CallPhase.connected);
    expect(status['events'], isEmpty);
  });
  test('ordinary incoming event never auto accepts', () async {
    status['events'] = [event('incoming')];
    final (coordinator, calls, fixture) = await setup();
    calls
      ..phase = CallPhase.ringing
      ..room = 'room-a'
      ..incoming = true;
    await coordinator.start();
    expect(fixture.adapter.requests, isEmpty);
    expect(calls.phase, CallPhase.ringing);
    expect(native.where((c) => c.method == 'incoming'), hasLength(1));
  });
  test('another account or room cannot answer current call', () async {
    status['events'] = [event('accept', owner: 'old-user')];
    final (coordinator, calls, fixture) = await setup();
    calls
      ..phase = CallPhase.ringing
      ..room = 'room-a'
      ..incoming = true;
    await coordinator.start();
    expect(fixture.adapter.requests, isEmpty);
    expect(calls.phase, CallPhase.ringing);
    expect(status['events'], isEmpty);
  });
  test('lock screen reject uses existing respond reject once', () async {
    status['events'] = [event('reject')];
    final (coordinator, calls, fixture) = await setup(
      handler: (request) => ok(
        request.path.endsWith('/status')
            ? {
                'status': 'ringing',
                'roomName': 'room-a',
                'peerID': 'peer',
                'callType': 'c101',
              }
            : {'roomName': 'room-a'},
      ),
    );
    await coordinator.start();
    await coordinator.flush();
    expect(
      fixture.adapter.requests.where((r) => r.method == 'POST').single.data,
      {'roomName': 'room-a', 'action': 'reject'},
    );
    expect(calls.phase, CallPhase.idle);
  });
  test(
    'expired native double timestamp cannot replay a lock-screen answer',
    () async {
      final stale = event('accept');
      stale['createdAt'] = DateTime.now()
          .subtract(const Duration(minutes: 6))
          .millisecondsSinceEpoch
          .toDouble();
      status['events'] = [stale];
      final (coordinator, calls, fixture) = await setup();
      calls
        ..phase = CallPhase.ringing
        ..room = 'room-a'
        ..incoming = true;
      await coordinator.start();
      expect(fixture.adapter.requests, isEmpty);
      expect(calls.phase, CallPhase.ringing);
      expect(status['events'], isEmpty);
    },
  );
  test('CallKit control revision preserves later local mute intent', () async {
    status['active'] = {'roomName': 'room-a'};
    status['controls'] = {'revision': 1, 'muted': true, 'held': true};
    status['audioActive'] = false;
    final (coordinator, calls, _) = await setup();
    calls
      ..phase = CallPhase.connected
      ..room = 'room-a'
      ..incoming = true;
    await coordinator.start();
    expect(calls.muted, true);
    expect(calls.held, true);
    expect(calls.audioInterrupted, false);
    calls.setMuted(false);
    await Future<void>.delayed(Duration.zero);
    await coordinator.flush();
    expect(calls.muted, false);
    status['controls'] = {'revision': 2, 'muted': false, 'held': false};
    status['audioActive'] = true;
    await coordinator.flush();
    expect(calls.held, false);
    expect(calls.audioInterrupted, false);
  });
  test('outgoing/connected mirroring does not recreate on each tick', () async {
    final (coordinator, calls, _) = await setup();
    calls
      ..phase = CallPhase.calling
      ..room = 'room-a'
      ..incoming = false;
    await coordinator.start();
    await coordinator.flush();
    await coordinator.flush();
    expect(native.where((c) => c.method == 'outgoing'), hasLength(1));
    calls.phase = CallPhase.connected;
    await coordinator.flush();
    await coordinator.flush();
    expect(native.where((c) => c.method == 'connected'), hasLength(1));
    await calls.reset();
    await coordinator.flush();
    expect(native.where((c) => c.method == 'end'), hasLength(1));
  });
  test('a failed call ends the system call once', () async {
    final (coordinator, calls, _) = await setup();
    calls
      ..phase = CallPhase.connected
      ..room = 'room-a'
      ..incoming = true;
    await coordinator.start();
    calls.phase = CallPhase.failed;
    await coordinator.flush();
    await coordinator.flush();
    final ends = native.where((c) => c.method == 'end').toList();
    expect(ends, hasLength(1));
    expect(ends.single.arguments, {'roomName': 'room-a'});
  });
}
