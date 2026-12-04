import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:linkx_flutter/app_controller.dart';
import 'package:linkx_flutter/im/openim_service.dart';
import 'package:linkx_flutter/main.dart';
import 'package:linkx_flutter/notifications/push_controller.dart';
import 'package:linkx_flutter/theme.dart';
import 'package:linkx_flutter/ui/business_shell_page.dart';
import 'package:linkx_flutter/ui/home_page.dart';

import 'support/fakes.dart';
import 'support/webview_fake.dart';

class NoPromptPush extends PushController {
  NoPromptPush(super.app, {required super.channel})
    : super(android: true, ios: false);

  @override
  Future<void> start({bool requestPermission = true, bool force = false}) =>
      super.start(requestPermission: false, force: force);
}

class PushNavigationFixture {
  PushNavigationFixture() {
    api = ApiFixture(
      (_) => ok({
        'ws_url': 'wss://notify.example.test/ws',
        'token': 'synthetic-push-token',
      }),
    );
    im = OpenImService(api.origins, 2)
      ..userId = 'user-a'
      ..ready = true
      ..hasMore = false;
    app =
        AppController(
            api: api.api,
            vault: api.vault,
            im: im,
            pushFactory: (app) => NoPromptPush(app, channel: pushChannel),
          )
          ..authenticated = true
          ..initializing = false;
  }

  static const pushChannel = MethodChannel('test/push-navigation');
  late ApiFixture api;
  late OpenImService im;
  late AppController app;
  RecordingWebViewPlatform? browser;
  String pending = '';
  final acknowledgements = <String>[];
  Future<void> Function()? afterAck;

  String get scripts => browser?.controller?.scripts.join() ?? '';

  String payload(String owner, [String sender = 'old-peer']) => jsonEncode({
    'event_type': 'message',
    'user_id': owner,
    'sender_id': sender,
    'event_id': '$owner:$sender',
  });

  String conversation(String source) => jsonEncode({
    'conversationID': 'si_$source',
    'userID': source,
    'conversationType': 1,
    'unreadCount': 0,
    'showName': source,
  });

  Future<void> mount(WidgetTester tester, {bool root = false}) async {
    await api.vault.save(session());
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(pushChannel, (call) async {
      if (call.method == 'status') {
        return {
          'state': 'connected',
          'notification_permission': true,
          'pending': pending,
        };
      }
      if (call.method == 'stop') pending = '';
      if (call.method == 'ackPending') {
        final expected = call.arguments as String;
        acknowledgements.add(expected);
        // Both real native bridges compare the entire original payload.
        if (pending == expected) pending = '';
        await afterAck?.call();
      }
      return null;
    });
    messenger.setMockMethodCallHandler(im.sdk.channel, (call) async => null);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    browser = installRecordingWebView();
    await tester.pumpWidget(
      root
          ? LinkxApp(app: app)
          : MaterialApp(
              theme: LinkxTheme.light,
              home: HomePage(app: app),
            ),
    );
    await tester.pump();
  }

  Future<void> deliver(WidgetTester tester, String raw) async {
    pending = raw;
    await app.push.readStatus();
    await tester.pump();
  }

  Future<void> replaceSession(String user) async {
    app.authenticated = false;
    await app.push.stop();
    await api.vault.clear();
    await im.disconnect();
    await api.vault.save(session(user: user));
    im.userId = user;
    im.ready = true;
    app.authenticated = true;
  }

  Future<void> close(WidgetTester tester) async {
    await tester.pump(const Duration(milliseconds: 1));
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(milliseconds: 1));
    await app.push.stop();
    app.calls.dispose();
    im.dispose();
    tester.binding.defaultBinaryMessenger
      ..setMockMethodCallHandler(pushChannel, null)
      ..setMockMethodCallHandler(im.sdk.channel, null);
  }
}

void main() {
  testWidgets('message notice opens leftover H5 chat', (tester) async {
    final fixture = PushNavigationFixture();
    await fixture.mount(tester);
    expect(find.byType(BusinessShellPage), findsOneWidget);
    await fixture.deliver(tester, fixture.payload('user-a'));
    await tester.pump();
    expect(fixture.acknowledgements, hasLength(1));
    expect(fixture.scripts, contains('halo:open-chat'));
    expect(fixture.scripts, contains('old-peer'));
    expect(tester.takeException(), isNull);
    await fixture.close(tester);
  });

  testWidgets('call notice opens leftover H5 call UI', (tester) async {
    final fixture = PushNavigationFixture();
    await fixture.mount(tester);
    await fixture.deliver(
      tester,
      jsonEncode({
        'event': 'call.invite',
        'user_id': 'user-a',
        'event_id': 'call-1',
      }),
    );
    await tester.pump();
    expect(fixture.acknowledgements, hasLength(1));
    expect(fixture.scripts, contains('halo:open-call'));
    await fixture.close(tester);
  });

  testWidgets(
    'wrong recipient is acknowledged without opening leftover chat',
    (tester) async {
      final fixture = PushNavigationFixture();
      await fixture.mount(tester);
      await fixture.deliver(tester, fixture.payload('other-owner'));
      await tester.pump();
      expect(fixture.acknowledgements, hasLength(1));
      expect(fixture.scripts, isNot(contains('halo:open-chat')));
      await fixture.close(tester);
    },
  );

  testWidgets(
    'ACK started before session replacement cannot open leftover chat',
    (tester) async {
      final response = Completer<void>();
      final fixture = PushNavigationFixture()..afterAck = () => response.future;
      await fixture.mount(tester);
      await fixture.deliver(tester, fixture.payload('user-a'));
      await fixture.replaceSession('user-b');
      response.complete();
      await tester.pump();
      expect(fixture.scripts, isNot(contains('halo:open-chat')));
      await fixture.close(tester);
    },
  );

  testWidgets(
    'root account-key navigation also discards the previous HomePage',
    (tester) async {
      final response = Completer<void>();
      final fixture = PushNavigationFixture()..afterAck = () => response.future;
      await fixture.mount(tester, root: true);
      await fixture.deliver(tester, fixture.payload('user-a'));
      await fixture.replaceSession('user-b');
      await tester.pumpWidget(LinkxApp(app: fixture.app));
      await tester.pump();
      response.complete();
      await tester.pump();
      expect(fixture.scripts, isNot(contains('halo:open-chat')));
      await fixture.close(tester);
    },
  );

  testWidgets(
    'a newer payload arriving during ACK is retained and routed once',
    (tester) async {
      final response = Completer<void>();
      final fixture = PushNavigationFixture();
      fixture.afterAck = () async {
        if (fixture.acknowledgements.length == 1) await response.future;
      };
      await fixture.mount(tester);
      final old = fixture.payload('user-a');
      await fixture.deliver(tester, old);
      expect(fixture.acknowledgements, [old]);
      final newest = fixture.payload('user-a', 'new-peer');
      await fixture.deliver(tester, newest);
      expect(fixture.pending, newest);
      response.complete();
      await tester.pump();
      expect(fixture.acknowledgements, [old, newest]);
      expect(fixture.scripts, contains('new-peer'));
      await fixture.close(tester);
    },
  );

  testWidgets(
    'native-style exact ACK comparison cannot delete a different payload',
    (tester) async {
      final fixture = PushNavigationFixture();
      await fixture.mount(tester);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      final newest = fixture.payload('user-a', 'new-peer');
      fixture.pending = newest;
      await fixture.app.push.acknowledge(fixture.payload('user-a'));
      expect(fixture.pending, newest);
      expect(fixture.app.push.pendingRaw, newest);
      await fixture.close(tester);
    },
  );

  for (final change in ['background', 'logout']) {
    testWidgets('ACK reply cannot open leftover chat after $change', (
      tester,
    ) async {
      final response = Completer<void>();
      final fixture = PushNavigationFixture()..afterAck = () => response.future;
      await fixture.mount(tester);
      await fixture.deliver(tester, fixture.payload('user-a'));
      await tester.pump();
      expect(fixture.acknowledgements, hasLength(1));
      if (change == 'background') {
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.inactive,
        );
      } else {
        fixture.app.authenticated = false;
        await fixture.api.vault.clear();
      }
      response.complete();
      await tester.pump();
      expect(fixture.scripts, isNot(contains('halo:open-chat')));
      await fixture.close(tester);
    });
  }
}
