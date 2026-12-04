import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:linkx_flutter/core/api_error.dart';
import 'package:linkx_flutter/live/live_cohost.dart';
import 'package:linkx_flutter/live/live_controller.dart';

import 'support/fakes.dart';

class _IdlePlayback implements LivePlayback {
  @override
  Future<void> open(String url) async {}
  @override
  Future<void> pause() async {}
  @override
  Future<void> resume() async {}
  @override
  Future<void> close() async {}
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('watchers only see named active seats', () {
    expect(
      liveSeats([
        {'user_id': 'qa02', 'name': 'QA02', 'rtc_user_id': 'rtc-qa02'},
        {'user_id': 'qa01', 'name': '  '},
      ]).map((seat) => '${seat.userId}:${seat.name}:${seat.rtcUserId}'),
      ['qa02:QA02:rtc-qa02', 'qa01:连麦:'],
    );
    expect(liveSeats(null), isEmpty);
  });

  test('host decisions have one phone message', () {
    expect(hostNotice('pending', 'approved'), '主播已同意，点开麦加入');
    expect(hostNotice('pending', 'rejected'), '主播没有同意这次连麦');
    expect(hostNotice('active', 'revoked'), '主播已将你移出连麦');
    expect(hostNotice('approved', 'expired'), '连麦已超时，请重新申请');
    expect(hostNotice('approved', 'approved'), isEmpty);
    expect(hostNotice('none', 'pending'), isEmpty);
  });

  test('a later poll tells the phone the host decision', () async {
    var status = 'pending';
    final fixture = ApiFixture((options) {
      final next = options.method == 'GET' ? status : 'pending';
      return ok({'cohost_status': next});
    });
    final session = _session(fixture);
    addTearDown(session.close);
    await session.request();
    expect(session.status, 'pending');
    expect(session.consumeNotice(), '已发送连麦申请');
    expect(session.compactLabel, '撤回');
    status = 'approved';
    await session.refresh();
    expect(session.consumeNotice(), '主播已同意，点开麦加入');
    status = 'rejected';
    await session.refresh();
    expect(session.status, 'rejected');
    expect(session.consumeNotice(), '主播没有同意这次连麦');
  });

  test('denied microphone keeps the approved seat', () async {
    const channel = MethodChannel('flutter.baseflow.com/permissions/methods');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'checkPermissionStatus') return 0;
      if (call.method == 'requestPermissions') {
        final result = <int, int>{};
        final args = call.arguments;
        if (args is List) {
          for (final item in args) {
            if (item is int) result[item] = 0;
          }
        }
        return result;
      }
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    final paths = <String>[];
    final fixture = ApiFixture((options) {
      paths.add(options.uri.path);
      return ok({'cohost_status': 'approved'});
    });
    final session = _session(fixture);
    addTearDown(session.close);
    await session.request();
    expect(session.status, 'approved');
    session.consumeNotice();
    await expectLater(
      session.confirm(),
      throwsA(
        isA<ApiError>().having(
          (error) => error.message,
          'message',
          '请在系统设置中允许麦克风权限后重试',
        ),
      ),
    );
    expect(session.status, 'approved');
    expect(
      paths.where(
        (path) => path.contains('/live/join') || path.contains('/cohost/leave'),
      ),
      isEmpty,
    );
  });

  test('a new request waits until the previous leave is stored', () async {
    final leaveStarted = Completer<void>();
    final releaseLeave = Completer<void>();
    final order = <String>[];
    final fixture = ApiFixture((options) {
      final path = options.uri.path;
      if (options.method == 'POST' && path.endsWith('/interaction')) {
        order.add('request');
        return ok({'cohost_status': 'pending'});
      }
      if (path.endsWith('/cohost/leave')) {
        order.add('leave');
        if (!leaveStarted.isCompleted) leaveStarted.complete();
        return releaseLeave.future.then((_) => ok({'cohost_status': 'none'}));
      }
      return ok({'cohost_status': 'none'});
    });
    final session = _session(fixture);
    addTearDown(() {
      if (!releaseLeave.isCompleted) releaseLeave.complete();
      return session.close();
    });
    await session.request();
    expect(session.consumeNotice(), '已发送连麦申请');
    final leaving = session.leave();
    await leaveStarted.future;
    final again = session.request();
    expect(session.compactLabel, '发送');
    expect(order, ['request', 'leave']);
    releaseLeave.complete();
    await leaving;
    await again;
    expect(order, ['request', 'leave', 'request']);
    expect(session.status, 'pending');
    expect(session.consumeNotice(), '已发送连麦申请');
  });
}

LiveCohostSession _session(ApiFixture fixture) => LiveCohostSession(
  api: fixture.api,
  live: LiveController(
    api: fixture.api,
    streamId: 'live_1',
    playback: _IdlePlayback(),
  ),
  streamId: 'live_1',
  mediaBusy: () => false,
);
