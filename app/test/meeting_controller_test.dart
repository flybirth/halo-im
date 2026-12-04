import 'package:flutter_test/flutter_test.dart';

import 'dart:async';

import 'package:linkx_flutter/calls/call_controller.dart';
import 'package:linkx_flutter/core/api_error.dart';
import 'package:linkx_flutter/core/business_api.dart';
import 'package:linkx_flutter/meetings/meeting_controller.dart';

import 'call_controller_test.dart' show FakeCallMedia;
import 'support/fakes.dart';

class MeetingMedia extends FakeCallMedia implements ScreenShareMedia {
  final muted = <bool>[];
  int shares = 0, stops = 0;
  bool denyCapture = false;
  Completer<void>? capturePending;
  @override
  Future<void> startScreenShare() async {
    shares++;
    if (denyCapture) throw const ApiError('User cancelled');
    await capturePending?.future;
  }

  @override
  Future<void> stopScreenShare() async {
    stops++;
  }

  @override
  void mute(bool value) {
    muted.add(value);
  }
}

void main() {
  Future<(MeetingController, MeetingMedia, ApiFixture)> setup(
    Handler handler, {
    bool host = false,
  }) async {
    final fixture = ApiFixture(handler);
    await fixture.vault.save(session());
    final media = MeetingMedia();
    final room = MeetingController(
      api: fixture.api,
      userId: 'user-a',
      media: media,
      initial: {
        'meeting_id': 'm',
        'meeting_code': '123456',
        'media_provider': 'tencent',
        'creator_id': host ? 'user-a' : 'host',
        'role': host ? 'host' : 'member',
      },
    );
    addTearDown(() async {
      try {
        await room.leave();
      } catch (_) {
        /* Some fixtures simulate offline cleanup. */
      }
      room.dispose();
      await media.controller.close();
    });
    return (room, media, fixture);
  }

  test('non-host cannot issue host actions even if UI is bypassed', () async {
    final (room, _, fixture) = await setup((_) => ok());
    for (final action in ['kick', 'mute-all', 'end', 'force-stop']) {
      await expectLater(room.manage(action), throwsA(isA<ApiError>()));
    }
    expect(fixture.adapter.requests, isEmpty);
  });
  test(
    'runtime media error remains disconnected with Chinese feedback',
    () async {
      final (room, media, _) = await setup((_) => ok());
      room.connected = true;
      media.controller.add(
        const CallMediaEvent(
          'error',
          message: 'AudioUnitRecorder start failed.',
          code: -1308,
        ),
      );
      await Future<void>.delayed(Duration.zero);
      expect(room.connected, false);
      expect(room.error, contains('麦克风启动失败'));
      expect(room.error, isNot(contains('-1308')));
      expect(room.error, isNot(contains('AudioUnitRecorder')));
    },
  );
  test('screen denied by business permissions never invokes capture', () async {
    final (room, media, fixture) = await setup(
      (request) => ok({
        'permissions': {'can_share_screen': false},
      }),
    );
    room.connected = true;
    await expectLater(room.startSharing(), throwsA(isA<ApiError>()));
    expect(media.shares, 0);
    expect(fixture.adapter.requests.length, 1);
  });
  test(
    'screen reservation precedes capture and cancellation releases it',
    () async {
      final (room, media, fixture) = await setup(
        (request) => ok(
          request.path.endsWith('/config')
              ? {
                  'permissions': {'can_share_screen': true},
                }
              : {'active': true, 'user_id': 'user-a'},
        ),
      );
      room.connected = true;
      media.denyCapture = true;
      await expectLater(room.startSharing(), throwsA(isA<ApiError>()));
      expect(media.shares, 1);
      expect(room.sharing, false);
      expect(
        fixture.adapter.requests.map((r) => r.path.split('/').last).toList(),
        ['config', 'start', 'stop'],
      );
    },
  );
  test(
    'host revocation stops local screen without stopping new owner',
    () async {
      final (room, media, fixture) = await setup(
        (request) => ok(
          request.path.endsWith('/status')
              ? {
                  'status': 'active',
                  'screen_share': {'active': true, 'user_id': 'new-owner'},
                }
              : {},
        ),
      );
      room.connected = true;
      room.sharing = true;
      await room.refresh();
      expect(room.sharing, false);
      expect(media.stops, 1);
      expect(
        fixture.adapter.requests.where((r) => r.method == 'POST'),
        isEmpty,
      );
    },
  );
  test('polling does not reconnect the media SDK', () async {
    final (room, media, _) = await setup(
      (request) => ok(
        request.path.endsWith('/status')
            ? {'status': 'active'}
            : request.path.endsWith('/participants')
            ? {'participants': []}
            : {'messages': []},
      ),
    );
    await room.connect(video: true);
    await room.refresh();
    await room.refresh();
    expect(media.connections.length, 1);
    expect(room.connected, true);
  });
  test(
    'late screen permission cannot revive a reservation revoked by host',
    () async {
      final reserved = Completer<void>();
      final (room, media, fixture) = await setup((request) {
        if (request.path.endsWith('/config')) {
          return ok({
            'permissions': {'can_share_screen': true},
          });
        }
        if (request.path.endsWith('/start')) {
          reserved.complete();
          return ok({'active': true, 'user_id': 'user-a'});
        }
        return ok({
          'screen_share': {'active': true, 'user_id': 'new-owner'},
        });
      });
      room.connected = true;
      media.capturePending = Completer<void>();
      final starting = room.startSharing();
      final assertion = expectLater(starting, throwsA(isA<ApiError>()));
      await reserved.future;
      await Future<void>.delayed(Duration.zero);
      media.capturePending!.complete();
      await assertion;
      expect(room.sharing, false);
      expect(media.stops, 1);
      expect(
        fixture.adapter.requests.where((r) => r.path.endsWith('/stop')),
        isEmpty,
      );
    },
  );
  test('transient HTTP failure leaves conference media connected', () async {
    var fail = false;
    final (room, media, _) = await setup(
      (_) => fail ? reply({}, status: 502) : ok({}),
    );
    await room.connect(video: false);
    fail = true;
    await room.refresh();
    expect(room.connected, true);
    expect(media.closes, 0);
    expect(room.error, isNotEmpty);
  });
  test('server removal ends media and cannot continue sending', () async {
    final (room, media, fixture) = await setup(
      (request) => ok(
        request.path.endsWith('/participants')
            ? {'removed': true}
            : {'status': 'active'},
      ),
    );
    await room.connect(video: true);
    await room.send('not sent');
    expect(room.ended, true);
    expect(media.closes, greaterThan(0));
    expect(
      fixture.adapter.requests.where((r) => r.path.endsWith('/send')),
      isEmpty,
    );
  });
  test(
    'all mute event applied once; backend polling never auto unmutes',
    () async {
      var event = 0;
      final (room, media, _) = await setup(
        (request) => ok(
          request.path.endsWith('/status')
              ? {'status': 'active', 'mute_all_event': event}
              : {},
        ),
      );
      await room.connect(video: false);
      event = 1;
      await room.refresh();
      await room.refresh();
      expect(media.muted, [true, true]);
      expect(room.muted, true);
    },
  );
  test('a meeting enters with the microphone and camera closed', () async {
    final (room, media, _) = await setup((_) => ok({}));
    expect(room.muted, isTrue);
    expect(room.camera, isFalse);
    await room.connect(video: false);
    expect(room.connected, isTrue);
    expect(room.muted, isTrue);
    expect(room.camera, isFalse);
    expect(media.muted, [true]);
  });
  test('substream availability is tracked independently of camera', () async {
    final (room, media, _) = await setup((_) => ok());
    media.controller.add(
      const CallMediaEvent('screen', userId: 'peer', available: true),
    );
    await Future<void>.delayed(Duration.zero);
    expect(room.screens, {'peer'});
    expect(room.videos, isEmpty);
    media.controller.add(const CallMediaEvent('remote-left', userId: 'peer'));
    await Future<void>.delayed(Duration.zero);
    expect(room.screens, isEmpty);
  });
  test('microphone publish shows open and clears on mute or leave', () async {
    final (room, media, _) = await setup((_) => ok());
    expect(room.micOpen('user-a'), isFalse);
    expect(room.micOpen('peer'), isFalse);
    media.controller.add(
      const CallMediaEvent('audio', userId: 'peer', available: true),
    );
    media.controller.add(
      const CallMediaEvent('audio', userId: 'screen_peer', available: true),
    );
    await Future<void>.delayed(Duration.zero);
    expect(room.mics, {'peer'});
    expect(room.micOpen('peer'), isTrue);
    media.controller.add(
      const CallMediaEvent('audio', userId: 'peer', available: false),
    );
    await Future<void>.delayed(Duration.zero);
    expect(room.micOpen('peer'), isFalse);
    media.controller.add(
      const CallMediaEvent('audio', userId: 'peer', available: true),
    );
    media.controller.add(const CallMediaEvent('remote-left', userId: 'peer'));
    await Future<void>.delayed(Duration.zero);
    expect(room.mics, isEmpty);
    await room.connect(video: false);
    expect(room.micOpen('user-a'), isFalse);
    room.toggleMute();
    expect(room.micOpen('user-a'), isTrue);
  });
  test('cannot inject meeting_id through management fields', () async {
    final (room, _, fixture) = await setup((_) => ok({}), host: true);
    await room.manage('rename', <String, dynamic>{
      'meeting_id': 'other',
      'display_name': 'me',
    });
    expect((fixture.adapter.requests.first.data as Json)['meeting_id'], 'm');
  });

  test(
    'concurrent leave releases membership once without force stopping screen',
    () async {
      final (room, media, fixture) = await setup((_) => ok());
      room.connected = true;
      room.sharing = true;
      await Future.wait([room.leave(), room.leave()]);
      await room.leave();
      expect(room.ended, true);
      expect(room.sharing, false);
      expect(media.closes, 1);
      expect(fixture.adapter.requests.length, 1);
      expect(fixture.adapter.requests.single.path, endsWith('/meeting/leave'));
    },
  );

  test('dispose releases backend membership and closes local media', () async {
    final (room, media, fixture) = await setup((_) => ok());
    room.dispose();
    await room.leave();
    expect(media.closes, 1);
    expect(fixture.adapter.requests.single.path, endsWith('/meeting/leave'));
  });

  test(
    'account change closes local media without mutating new user membership',
    () async {
      final (room, media, fixture) = await setup((_) => ok());
      await fixture.vault.clear();
      await fixture.vault.save(session(user: 'new-user'));
      await room.leave();
      expect(media.closes, 1);
      expect(fixture.adapter.requests, isEmpty);
    },
  );

  test(
    'late media callback after logout cannot revive meeting state',
    () async {
      final (room, media, fixture) = await setup((_) => ok());
      await fixture.vault.clear();
      media.controller.add(const CallMediaEvent('reconnected'));
      media.controller.add(
        const CallMediaEvent('video', userId: 'peer', available: true),
      );
      media.controller.add(
        const CallMediaEvent('audio', userId: 'peer', available: true),
      );
      await Future<void>.delayed(Duration.zero);
      expect(room.connected, false);
      expect(room.videos, isEmpty);
      expect(room.mics, isEmpty);
      expect(fixture.adapter.requests, isEmpty);
    },
  );

  test(
    'replaced session identity cannot send or release old membership',
    () async {
      final (room, _, fixture) = await setup((_) => ok({'id': 1}));
      // Also guard identity, not only the clear() generation. A replacement
      // persisted session must not turn a stale controller into the new user.
      await fixture.vault.save(session(user: 'replacement'));
      await room.send('old room');
      await room.leave();
      expect(fixture.adapter.requests, isEmpty);
    },
  );

  test('same-account token refresh preserves meeting ownership', () async {
    final (room, media, fixture) = await setup((_) => ok({'id': 1}));
    await fixture.vault.save(
      fixture.vault.session!.merge({'token': 'renewed'}),
    );
    media.controller.add(const CallMediaEvent('reconnected'));
    await Future<void>.delayed(Duration.zero);
    await room.send('still mine');
    expect(room.connected, true);
    expect(room.discussion[1], isNotNull);
    expect(fixture.adapter.requests.single.path, endsWith('/discussion/send'));
  });

  test('discussion deduplicates overlap, excludes invalid ids and retains last 500', () async {
    var after = 0;
    final (room, _, fixture) = await setup((request) {
      if (!request.path.endsWith('/discussion')) return ok({});
      after = int.parse('${request.queryParameters['after_id']}');
      return ok({
        'messages': [
          {'id': 0, 'content': 'invalid'},
          for (var id = 1; id <= 510; id++)
            {'id': id, 'content': 'message $id'},
          {'id': 510, 'content': 'updated'},
        ],
      });
    });
    await room.refresh();
    expect(room.discussion.length, 500);
    expect(room.discussion.containsKey(0), false);
    expect(room.discussion.containsKey(10), false);
    expect(room.discussion[510]!['content'], 'updated');
    await room.refresh();
    expect(after, 510);
    expect(room.discussion.length, 500);
    expect(
      fixture.adapter.requests.where((r) => r.path.endsWith('/send')),
      isEmpty,
    );
  });
  test(
    'own send ACK cannot skip missed discussion messages in the next poll',
    () async {
      final cursors = <int>[];
      final (room, _, _) = await setup((request) {
        if (request.path.endsWith('/send')) {
          return ok({'id': 12, 'content': 'mine'});
        }
        if (!request.path.endsWith('/discussion')) {
          return ok({'status': 'active'});
        }
        final after = int.parse('${request.queryParameters['after_id']}');
        cursors.add(after);
        return ok({
          'messages': cursors.length == 1
              ? [
                  {'id': 10, 'content': 'old'},
                ]
              : [
                  if (after < 11) {'id': 11, 'content': 'missed peer'},
                  {'id': 12, 'content': 'mine'},
                ],
        });
      });
      await room.refresh();
      await room.send('mine');
      await room.refresh();
      expect(cursors, [0, 10]);
      expect(room.discussion[11]?['content'], 'missed peer');
      expect(room.discussion.keys, containsAll([10, 11, 12]));
    },
  );
}
