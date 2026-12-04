import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:linkx_flutter/core/api_error.dart';
import 'package:linkx_flutter/meetings/meeting_entry.dart';

import 'support/fakes.dart';

void main() {
  test(
    'entry reserves media before permissions and until room cleanup',
    () async {
      final fixture = ApiFixture((_) => ok());
      await fixture.vault.save(session());
      var busy = false, alive = true, joins = 0, opens = 0;
      final permission = Completer<void>(), close = Completer<void>();
      final coordinator = MeetingEntryCoordinator(
        api: fixture.api,
        acquire: () {
          if (busy) return false;
          busy = true;
          return true;
        },
        release: () => busy = false,
        isUsable: () => alive,
      );
      final entering = coordinator.enter(
        requestPermissions: () => permission.future,
        join: () async {
          joins++;
          return {'meeting_id': 'm'};
        },
        open: (_) async {
          opens++;
          await close.future;
        },
      );
      expect(busy, true);
      await expectLater(
        coordinator.enter(
          requestPermissions: () async {},
          join: () async => {},
          open: (_) async {},
        ),
        throwsA(isA<ApiError>()),
      );
      expect(busy, true);
      expect(joins, 0);
      permission.complete();
      await Future<void>.delayed(Duration.zero);
      expect(joins, 1);
      expect(opens, 1);
      expect(busy, true);
      close.complete();
      await entering;
      expect(busy, false);
      expect(fixture.adapter.requests, isEmpty);
      alive = false;
    },
  );

  test(
    'unmount during permission never joins and releases reservation',
    () async {
      final fixture = ApiFixture((_) => ok());
      var busy = false, alive = true, joins = 0;
      final permission = Completer<void>();
      final coordinator = MeetingEntryCoordinator(
        api: fixture.api,
        acquire: () => busy = true,
        release: () => busy = false,
        isUsable: () => alive,
      );
      final entering = coordinator.enter(
        requestPermissions: () => permission.future,
        join: () async {
          joins++;
          return {'meeting_id': 'm'};
        },
        open: (_) async {},
      );
      alive = false;
      permission.complete();
      await entering;
      expect(joins, 0);
      expect(busy, false);
    },
  );

  test('late joined response leaves only the acquired meeting', () async {
    final fixture = ApiFixture((_) => ok());
    await fixture.vault.save(session());
    var busy = false, alive = true, opened = false;
    final response = Completer<dynamic>();
    final coordinator = MeetingEntryCoordinator(
      api: fixture.api,
      acquire: () => busy = true,
      release: () => busy = false,
      isUsable: () => alive,
    );
    final entering = coordinator.enter(
      requestPermissions: () async {},
      join: () => response.future,
      open: (_) async {
        opened = true;
      },
    );
    await Future<void>.delayed(Duration.zero);
    alive = false;
    response.complete({'meeting_id': 'late-room'});
    await entering;
    expect(opened, false);
    expect(busy, false);
    expect(fixture.adapter.requests.single.path, endsWith('/meeting/leave'));
    expect(fixture.adapter.requests.single.data, {'meeting_id': 'late-room'});
  });

  test('account change cannot join or cleanup as the new account', () async {
    final fixture = ApiFixture((_) => ok());
    await fixture.vault.save(session());
    final response = Completer<dynamic>();
    var busy = false;
    final coordinator = MeetingEntryCoordinator(
      api: fixture.api,
      acquire: () => busy = true,
      release: () => busy = false,
      isUsable: () => true,
    );
    final entering = coordinator.enter(
      requestPermissions: () async {},
      join: () => response.future,
      open: (_) async {
        fail('Must not open');
      },
    );
    await Future<void>.delayed(Duration.zero);
    await fixture.vault.clear();
    await fixture.vault.save(session(user: 'new-user'));
    response.complete({'meeting_id': 'old-room'});
    await entering;
    expect(busy, false);
    expect(fixture.adapter.requests, isEmpty);
  });

  test('permission failure releases without backend mutations', () async {
    final fixture = ApiFixture((_) => ok());
    var busy = false;
    final coordinator = MeetingEntryCoordinator(
      api: fixture.api,
      acquire: () => busy = true,
      release: () => busy = false,
      isUsable: () => true,
    );
    await expectLater(
      coordinator.enter(
        requestPermissions: () async => throw const ApiError('Denied'),
        join: () async {
          fail('Must not join');
        },
        open: (_) async {},
      ),
      throwsA(isA<ApiError>()),
    );
    expect(busy, false);
    expect(fixture.adapter.requests, isEmpty);
  });

  test('schedule duration preserves old response keys', () {
    expect(
      meetingDuration({
        'effective_duration_minutes': 45,
        'scheduled_duration_minutes': 60,
      }),
      45,
    );
    expect(meetingDuration({'scheduled_duration_minutes': 60}), 60);
    expect(meetingDuration({'duration_minutes': 90}), 90);
    expect(meetingDuration(null), null);
  });
}
