import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_openim_sdk/flutter_openim_sdk.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:linkx_flutter/app_controller.dart';
import 'package:linkx_flutter/im/openim_service.dart';
import 'package:linkx_flutter/meetings/meeting_invitation.dart';
import 'package:linkx_flutter/theme.dart';
import 'package:linkx_flutter/ui/meeting_pages.dart';
import 'package:linkx_flutter/ui/session_invite_page.dart';

import 'support/fakes.dart';

const _meeting = <String, dynamic>{
  'meeting_id': '41',
  'meeting_code': '123456789',
  'title': '产品讨论',
  'status': 'scheduled',
  'scheduled_start_at': '2090-01-12 09:30:00',
  'started_at': null,
  'expires_at': '2090-01-12 10:30:00',
};

Future<AppController> _app(ApiFixture fixture) async {
  await fixture.vault.save(session());
  final im = OpenImService(fixture.origins, 2)
    ..ready = true
    ..userId = 'user-a'
    ..hasMore = false
    ..conversations = [
      ConversationInfo(
        conversationID: 'si_a_b',
        userID: 'friend-b',
        showName: '测试好友',
        conversationType: 1,
      ),
      ConversationInfo(
        conversationID: 'sg_team',
        groupID: 'test-group',
        showName: '测试群',
        conversationType: 3,
      ),
    ];
  final app = AppController(api: fixture.api, vault: fixture.vault, im: im)
    ..authenticated = true;
  addTearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(im.sdk.channel, null);
    im.dispose();
  });
  return app;
}

Widget _host(Widget child) => MaterialApp(theme: LinkxTheme.light, home: child);

void main() {
  testWidgets(
    'list copies complete invitation and shares to contacts without joining',
    (tester) async {
      final fixture = ApiFixture(
        (request) => request.path.endsWith('/config')
            ? ok({
                'permissions': {
                  'can_join': 1,
                  'can_start': 1,
                  'can_schedule': 1,
                },
              })
            : ok({
                'data': [_meeting],
              }),
      );
      final app = await _app(fixture);
      String? copied;
      final nativeCalls = <String>[];
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(SystemChannels.platform, (call) async {
            if (call.method == 'Clipboard.setData') {
              copied = (call.arguments as Map)['text'] as String;
            }
            return null;
          });
      addTearDown(
        () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(SystemChannels.platform, null),
      );
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(app.im.sdk.channel, (call) async {
            nativeCalls.add(call.method);
            if (call.method == 'getFriendList') {
              return jsonEncode([
                {'userID': 'friend-b', 'nickname': '测试好友'},
              ]);
            }
            if (call.method == 'getJoinedGroupList') {
              return jsonEncode([
                {'groupID': 'test-group', 'groupName': '测试群', 'status': 0},
              ]);
            }
            if (call.method == 'createCustomMessage') {
              final args = call.arguments as Map;
              final payload = jsonDecode(args['data'] as String) as Map;
              expect(payload['customType'], 220);
              expect(payload['meeting_code'], '123456789');
              return jsonEncode({
                'clientMsgID': 'invite',
                'contentType': 110,
                'customElem': {
                  'data': args['data'],
                  'extension': args['extension'],
                  'description': args['description'],
                },
              });
            }
            return null;
          });
      await tester.pumpWidget(_host(MeetingCenterPage(app: app)));
      await tester.pumpAndSettle();
      expect(find.text('待开始'), findsOneWidget);
      expect(find.text('开始会议'), findsOneWidget);
      expect(find.textContaining('scheduled'), findsNothing);
      await tester.tap(find.text('邀请'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('复制邀请信息'));
      await tester.pumpAndSettle();
      expect(copied, contains('产品讨论'));
      expect(copied, contains('2090-01-12 09:30（北京时间 UTC+8）'));
      expect(parseMeetingCode(copied!), '123456789');
      expect(find.text('会议信息已复制，可粘贴分享'), findsOneWidget);
      await tester.pump(const Duration(seconds: 4));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('邀请'));
      await tester.tap(find.text('邀请'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('发送给好友或群'));
      await tester.pumpAndSettle();
      expect(find.byType(SessionInvitePage), findsOneWidget);
      expect(find.text('测试好友'), findsOneWidget);
      await tester.tap(find.text('群聊'));
      await tester.pumpAndSettle();
      expect(find.text('测试群'), findsOneWidget);
      expect(nativeCalls, [
        'createCustomMessage',
        'getFriendList',
        'getJoinedGroupList',
      ]);
      expect(
        fixture.adapter.requests.every((request) => request.method == 'GET'),
        true,
      );
      expect(app.meetingActive, false);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'successful schedule stays on invitation details without joining',
    (tester) async {
      final fixture = ApiFixture((request) => ok(_meeting));
      final app = await _app(fixture);
      await tester.pumpWidget(
        _host(MeetingCreatePage(app: app, schedule: true)),
      );
      await tester.enterText(find.widgetWithText(TextField, '会议主题'), '产品讨论');
      await tester.tap(find.text('保存预约'));
      await tester.pumpAndSettle();
      expect(find.text('预约成功'), findsOneWidget);
      expect(find.text('会议号 123456789'), findsOneWidget);
      expect(find.text('待开始'), findsOneWidget);
      expect(find.byTooltip('复制会议号'), findsOneWidget);
      expect(find.text('邀请'), findsOneWidget);
      expect(find.text('开始会议'), findsOneWidget);
      expect(
        fixture.adapter.requests.single.path,
        endsWith('/meeting/schedule'),
      );
      final body = fixture.adapter.requests.single.data as Map;
      expect(body['title'], '产品讨论');
      expect(body['scheduled_start_at'], endsWith('Z'));
      expect(app.meetingActive, false);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'editing a Beijing appointment keeps its instant and original limits',
    (tester) async {
      final fixture = ApiFixture((request) => ok(_meeting));
      final app = await _app(fixture);
      await tester.pumpWidget(
        _host(
          MeetingCreatePage(
            app: app,
            schedule: true,
            existing: {
              ..._meeting,
              'max_participants': 8,
              'scheduled_duration_minutes': 45,
            },
          ),
        ),
      );
      await tester.tap(find.text('保存预约'));
      await tester.pumpAndSettle();
      final request = fixture.adapter.requests.single;
      expect(request.path, endsWith('/meeting/schedule/update'));
      final body = request.data as Map;
      expect(body['scheduled_start_at'], '2090-01-12T01:30:00.000Z');
      expect(body['meeting_id'], '41');
      expect(body['max_participants'], 8);
      expect(body['duration_minutes'], 45);
      expect(body.containsKey('password'), false);
      expect(find.text('预约已更新'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('failed schedule stays editable and never displays success', (
    tester,
  ) async {
    final fixture = ApiFixture(
      (_) => reply({'code': 400, 'message': '预约时间无效'}),
    );
    final app = await _app(fixture);
    await tester.pumpWidget(_host(MeetingCreatePage(app: app, schedule: true)));
    await tester.enterText(find.widgetWithText(TextField, '会议主题'), '讨论');
    await tester.tap(find.text('保存预约'));
    await tester.pumpAndSettle();
    expect(find.text('预约成功'), findsNothing);
    expect(find.text('保存预约'), findsOneWidget);
    expect(find.text('邀请'), findsNothing);
    expect(fixture.adapter.requests, hasLength(1));
    expect(app.meetingActive, false);
  });

  testWidgets(
    'pasting an invitation normalizes code but never joins or reads clipboard',
    (tester) async {
      final fixture = ApiFixture((_) => ok());
      final app = await _app(fixture);
      var clipboardReads = 0;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(SystemChannels.platform, (call) async {
            if (call.method == 'Clipboard.getData') clipboardReads++;
            return null;
          });
      addTearDown(
        () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(SystemChannels.platform, null),
      );
      await tester.pumpWidget(_host(MeetingJoinPage(app: app)));
      await tester.enterText(
        find.widgetWithText(TextField, '会议号'),
        MeetingInvitation(_meeting).text,
      );
      await tester.pumpAndSettle();
      final field = tester.widget<TextField>(
        find.widgetWithText(TextField, '会议号'),
      );
      expect(field.controller?.text, '123456789');
      expect(
        tester
            .widget<TextField>(find.widgetWithText(TextField, '会议密码（如有）'))
            .controller
            ?.text,
        isEmpty,
      );
      expect(find.text('已识别会议号，请确认后加入'), findsOneWidget);
      expect(fixture.adapter.requests, isEmpty);
      expect(clipboardReads, 0);
      expect(app.meetingActive, false);
    },
  );

  testWidgets('a meeting password is submitted exactly as entered', (
    tester,
  ) async {
    final fixture = ApiFixture(
      (_) => ok({
        'meeting_id': '41',
        'meeting_code': '123456789',
        'media_provider': 'none',
      }),
    );
    final app = await _app(fixture);
    await tester.pumpWidget(_host(MeetingJoinPage(app: app)));
    await tester.enterText(
      find.widgetWithText(TextField, '会议号'),
      '会议号：123456789\n入会密码：room-654',
    );
    await tester.pumpAndSettle();
    final passwordField = tester.widget<TextField>(
      find.widgetWithText(TextField, '会议密码（如有）'),
    );
    expect(passwordField.controller?.text, 'room-654');
    expect(passwordField.enableSuggestions, isFalse);
    expect(passwordField.autocorrect, isFalse);
    expect(passwordField.keyboardType, TextInputType.visiblePassword);
    await tester.enterText(
      find.widgetWithText(TextField, '会议密码（如有）'),
      'room-654',
    );
    await tester.tap(find.widgetWithText(FilledButton, '加入会议'));
    await tester.pumpAndSettle();
    final join = fixture.adapter.requests.firstWhere(
      (request) => request.uri.path.endsWith('/meeting/join'),
    );
    expect(join.data, {
      'meeting_code': '123456789',
      'password': 'room-654',
      'display_name': 'Test',
    });
    app.calls.stopMonitoring();
    expect(tester.takeException(), isNull);
  });

  testWidgets('cancelled meeting hides share and join actions', (tester) async {
    final fixture = ApiFixture(
      (request) => request.path.endsWith('/config')
          ? ok({'permissions': {}})
          : ok({
              'data': [
                {..._meeting, 'status': 'cancelled'},
              ],
            }),
    );
    final app = await _app(fixture);
    await tester.pumpWidget(_host(MeetingCenterPage(app: app)));
    await tester.pumpAndSettle();
    await tester.tap(find.text('往期会议'));
    await tester.pumpAndSettle();
    expect(find.text('已取消'), findsOneWidget);
    expect(find.text('邀请'), findsNothing);
    expect(find.text('开始会议'), findsNothing);
    expect(find.text('进入会议'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'confirmed cancellation uses the legacy POST contract and raw list id',
    (tester) async {
      var cancelled = false;
      final raw = {..._meeting, 'id': 41}..remove('meeting_id');
      final fixture = ApiFixture((request) {
        if (request.path.endsWith('/config')) return ok({'permissions': {}});
        if (request.path.endsWith('/schedule/cancel')) {
          expect(request.method, 'POST');
          expect(request.contentType, 'application/json');
          expect(request.data, {'meeting_id': '41', 'id': '41'});
          cancelled = true;
          return ok({..._meeting, 'status': 'cancelled'});
        }
        expect(request.path, endsWith('/meeting/my-rooms'));
        return ok({
          'data': [
            {...raw, if (cancelled) 'status': 'cancelled'},
          ],
        });
      });
      final app = await _app(fixture);
      await tester.pumpWidget(_host(MeetingCenterPage(app: app)));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.byTooltip('会议更多操作'));
      await tester.tap(find.byTooltip('会议更多操作'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('取消预约'));
      await tester.pumpAndSettle();
      expect(
        fixture.adapter.requests.where((request) => request.method == 'POST'),
        isEmpty,
      );
      await tester.tap(find.text('确认'));
      await tester.pumpAndSettle();
      expect(
        fixture.adapter.requests.where((request) => request.method == 'POST'),
        hasLength(1),
      );
      await tester.ensureVisible(find.text('往期会议'));
      await tester.tap(find.text('往期会议'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('已取消'));
      expect(find.text('已取消'), findsOneWidget);
      expect(find.text('待开始'), findsNothing);
      expect(find.text('邀请'), findsNothing);
      expect(app.meetingActive, false);
    },
  );

  testWidgets(
    'failed cancellation retains scheduled state and never auto-retries',
    (tester) async {
      final fixture = ApiFixture((request) {
        if (request.path.endsWith('/config')) return ok({'permissions': {}});
        if (request.path.endsWith('/schedule/cancel')) {
          expect(request.data, {'meeting_id': '41', 'id': '41'});
          return reply({'code': 400, 'msg': 'Invalid parameters'});
        }
        return ok({
          'data': [_meeting],
        });
      });
      final app = await _app(fixture);
      await tester.pumpWidget(_host(MeetingCenterPage(app: app)));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.byTooltip('会议更多操作'));
      await tester.tap(find.byTooltip('会议更多操作'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('取消预约'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('确认'));
      await tester.pumpAndSettle();
      expect(
        fixture.adapter.requests.where((request) => request.method == 'POST'),
        hasLength(1),
      );
      expect(find.text('待开始'), findsOneWidget);
      expect(find.text('已取消'), findsNothing);
      expect(find.textContaining('参数无效'), findsOneWidget);
    },
  );

  testWidgets(
    'late native invitation cannot open recipient picker after account change',
    (tester) async {
      final fixture = ApiFixture(
        (request) => request.path.endsWith('/config')
            ? ok({'permissions': {}})
            : ok({
                'data': [_meeting],
              }),
      );
      final app = await _app(fixture);
      final created = Completer<String>();
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
            app.im.sdk.channel,
            (call) => created.future,
          );
      await tester.pumpWidget(_host(MeetingCenterPage(app: app)));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('邀请'));
      await tester.tap(find.text('邀请'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('发送给好友或群'));
      await tester.pumpAndSettle();
      await fixture.vault.clear();
      await fixture.vault.save(session(user: 'new-user'));
      created.complete(
        jsonEncode({'clientMsgID': 'old-invite', 'contentType': 110}),
      );
      await tester.pumpAndSettle();
      expect(find.byType(SessionInvitePage), findsNothing);
      expect(app.meetingActive, false);
    },
  );
}
