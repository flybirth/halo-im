import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:linkx_flutter/app_controller.dart';
import 'package:linkx_flutter/im/openim_service.dart';
import 'package:linkx_flutter/ui/account_page.dart';
import 'package:linkx_flutter/ui/profile_editor.dart';

import 'support/fakes.dart';

// Local API/native-channel fixtures only. No account, gallery, device or network.
void main() {
  const profile = {
    'nickname': '原昵称',
    'signature': '原签名',
    'gender': 1,
    'birthday': '2000-02-03',
  };
  const privacy = {
    'online_visibility': 2,
    'group_invite_permission': 1,
    'allow_group_friend_add': true,
  };
  Future<({ApiFixture fixture, OpenImService im, List<MethodCall> native})>
  mount(
    WidgetTester tester,
    Handler handler, {
    bool edit = false,
    Future<dynamic> Function(MethodCall)? native,
  }) async {
    tester.view.physicalSize = const Size(800, 1200);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final fixture = ApiFixture(handler)..vault.session = session();
    final im = OpenImService(fixture.origins, 2)
      ..userId = 'user-a'
      ..ready = true;
    final calls = <MethodCall>[];
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(im.sdk.channel, (call) async {
      calls.add(call);
      return await native?.call(call);
    });
    final app = AppController(api: fixture.api, vault: fixture.vault, im: im);
    addTearDown(() {
      messenger.setMockMethodCallHandler(im.sdk.channel, null);
      app.calls.dispose();
      im.dispose();
    });
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => edit
                      ? ProfileEditor(app: app, profile: profile)
                      : PrivacyPage(app: app),
                ),
              ),
              child: const Text('打开测试页面'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('打开测试页面'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
    return (fixture: fixture, im: im, native: calls);
  }

  Future<void> until(WidgetTester tester, bool Function() ready) async {
    for (var attempt = 0; attempt < 30 && !ready(); attempt++) {
      await tester.pump(const Duration(milliseconds: 10));
    }
    expect(ready(), isTrue);
  }

  testWidgets(
    'privacy loads authoritative selection values without requiring IM readiness',
    (tester) async {
      final state = await mount(tester, (_) => ok(privacy));
      state.im.ready = false;
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<DropdownButton<int>>(find.byType(DropdownButton<int>).first)
            .value,
        2,
      );
      expect(
        tester
            .widget<DropdownButton<int>>(find.byType(DropdownButton<int>).last)
            .value,
        1,
      );
      expect(
        tester.widget<SwitchListTile>(find.byType(SwitchListTile)).value,
        isTrue,
      );
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'privacy load failure offers retry and accepts a valid retry response',
    (tester) async {
      var reads = 0;
      await mount(
        tester,
        (_) => ++reads == 1 ? reply({}, status: 500) : ok(privacy),
      );
      await tester.pumpAndSettle();
      expect(find.text('服务暂时异常（HTTP 500）'), findsOneWidget);
      await tester.tap(find.text('重试'));
      await tester.pumpAndSettle();
      expect(find.byType(SwitchListTile), findsOneWidget);
      expect(reads, 2);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'privacy sends only the changed field and collapses immediate repeated callbacks',
    (tester) async {
      final pending = Completer<ResponseBody>();
      final state = await mount(
        tester,
        (request) => request.method == 'POST' ? pending.future : ok(privacy),
      );
      await tester.pumpAndSettle();
      final change = tester
          .widget<SwitchListTile>(find.byType(SwitchListTile))
          .onChanged!;
      change(false);
      change(false);
      await until(
        tester,
        () => state.fixture.adapter.requests.any((row) => row.method == 'POST'),
      );
      await tester.pump(const Duration(milliseconds: 20));
      final writes = state.fixture.adapter.requests
          .where((row) => row.method == 'POST')
          .toList();
      pending.complete(ok({'allow_group_friend_add': false}));
      await tester.pumpAndSettle();
      expect(writes.length, 1);
      expect(writes.single.data, {'allow_group_friend_add': false});
      expect(
        tester.widget<SwitchListTile>(find.byType(SwitchListTile)).value,
        isFalse,
      );
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'privacy failed save retains server value and shows Chinese error',
    (tester) async {
      await mount(
        tester,
        (request) =>
            request.method == 'POST' ? reply({}, status: 500) : ok(privacy),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byType(SwitchListTile));
      await tester.pumpAndSettle();
      expect(
        tester.widget<SwitchListTile>(find.byType(SwitchListTile)).value,
        isTrue,
      );
      expect(find.text('服务暂时异常（HTTP 500）'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'old privacy callback cannot save into a replacement business account',
    (tester) async {
      final state = await mount(tester, (_) => ok(privacy));
      await tester.pumpAndSettle();
      final change = tester
          .widget<SwitchListTile>(find.byType(SwitchListTile))
          .onChanged!;
      await state.fixture.vault.clear();
      state.fixture.vault.session = session(user: 'user-b');
      change(false);
      await tester.pumpAndSettle();
      expect(
        state.fixture.adapter.requests.where((row) => row.method == 'POST'),
        isEmpty,
      );
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'privacy late successful save cannot update a retained old page after account replacement',
    (tester) async {
      final pending = Completer<ResponseBody>();
      final state = await mount(
        tester,
        (request) => request.method == 'POST' ? pending.future : ok(privacy),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byType(SwitchListTile));
      await until(
        tester,
        () => state.fixture.adapter.requests.any((row) => row.method == 'POST'),
      );
      await state.fixture.vault.clear();
      state.fixture.vault.session = session(user: 'user-b');
      pending.complete(ok({'allow_group_friend_add': false}));
      await tester.pump(const Duration(milliseconds: 20));
      await tester.pump(const Duration(milliseconds: 20));
      expect(
        tester.widget<SwitchListTile>(find.byType(SwitchListTile)).value,
        isTrue,
      );
      expect(state.fixture.vault.session?.userId, 'user-b');
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
      await tester.pumpAndSettle();
    },
  );

  testWidgets(
    'privacy save survives same-account token refresh and preserves renewed token',
    (tester) async {
      final pending = Completer<ResponseBody>();
      final state = await mount(
        tester,
        (request) => request.method == 'POST' ? pending.future : ok(privacy),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byType(SwitchListTile));
      await until(
        tester,
        () => state.fixture.adapter.requests.any((row) => row.method == 'POST'),
      );
      await state.fixture.vault.save(session(token: 'renewed-synthetic-token'));
      pending.complete(ok({'allow_group_friend_add': false}));
      await tester.pumpAndSettle();
      expect(
        tester.widget<SwitchListTile>(find.byType(SwitchListTile)).value,
        isFalse,
      );
      expect(state.fixture.vault.session?.token, 'renewed-synthetic-token');
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets('profile initial fields and required nickname are honored', (
    tester,
  ) async {
    final state = await mount(tester, (_) => ok(), edit: true);
    await tester.pumpAndSettle();
    expect(find.text('原昵称'), findsWidgets);
    expect(find.text('原签名'), findsOneWidget);
    expect(find.text('2000-02-03'), findsOneWidget);
    await tester.enterText(find.byType(TextFormField).first, '   ');
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();
    expect(find.text('请填写昵称'), findsOneWidget);
    expect(state.fixture.adapter.requests, isEmpty);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets(
    'profile saves exact trimmed legacy fields then persists refreshed profile',
    (tester) async {
      final state = await mount(
        tester,
        (request) => ok(
          request.method == 'GET'
              ? {...profile, 'nickname': '新昵称', 'signature': '新签名'}
              : null,
        ),
        edit: true,
      );
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextFormField).first, ' 新昵称 ');
      await tester.enterText(find.byType(TextFormField).last, ' 新签名 ');
      await tester.tap(find.text('保存'));
      await tester.pumpAndSettle();
      final write = state.fixture.adapter.requests.singleWhere(
        (row) => row.method == 'POST',
      );
      expect(write.path, endsWith('/user/update_profile'));
      expect(write.data, {
        'nickname': '新昵称',
        'signature': '新签名',
        'gender': 1,
        'birthday': '2000-02-03',
      });
      expect(
        state.native.where((call) => call.method == 'setSelfInfo').length,
        1,
      );
      expect(state.fixture.vault.session?.profile['nickname'], '新昵称');
      expect(find.byType(ProfileEditor), findsNothing);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'profile business save failure neither invokes native sync nor claims success',
    (tester) async {
      final state = await mount(
        tester,
        (_) => reply({}, status: 500),
        edit: true,
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('保存'));
      await tester.pumpAndSettle();
      expect(find.text('服务暂时异常（HTTP 500）'), findsOneWidget);
      expect(find.byType(ProfileEditor), findsOneWidget);
      expect(
        state.native.where((call) => call.method == 'setSelfInfo'),
        isEmpty,
      );
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets('old profile save button cannot mutate a replacement account', (
    tester,
  ) async {
    final state = await mount(
      tester,
      (request) => ok(request.method == 'GET' ? profile : null),
      edit: true,
    );
    await tester.pumpAndSettle();
    await state.fixture.vault.clear();
    state.fixture.vault.session = session(user: 'user-b');
    state.im.userId = 'user-b';
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();
    expect(state.fixture.adapter.requests, isEmpty);
    expect(state.native.where((call) => call.method == 'setSelfInfo'), isEmpty);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets(
    'profile continuation after pending native sync cannot read or persist a new account profile',
    (tester) async {
      final native = Completer<dynamic>();
      final state = await mount(
        tester,
        (request) => ok(request.method == 'GET' ? {'nickname': 'B资料'} : null),
        edit: true,
        native: (call) =>
            call.method == 'setSelfInfo' ? native.future : Future.value(null),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('保存'));
      await until(
        tester,
        () => state.native.any((call) => call.method == 'setSelfInfo'),
      );
      await state.fixture.vault.clear();
      state.fixture.vault.session = session(user: 'user-b');
      state.im.userId = 'user-b';
      native.complete(null);
      await tester.pump(const Duration(milliseconds: 30));
      await tester.pump(const Duration(milliseconds: 30));
      expect(
        state.fixture.adapter.requests.where((row) => row.method == 'GET'),
        isEmpty,
      );
      expect(state.fixture.vault.session?.profile['nickname'], 'Test');
      await tester.pumpWidget(const SizedBox());
      await tester.pumpAndSettle();
    },
  );
}
