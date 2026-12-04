import 'dart:async';
import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:linkx_flutter/core/api_error.dart';
import 'package:linkx_flutter/core/business_api.dart';
import 'package:linkx_flutter/core/session_vault.dart';

import 'support/fakes.dart';

class DelayedReadStore extends MemoryStore {
  final captured = Completer<void>();
  final response = Completer<String?>();

  @override
  Future<String?> read(String key) {
    if (key == 'linkx_flutter_session_v1') {
      if (!captured.isCompleted) captured.complete();
      return response.future;
    }
    return super.read(key);
  }
}

class DelayedDeleteStore extends MemoryStore {
  final started = Completer<void>();
  final release = Completer<void>();

  @override
  Future<void> delete(String key) async {
    if (!started.isCompleted) started.complete();
    await release.future;
    await super.delete(key);
  }
}

void main() {
  for (final deleteFails in [false, true]) {
    test('expiry cleanup is notified before secure-store deletion '
        '${deleteFails ? 'fails' : 'completes'}', () async {
      final store = DelayedDeleteStore();
      final vault = SessionVault(store);
      final fixture = ApiFixture((_) => reply({}, status: 401));
      final api = BusinessApi(
        dio: fixture.dio,
        origins: fixture.origins,
        vault: vault,
        platformId: 2,
      );
      var expired = 0;
      api.onSessionExpired = () => expired++;
      await vault.save(session());
      final response = api.get('/front/api/profile');
      final failed = expectLater(response, throwsA(anything));
      await store.started.future;
      final notifiedBeforeStorage = expired;
      expect(vault.session, isNull);
      if (deleteFails) {
        store.release.completeError(
          StateError('synthetic storage unavailable'),
        );
      } else {
        store.release.complete();
      }
      await failed;
      expect(
        notifiedBeforeStorage,
        1,
        reason: 'native push cleanup must not wait for secure storage',
      );
      expect(expired, 1);
    });
  }

  test('a new login refresh does not wait for the old login network', () async {
    final oldResponse = Completer<ResponseBody>();
    final oldArrived = Completer<void>();
    final newArrived = Completer<void>();
    final fixture = ApiFixture((request) {
      if (request.data['refresh_token'] == 'old-refresh') {
        oldArrived.complete();
        return oldResponse.future;
      }
      newArrived.complete();
      return ok({'token': 'new-renewed'});
    });
    await fixture.vault.save(session().merge({'refresh_token': 'old-refresh'}));
    final old = fixture.api.refresh();
    final oldFailed = expectLater(old, throwsA(isA<ApiError>()));
    await oldArrived.future;
    await fixture.vault.clear();
    await fixture.vault.save(session(user: 'user-b', token: 'new-token'));
    final next = fixture.api.refresh();
    // Attach immediately; the old implementation returns the failing old work.
    final nextResult = next.then<AuthSession?>(
      (value) => value,
      onError: (Object _) => null,
    );
    await Future.any([
      newArrived.future,
      Future<void>.delayed(const Duration(milliseconds: 250)),
    ]);
    final independent = newArrived.isCompleted;
    oldResponse.complete(ok({'token': 'obsolete-token'}));
    await oldFailed;
    final refreshed = await nextResult;
    expect(
      independent,
      true,
      reason: 'a previous login must not stall this login',
    );
    expect(refreshed?.userId, 'user-b');
    expect(fixture.vault.session?.token, 'new-renewed');
  });

  test(
    'old refresh completion cannot unlock the new login single-flight',
    () async {
      final oldResponse = Completer<ResponseBody>();
      final newResponse = Completer<ResponseBody>();
      final oldArrived = Completer<void>();
      final newArrived = Completer<void>();
      var requests = 0;
      final fixture = ApiFixture((request) {
        requests++;
        if (request.data['refresh_token'] == 'old-refresh') {
          oldArrived.complete();
          return oldResponse.future;
        }
        if (!newArrived.isCompleted) newArrived.complete();
        return newResponse.future;
      });
      await fixture.vault.save(
        session().merge({'refresh_token': 'old-refresh'}),
      );
      final old = fixture.api.refresh();
      final oldFailed = expectLater(old, throwsA(isA<ApiError>()));
      await oldArrived.future;
      await fixture.vault.clear();
      await fixture.vault.save(session(user: 'user-b'));
      final next = fixture.api.refresh();
      final nextResult = next.then<AuthSession?>(
        (value) => value,
        onError: (Object _) => null,
      );
      await Future.any([
        newArrived.future,
        Future<void>.delayed(const Duration(milliseconds: 250)),
      ]);
      oldResponse.complete(ok({'token': 'obsolete-token'}));
      await oldFailed;
      final joined = fixture.api.refresh();
      final sameWork = identical(joined, next);
      newResponse.complete(ok({'token': 'new-renewed'}));
      await nextResult;
      await joined;
      expect(sameWork, true);
      expect(requests, 2);
      expect(fixture.vault.session?.userId, 'user-b');
    },
  );

  test(
    'a late secure-store read cannot restore a logged-out session',
    () async {
      final store = DelayedReadStore()
        ..values['linkx_flutter_installation'] = 'installation-test';
      final vault = SessionVault(store);
      final loading = vault.load();
      await store.captured.future;
      await vault.clear();
      store.response.complete(jsonEncode(session().data));
      await loading;
      expect(vault.session, isNull);
    },
  );

  test('a late old secure-store read cannot replace the new login', () async {
    final store = DelayedReadStore()
      ..values['linkx_flutter_installation'] = 'installation-test';
    final vault = SessionVault(store);
    final loading = vault.load();
    await store.captured.future;
    await vault.clear();
    await vault.save(session(user: 'user-b'));
    store.response.complete(jsonEncode(session().data));
    await loading;
    expect(vault.session?.userId, 'user-b');
  });

  test('a malformed late old store read cannot clear the new login', () async {
    final store = DelayedReadStore()
      ..values['linkx_flutter_installation'] = 'installation-test';
    final vault = SessionVault(store);
    final loading = vault.load();
    await store.captured.future;
    await vault.clear();
    await vault.save(session(user: 'user-b'));
    final generation = vault.generation;
    store.response.complete('{truncated');
    await loading;
    expect(vault.session?.userId, 'user-b');
    expect(vault.generation, generation);
    expect(store.values['linkx_flutter_session_v1'], contains('user-b'));
  });
}
