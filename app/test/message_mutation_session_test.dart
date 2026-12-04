import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_openim_sdk/flutter_openim_sdk.dart';
import 'package:linkx_flutter/app_controller.dart';
import 'package:linkx_flutter/im/message_actions.dart';
import 'package:linkx_flutter/im/openim_service.dart';

import 'support/fakes.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late ApiFixture fixture;
  late OpenImService im;
  late AppController app;
  late MessageActions actions;
  final nativeCalls = <String>[];
  Future<void> Function(String)? beforeNative;
  final conversation = ConversationInfo(
    conversationID: 'si_user-a_peer',
    userID: 'peer',
    conversationType: 1,
  );
  final message = Message(
    clientMsgID: 'synthetic-message',
    sendID: 'user-a',
    recvID: 'peer',
    contentType: 101,
    status: 2,
    textElem: TextElem(content: 'offline fixture'),
  );

  void switchSession({String user = 'user-b'}) {
    fixture.vault.generation++;
    fixture.vault.session = session(user: user);
    im.userId = user;
  }

  setUp(() {
    nativeCalls.clear();
    beforeNative = null;
    fixture = ApiFixture((_) => ok({}))..vault.session = session();
    im = OpenImService(fixture.origins, 2)
      ..userId = 'user-a'
      ..ready = true;
    app = AppController(api: fixture.api, vault: fixture.vault, im: im);
    actions = MessageActions(app);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(im.sdk.channel, (MethodCall call) async {
          nativeCalls.add('${call.method}:${im.userId}');
          await beforeNative?.call(call.method);
          return call.method == 'getConversationListSplit'
              ? jsonEncode([])
              : null;
        });
  });
  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(im.sdk.channel, null);
    im.dispose();
    app.dispose();
  });

  for (final user in ['user-a', 'user-b']) {
    test(
      'favorite from an old confirmation cannot use new $user session',
      () async {
        switchSession(user: user);
        Object? caught;
        try {
          await actions.favorite(message, conversation);
        } catch (error) {
          caught = error;
        }
        expect(fixture.adapter.requests, isEmpty);
        expect(caught, isNotNull);
      },
    );
    test(
      'delete from an old confirmation cannot use new $user session',
      () async {
        switchSession(user: user);
        Object? caught;
        try {
          await actions.delete(message, conversation);
        } catch (error) {
          caught = error;
        }
        expect(nativeCalls, isEmpty);
        expect(caught, isNotNull);
      },
    );
  }

  test(
    'late delete ACK cannot invalidate or refresh replacement account',
    () async {
      var changes = 0;
      final subscription = im.invalidations.stream.listen((_) => changes++);
      addTearDown(subscription.cancel);
      beforeNative = (method) async {
        if (method == 'deleteMessageFromLocalAndSvr') switchSession();
      };
      try {
        await actions.delete(message, conversation);
      } catch (_) {}
      await Future<void>.delayed(Duration.zero);
      expect(nativeCalls, ['deleteMessageFromLocalAndSvr:user-a']);
      expect(changes, 0);
    },
  );

  test('same business owner may favorite while IM reconnects', () async {
    im.ready = false;
    fixture.vault.session = session(token: 'refreshed-same-session');
    await actions.favorite(message, conversation);
    expect(fixture.adapter.requests.single.uri.path, '/front/api/favorite/add');
    expect(
      fixture.adapter.requests.single.data['source_message_id'],
      'synthetic-message',
    );
    expect(nativeCalls, isEmpty);
  });

  test('authorized message deletion retains one native delete and conversation refresh', () async {
    await actions.delete(message, conversation);
    expect(nativeCalls, [
      'deleteMessageFromLocalAndSvr:user-a',
      'getConversationListSplit:user-a',
    ]);
    expect(fixture.adapter.requests, isEmpty);
  });
}
