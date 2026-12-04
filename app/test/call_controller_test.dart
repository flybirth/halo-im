import 'dart:async';
import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:linkx_flutter/calls/call_controller.dart';
import 'package:linkx_flutter/calls/call_signal.dart';
import 'package:linkx_flutter/core/api_error.dart';
import 'package:linkx_flutter/core/business_api.dart';
import 'package:linkx_flutter/im/openim_service.dart';

import 'support/fakes.dart';

class FakeCallMedia implements CallMedia {
  final controller = StreamController<CallMediaEvent>.broadcast();
  final connections = <Json>[];
  Object? failure;
  Object? disconnectFailure;
  Completer<void>? pendingDisconnect;
  Completer<void>? pendingConnect;
  int closes = 0;
  final mutes = <bool>[];
  @override
  Stream<CallMediaEvent> get events => controller.stream;
  @override
  Future<void> connect(Json credentials, {required bool video}) async {
    connections.add({...credentials, 'video': video});
    final pending = pendingConnect;
    pendingConnect = null;
    await pending?.future;
    if (failure != null) throw failure!;
  }

  @override
  Future<void> disconnect() async {
    closes++;
    await pendingDisconnect?.future;
    if (disconnectFailure != null) throw disconnectFailure!;
  }

  @override
  void clearViews() {}
  @override
  void bindLocal(int viewId) {}
  @override
  void bindRemote(String userId, int viewId) {}
  @override
  void camera(bool value) {}
  @override
  void mute(bool value) {
    mutes.add(value);
  }

  @override
  void speaker(bool value) {}
  @override
  void switchCamera() {}
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('flutter_openim_sdk');
  setUp(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          channel,
          (call) async => call.method == 'getUsersInfo'
              ? jsonEncode([
                  {'userID': 'peer', 'nickname': '好友'},
                ])
              : '{}',
        );
  });
  tearDown(
    () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null),
  );

  Future<(ApiFixture, CallController, FakeCallMedia)> setup(
    Handler handler, {
    Future<void> Function(bool)? permissions,
  }) async {
    final fixture = ApiFixture(handler);
    await fixture.vault.save(session());
    final im = OpenImService(fixture.origins, 2)
      ..ready = true
      ..userId = 'user-a';
    final media = FakeCallMedia();
    final call = CallController(
      api: fixture.api,
      im: im,
      media: media,
      requestPermissions: permissions ?? (_) async {},
    );
    addTearDown(() async {
      call.dispose();
      await media.controller.close();
    });
    return (fixture, call, media);
  }

  test(
    'dispose observes native cleanup failure without an uncaught future',
    () async {
      final fixture = ApiFixture((_) => ok())..vault.session = session();
      final media = FakeCallMedia()
        ..disconnectFailure = const ApiError('媒体清理失败');
      final call = CallController(
        api: fixture.api,
        im: OpenImService(fixture.origins, 2),
        media: media,
        requestPermissions: (_) async {},
      );
      final uncaught = <Object>[];
      await runZonedGuarded(() async {
        call.dispose();
        await Future<void>.delayed(Duration.zero);
      }, (error, _) => uncaught.add(error));
      await media.controller.close();
      expect(media.closes, 1);
      expect(uncaught, isEmpty);
    },
  );

  test(
    'reset clears old call state even when native cleanup reports failure',
    () async {
      final (_, call, media) = await setup((_) => ok({'roomName': 'room-a'}));
      await call.start(userId: 'peer', name: '好友', withVideo: false);
      media.disconnectFailure = const ApiError('媒体清理失败');
      await expectLater(call.reset(), throwsA(isA<ApiError>()));
      media.disconnectFailure = null;
      expect(call.phase, CallPhase.idle);
      expect(call.room, isEmpty);
    },
  );

  test('video initiate preserves c100 and does not count unanswered media as accepted', () async {
    final (fixture, call, media) = await setup(
      (request) => ok({'roomName': 'room-a', 'sdkAppID': 123}),
    );
    await call.start(userId: 'peer', name: '好友', withVideo: true);
    expect(fixture.adapter.requests.single.data, {
      'userID': 'peer',
      'callType': 'c100',
      'maxParticipants': 2,
    });
    expect(call.phase, CallPhase.calling);
    expect(call.seconds, 0);
    expect(media.connections.single['video'], true);
  });
  test(
    'runtime media errors use Chinese feedback without changing error phase',
    () async {
      final (_, call, media) = await setup(
        (request) => ok({'roomName': 'room-a', 'sdkAppID': 123}),
      );
      await call.start(userId: 'peer', name: '好友', withVideo: true);
      media.controller.add(
        const CallMediaEvent(
          'error',
          message: 'AudioUnitRecorder start failed.',
          code: -1308,
        ),
      );
      await Future<void>.delayed(Duration.zero);
      expect(call.phase, CallPhase.failed);
      expect(call.error, contains('麦克风启动失败'));
      expect(call.error, isNot(contains('-1308')));
      expect(call.error, isNot(contains('AudioUnitRecorder')));
    },
  );
  test('speaker start failure keeps the call', () async {
    final (_, call, media) = await setup(
      (request) => ok({'roomName': 'room-a', 'sdkAppID': 123}),
    );
    await call.start(userId: 'peer', name: '好友', withVideo: false);
    final phase = call.phase;
    media.controller.add(
      const CallMediaEvent('error', message: 'speaker start failed', code: -1321),
    );
    await Future<void>.delayed(Duration.zero);
    expect(call.phase, phase);
    expect(call.error, isEmpty);
  });
  test('mic start failure keeps the call', () async {
    final (_, call, media) = await setup(
      (request) => ok({'roomName': 'room-a', 'sdkAppID': 123}),
    );
    await call.start(userId: 'peer', name: '好友', withVideo: false);
    final phase = call.phase;
    media.controller.add(
      const CallMediaEvent('error', message: 'mic start failed', code: -1302),
    );
    await Future<void>.delayed(Duration.zero);
    expect(call.phase, phase);
    expect(call.error, isEmpty);
  });
  test(
    'legacy nested 1403 signals parse; malformed or arbitrary payloads do not',
    () {
      expect(
        parseCallSignal({
          'notificationElem': {
            'detail': jsonEncode({
              'signalInfo': {
                'action': 1,
                'room': {'id': 'call-a'},
              },
            }),
          },
        })?['roomName'],
        'call-a',
      );
      expect(parseCallSignal('{"action":'), isNull);
      expect(parseCallSignal({'action': 77, 'roomName': 'call-a'}), isNull);
      expect(
        parseCallSignal({
          'customElem': {'data': '{"message":"hello"}'},
        }),
        isNull,
      );
    },
  );
  test(
    'signal is a status hint, never an authorization to accept or open media',
    () async {
      final (fixture, call, media) = await setup((_) => ok({'status': 'idle'}));
      await call.handleSignal({
        'action': 1,
        'roomName': 'stale-call',
        'sdkAppID': 123,
      });
      expect(call.active, false);
      expect(media.connections, isEmpty);
      expect(
        fixture.adapter.requests.single.path,
        endsWith('/front/api/call/status'),
      );
    },
  );
  test(
    'hangup closes the call when local media already stopped',
    () async {
      final (fixture, call, media) = await setup((request) {
        if (request.path.endsWith('/initiate')) {
          return ok({'roomName': 'room-a'});
        }
        if (request.path.endsWith('/end')) {
          return reply({}, status: 502);
        }
        return ok();
      });
      await call.start(userId: 'peer', name: '好友', withVideo: false);
      await call.end();
      expect(call.endingFailed, false);
      expect(call.error, isEmpty);
      expect(call.phase, CallPhase.idle);
      expect(call.active, false);
      expect(media.closes, 2);
      expect(media.connections, hasLength(1));
      expect(
        fixture.adapter.requests.where((r) => r.path.endsWith('/end')),
        hasLength(1),
      );
      expect(
        fixture.adapter.requests.where((r) => r.path.endsWith('/getToken')),
        isEmpty,
      );
    },
  );

  test(
    'hangup native cleanup failure does not claim capture has stopped',
    () async {
      final (fixture, call, media) = await setup(
        (_) => ok({'roomName': 'room-a'}),
      );
      await call.start(userId: 'peer', name: '好友', withVideo: true);
      media.disconnectFailure = const ApiError('媒体清理失败');
      await call.end();
      expect(call.endingFailed, true);
      expect(call.phase, CallPhase.failed);
      expect(call.error, startsWith('本机音视频结束未完成，请重试：'));
      expect(call.error, isNot(contains('已停止本机音视频')));
      expect(
        fixture.adapter.requests.where((r) => r.path.endsWith('/end')),
        isEmpty,
      );
      media.disconnectFailure = null;
      await call.retry();
      expect(call.phase, CallPhase.idle);
      expect(media.connections, hasLength(1));
      expect(
        fixture.adapter.requests.where((r) => r.path.endsWith('/end')),
        hasLength(1),
      );
      expect(
        fixture.adapter.requests.where((r) => r.path.endsWith('/getToken')),
        isEmpty,
      );
    },
  );
  test('audio interruptions and hold preserve explicit mute intent and are idempotent', () async {
    final (_, call, media) = await setup((_) => ok({'roomName': 'room-a'}));
    await call.start(userId: 'peer', name: '好友', withVideo: false);
    var notifications = 0;
    call.addListener(() => notifications++);
    call.setMuted(true);
    call.setAudioInterrupted(true);
    call.setAudioInterrupted(false);
    expect(call.effectiveMuted, true);
    call.setHeld(true);
    call.setMuted(false);
    expect(media.mutes.last, true);
    call.setHeld(false);
    expect(media.mutes.last, false);
    final before = notifications;
    call.setHeld(false);
    call.setAudioInterrupted(false);
    call.setMuted(false);
    expect(notifications, before);
  });
  test('cancellation during permissions does not initiate any room', () async {
    final permissions = Completer<void>();
    final (fixture, call, _) = await setup(
      (_) => ok(),
      permissions: (_) => permissions.future,
    );
    final starting = call.start(userId: 'peer', name: '好友', withVideo: false);
    await call.end();
    permissions.complete();
    await starting;
    expect(fixture.adapter.requests, isEmpty);
    expect(call.phase, CallPhase.idle);
  });
  for (final replacement in ['logout', 'other-account', 'same-account']) {
    test(
      'late call permission after $replacement cannot initiate a room',
      () async {
        final permissions = Completer<void>();
        final (fixture, call, media) = await setup(
          (_) => ok({'roomName': 'must-not-create'}),
          permissions: (_) => permissions.future,
        );
        final starting = call.start(
          userId: 'peer',
          name: '好友',
          withVideo: true,
        );
        await fixture.vault.clear();
        if (replacement != 'logout') {
          await fixture.vault.save(
            session(
              user: replacement == 'same-account' ? 'user-a' : 'other-user',
            ),
          );
        }
        permissions.complete();
        await starting;
        expect(fixture.adapter.requests, isEmpty);
        expect(media.connections, isEmpty);
        expect(call.phase, CallPhase.idle);
      },
    );
  }
  test(
    'late incoming permission cannot accept under a replacement account',
    () async {
      final permissions = Completer<void>();
      final (fixture, call, media) = await setup(
        (_) => ok({
          'status': 'ringing',
          'roomName': 'room-b',
          'peerID': 'peer',
          'callType': 'c100',
        }),
        permissions: (_) => permissions.future,
      );
      await call.synchronize();
      final accepting = call.accept();
      await fixture.vault.clear();
      await fixture.vault.save(session(user: 'other-user'));
      permissions.complete();
      await accepting;
      expect(
        fixture.adapter.requests.where((r) => r.method == 'POST'),
        isEmpty,
      );
      expect(media.connections, isEmpty);
      expect(call.phase, CallPhase.idle);
    },
  );
  test(
    'hangup cannot use new account after delayed native disconnect',
    () async {
      final (fixture, call, media) = await setup(
        (_) => ok({'roomName': 'room-a'}),
      );
      await call.start(userId: 'peer', name: '好友', withVideo: false);
      media.pendingDisconnect = Completer<void>();
      final ending = call.end();
      await fixture.vault.clear();
      await fixture.vault.save(session(user: 'other-user'));
      media.pendingDisconnect!.complete();
      await ending;
      expect(
        fixture.adapter.requests.where((r) => r.path.endsWith('/end')),
        isEmpty,
      );
      expect(call.phase, CallPhase.idle);
    },
  );
  test(
    'late initiate after cancel closes only its own detached room',
    () async {
      final response = Completer<ResponseBody>();
      final received = Completer<void>();
      final (fixture, call, media) = await setup((request) {
        if (request.path.endsWith('/initiate')) {
          received.complete();
          return response.future;
        }
        return ok();
      });
      final starting = call.start(userId: 'peer', name: '好友', withVideo: false);
      await received.future;
      await call.end();
      response.complete(ok({'roomName': 'detached'}));
      await starting;
      expect(fixture.adapter.requests.last.data, {'roomName': 'detached'});
      expect(media.connections, isEmpty);
      expect(call.phase, CallPhase.idle);
    },
  );
  test(
    'late old media completion cannot disconnect a replacement call',
    () async {
      var created = 0;
      final (_, call, media) = await setup(
        (_) => ok({'roomName': 'room-${++created}'}),
      );
      final delayed = Completer<void>();
      media.pendingConnect = delayed;
      final first = call.start(userId: 'peer', name: '旧通话', withVideo: false);
      while (media.connections.isEmpty) {
        await Future<void>.delayed(Duration.zero);
      }
      await call.reset();
      await call.start(userId: 'peer', name: '新通话', withVideo: false);
      final closes = media.closes;
      delayed.complete();
      await first;
      expect(media.closes, closes);
      expect(call.room, 'room-2');
      expect(call.phase, CallPhase.calling);
    },
  );
  test('server acceptance transitions existing media without reconnecting every poll', () async {
    final (_, call, media) = await setup(
      (request) => request.path.endsWith('/initiate')
          ? ok({'roomName': 'room-a'})
          : ok({
              'status': 'in_call',
              'roomName': 'room-a',
              'mediaProvider': 'tencent',
            }),
    );
    await call.start(userId: 'peer', name: '好友', withVideo: false);
    await call.synchronize();
    await call.synchronize();
    expect(call.phase, CallPhase.connected);
    expect(media.connections.length, 1);
  });
  test('one idle response and 502 do not destroy an active call; two idle confirmations do', () async {
    var status = 'idle';
    final (_, call, media) = await setup((request) {
      if (request.path.endsWith('/initiate')) return ok({'roomName': 'room-a'});
      if (status == '502') return reply({}, status: 502);
      return ok({'status': status, 'roomName': ''});
    });
    await call.start(userId: 'peer', name: '好友', withVideo: false);
    await call.synchronize();
    expect(call.active, true);
    status = '502';
    await call.synchronize();
    expect(media.closes, 0);
    status = 'idle';
    await call.synchronize();
    expect(call.phase, CallPhase.idle);
  });
  test(
    'retry may not auto-accept an incoming invitation using getToken',
    () async {
      final (fixture, call, media) = await setup(
        (_) => ok({
          'status': 'ringing',
          'roomName': 'room-b',
          'peerID': 'peer',
          'callType': 'c100',
        }),
      );
      await call.synchronize();
      expect(call.phase, CallPhase.ringing);
      expect(media.connections, isEmpty);
      await call.retry();
      expect(
        fixture.adapter.requests.where((r) => r.path.endsWith('/getToken')),
        isEmpty,
      );
    },
  );
  test(
    'incoming video accepts only after explicit user action and permission',
    () async {
      var permissions = 0;
      final (fixture, call, media) = await setup(
        (request) => request.path.endsWith('/respond')
            ? ok({'roomName': 'room-b'})
            : ok({
                'status': 'ringing',
                'roomName': 'room-b',
                'peerID': 'peer',
                'callType': 'c100',
              }),
        permissions: (video) async {
          expect(video, true);
          permissions++;
        },
      );
      await call.synchronize();
      expect(permissions, 0);
      await call.accept();
      expect(permissions, 1);
      expect(call.phase, CallPhase.connected);
      expect(fixture.adapter.requests.last.data, {
        'roomName': 'room-b',
        'action': 'accept',
      });
      expect(media.connections.single['video'], true);
    },
  );
  test('generic TRTC failure never requests a provider fallback', () async {
    final (fixture, call, media) = await setup(
      (_) => ok({'roomName': 'room-a'}),
    );
    media.failure = const ApiError('TRTC error');
    await call.start(userId: 'peer', name: '好友', withVideo: true);
    expect(call.phase, CallPhase.failed);
    expect(
      fixture.adapter.requests.where((r) => r.path.endsWith('/fallback')),
      isEmpty,
    );
  });
  test(
    'in-flight runtime fallback blocks poll/manual reconnect races',
    () async {
      final approval = Completer<ResponseBody>(), requested = Completer<void>();
      final (fixture, call, media) = await setup((request) {
        if (request.path.endsWith('/fallback')) {
          requested.complete();
          return approval.future;
        }
        return ok({'roomName': 'room-a'});
      });
      await call.start(userId: 'peer', name: '好友', withVideo: false);
      media.controller.add(
        const CallMediaEvent('error', message: 'region', code: -100038),
      );
      await requested.future;
      await call.synchronize();
      await call.retry();
      expect(fixture.adapter.requests.length, 2);
      approval.complete(
        ok({
          'mediaProvider': 'cn2',
          'cn2FallbackApproved': true,
          'mediaEpoch': 2,
          'mediaNode': 'existing',
          'serverURL': 'wss://rtc.example.test',
          'token': 'signed',
        }),
      );
      await pumpEventQueue();
      expect(media.connections.length, 2);
      expect(call.mediaProvider, 'cn2');
    },
  );
  test('region failure requests backend approval, then connects exact CN2 credentials once', () async {
    late FakeCallMedia media;
    final (fixture, call, fake) = await setup((request) {
      if (request.path.endsWith('/fallback')) {
        media.failure = null;
        return ok({
          'mediaProvider': 'cn2',
          'cn2FallbackApproved': true,
          'mediaEpoch': 2,
          'mediaNode': 'existing',
          'serverURL': 'wss://rtc.example.test',
          'token': 'signed',
        });
      }
      return ok({'roomName': 'room-a'});
    });
    media = fake;
    media.failure = const ApiError('region unavailable', code: -100038);
    await call.start(userId: 'peer', name: '好友', withVideo: true);
    expect(call.phase, CallPhase.calling);
    expect(call.mediaProvider, 'cn2');
    expect(call.mediaEpoch, 2);
    expect(media.connections.length, 2);
    expect(
      fixture.adapter.requests.last.data['reasonCode'],
      'tencent-region-unavailable',
    );
  });
  test('region failure with refused approval never opens arbitrary fallback credentials', () async {
    final (_, call, media) = await setup(
      (request) => request.path.endsWith('/fallback')
          ? ok({
              'mediaProvider': 'cn2',
              'serverURL': 'wss://rtc.example.test',
              'token': 'signed',
            })
          : ok({'roomName': 'room-a'}),
    );
    media.failure = const ApiError('region unavailable', code: -100038);
    await call.start(userId: 'peer', name: '好友', withVideo: true);
    expect(call.phase, CallPhase.failed);
    expect(media.connections.length, 1);
  });
  test('approved CN2 connect failure cannot fall back to stale Tencent credentials', () async {
    var primary = false;
    final (_, call, media) = await setup((request) {
      if (request.path.endsWith('/status')) {
        return ok({'status': 'in_call', 'roomName': 'room-a'});
      }
      return ok(
        primary
            ? {'roomName': 'room-a', 'mediaProvider': 'tencent'}
            : {
                'roomName': 'room-a',
                'mediaProvider': 'cn2',
                'cn2FallbackApproved': true,
                'mediaEpoch': 2,
                'mediaNode': 'existing',
                'serverURL': 'wss://rtc.example.test',
                'token': 'signed',
              },
      );
    });
    media.failure = const ApiError('network');
    await call.start(userId: 'peer', name: '好友', withVideo: false);
    expect(call.mediaProvider, 'cn2');
    primary = true;
    media.failure = null;
    await call.retry();
    expect(call.phase, CallPhase.failed);
    expect(media.connections.length, 1);
    expect(call.error, contains('过期'));
  });
}
