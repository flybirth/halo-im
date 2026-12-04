import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:linkx_flutter/core/api_error.dart';
import 'package:linkx_flutter/ui/chat_page.dart';

import 'push_navigation_race_test.dart' show PushNavigationFixture;
import 'support/fakes.dart';

Future<void> completeRequest(
  WidgetTester tester,
  Future<dynamic> request,
) async {
  var completed = false;
  Object? failure;
  unawaited(
    request.then<void>(
      (_) {
        completed = true;
      },
      onError: (Object error) {
        failure = error;
        completed = true;
      },
    ),
  );
  // Drive the widget fake clock while Dio and the serialized secure-store
  // futures settle. Moving just Dio into runAsync leaves the vault chain in a
  // different clock zone and is not a valid integration fixture.
  for (var index = 0; index < 100 && !completed; index++) {
    await tester.pump(const Duration(milliseconds: 10));
  }
  expect(completed, true, reason: 'synthetic request must finish within 1s');
  if (failure != null) throw failure!;
}

void main() {
  testWidgets('valid bearer renewal preserves an owned pending push route', (
    tester,
  ) async {
    final lookup = Completer<dynamic>();
    final fixture = PushNavigationFixture()..lookup = (_) => lookup.future;
    await fixture.mount(tester);
    await fixture.deliver(tester, fixture.payload('user-a'));
    final generation = fixture.api.vault.generation;
    final imSession = fixture.im.sessionEpoch;
    final adapter = FakeAdapter((request) {
      if (request.uri.path.endsWith('/auth/refresh')) {
        return ok({'token': 'renewed-business-token'});
      }
      return request.headers['Authorization'] == 'Bearer business-token'
          ? reply({}, status: 401)
          : ok({'nickname': 'Synthetic'});
    });
    fixture.api.dio.httpClientAdapter = adapter;
    await completeRequest(tester, fixture.api.api.get('/front/api/profile'));
    expect(fixture.api.vault.generation, generation);
    expect(fixture.im.sessionEpoch, imSession);
    expect(fixture.app.authenticated, true);
    expect(fixture.api.vault.session?.token, 'renewed-business-token');
    lookup.complete(fixture.conversation('old-peer'));
    await tester.pumpAndSettle();
    expect(find.byType(ChatPage), findsOneWidget);
    expect(fixture.acknowledgements, [fixture.payload('user-a')]);
    expect(adapter.requests, hasLength(3));
    expect(tester.takeException(), isNull);
    await fixture.close(tester);
  });

  for (final pendingStage in ['lookup', 'ACK']) {
    testWidgets(
      'confirmed API expiry stops push and invalidates pending $pendingStage',
      (tester) async {
        final lookup = Completer<dynamic>();
        final ack = Completer<void>();
        final fixture = PushNavigationFixture();
        if (pendingStage == 'lookup') {
          fixture.lookup = (_) => lookup.future;
        } else {
          fixture.afterAck = () => ack.future;
        }
        await fixture.mount(tester);
        await fixture.deliver(tester, fixture.payload('user-a'));
        expect(fixture.sources, ['old-peer']);
        expect(
          fixture.acknowledgements,
          hasLength(pendingStage == 'ACK' ? 1 : 0),
        );
        final generation = fixture.api.vault.generation;
        final adapter = FakeAdapter((_) => reply({}, status: 401));
        fixture.api.dio.httpClientAdapter = adapter;
        Object? failure;
        try {
          await completeRequest(
            tester,
            fixture.api.api.get('/front/api/profile'),
          );
        } catch (error) {
          failure = error;
        }
        expect(failure, isA<ApiError>());
        await tester.pump();
        expect(fixture.app.authenticated, false);
        expect(fixture.api.vault.session, isNull);
        expect(fixture.api.vault.generation, greaterThan(generation));
        expect(fixture.app.push.native, isEmpty);
        expect(
          fixture.pending,
          isEmpty,
          reason: 'real PushController.stop reaches the native stop bridge',
        );
        if (pendingStage == 'lookup') {
          lookup.complete(fixture.conversation('old-peer'));
        } else {
          ack.complete();
        }
        await tester.pumpAndSettle();
        expect(find.byType(ChatPage), findsNothing);
        expect(
          fixture.acknowledgements,
          hasLength(pendingStage == 'ACK' ? 1 : 0),
        );
        expect(adapter.requests.map((request) => request.uri.path), [
          '/front/api/profile',
          '/front/api/auth/refresh',
        ]);
        expect(tester.takeException(), isNull);
        await fixture.close(tester);
      },
    );
  }
}
