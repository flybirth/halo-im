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
import 'package:linkx_flutter/ui/chat_page.dart';
import 'package:linkx_flutter/ui/inbox_page.dart';
import 'package:linkx_flutter/ui/home_page.dart';

import 'support/fakes.dart';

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
  String pending = '';
  final acknowledgements = <String>[];
  Future<void> Function()? afterAck;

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
    api.origins.current = Uri.parse('https://api.example.test:8443');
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
    messenger.setMockMethodCallHandler(im.sdk.channel, (call) async {
      if (call.method == 'getOneConversation') {
        return conversation((call.arguments as Map)['sourceID'] as String);
      }
      if (call.method == 'getAdvancedHistoryMessageList' ||
          call.method == 'getAdvancedHistoryMessageListReverse') {
        return '{"messageList":[],"isEnd":true}';
      }
      return null;
    });
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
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
    await tester.pump(const Duration(milliseconds: 350));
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
  testWidgets('message notice opens Flutter chat', (tester) async {
    final fixture = PushNavigationFixture();
    await fixture.mount(tester);
    expect(find.byType(InboxPage), findsOneWidget);
    await fixture.deliver(tester, fixture.payload('user-a'));
    await tester.pump();
    expect(fixture.acknowledgements, hasLength(1));
    expect(find.byType(ChatPage), findsOneWidget);
    expect(
      tester.widget<ChatPage>(find.byType(ChatPage)).conversation.userID,
      'old-peer',
    );
    expect(tester.takeException(), isNull);
    await fixture.close(tester);
  });

  testWidgets('call notice checks native call status', (tester) async {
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
    expect(
      fixture.api.adapter.requests.any(
        (request) => request.uri.path == '/front/api/call/status',
      ),
      isTrue,
    );
    await fixture.close(tester);
  });

  testWidgets('wrong recipient is acknowledged without opening Flutter chat', (
    tester,
  ) async {
    final fixture = PushNavigationFixture();
    await fixture.mount(tester);
    await fixture.deliver(tester, fixture.payload('other-owner'));
    await tester.pump();
    expect(fixture.acknowledgements, hasLength(1));
    expect(find.byType(ChatPage), findsNothing);
    await fixture.close(tester);
  });

  testWidgets(
    'ACK started before session replacement cannot open Flutter chat',
    (tester) async {
      final response = Completer<void>();
      final fixture = PushNavigationFixture()..afterAck = () => response.future;
      await fixture.mount(tester);
      await fixture.deliver(tester, fixture.payload('user-a'));
      await fixture.replaceSession('user-b');
      response.complete();
      await tester.pump();
      expect(find.byType(ChatPage), findsNothing);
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
      expect(find.byType(ChatPage), findsNothing);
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
      await tester.pump(const Duration(milliseconds: 350));
      await tester.pump(const Duration(milliseconds: 350));
      expect(
        tester.widget<ChatPage>(find.byType(ChatPage)).conversation.userID,
        'new-peer',
      );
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
    testWidgets('ACK reply cannot open Flutter chat after $change', (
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
      expect(find.byType(ChatPage), findsNothing);
      await fixture.close(tester);
    });
  }
}
