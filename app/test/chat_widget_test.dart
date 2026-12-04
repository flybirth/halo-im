import 'dart:convert';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_openim_sdk/flutter_openim_sdk.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:linkx_flutter/app_controller.dart';
import 'package:linkx_flutter/core/file_send_fence.dart';
import 'package:linkx_flutter/im/openim_service.dart';
import 'package:linkx_flutter/theme.dart';
import 'package:linkx_flutter/ui/chat_page.dart';
import 'package:linkx_flutter/ui/file_attachment_page.dart';

import 'support/fakes.dart';

class _CancelledFilePicker extends FilePickerPlatform {
  int picks = 0;
  @override
  Future<PlatformFile?> pickFile({
    String? dialogTitle,
    String? initialDirectory,
    FileType type = FileType.any,
    List<String>? allowedExtensions,
    Function(FilePickerStatus)? onFileLoading,
    int compressionQuality = 0,
    AndroidOptions androidOptions = const AndroidOptions(),
    DarwinOptions darwinOptions = const DarwinOptions(),
    WindowsOptions windowsOptions = const WindowsOptions(),
    LinuxOptions linuxOptions = const LinuxOptions(),
    WebOptions webOptions = const WebOptions(),
  }) async {
    picks++;
    return null;
  }
}

void main() {
  testWidgets('history failed file offers retry after page restart', (
    tester,
  ) async {
    final fixture = ApiFixture((_) => ok());
    final im = OpenImService(fixture.origins, 2)
      ..ready = true
      ..userId = 'self';
    final app = AppController(api: fixture.api, vault: fixture.vault, im: im);
    final conversation = ConversationInfo(
      conversationID: 'si_peer_self',
      userID: 'peer',
      conversationType: 1,
      showName: '测试会话',
    );
    final failedFile = <String, dynamic>{
      'clientMsgID': 'persisted-failure',
      'contentType': 105,
      'sendID': 'self',
      'recvID': 'peer',
      'sessionType': 1,
      'status': 3,
      'sendTime': DateTime.now().millisecondsSinceEpoch,
      'fileElem': {
        'filePath': '/fixture/persisted.txt',
        'fileName': '恢复测试.txt',
        // Historical records can lack upload metadata. This widget fixture
        // exercises manual retry identity, not automatic upload recovery or
        // real filesystem IO (covered by the recovery controller tests).
      },
    };
    var sends = 0;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(im.sdk.channel, (call) async {
          if (call.method == 'getAdvancedHistoryMessageList') {
            return jsonEncode({
              'errCode': 0,
              'isEnd': true,
              'messageList': [failedFile],
            });
          }
          if (call.method == 'sendMessage') {
            sends++;
            final message = (call.arguments as Map)['message'] as Map;
            expect(message['clientMsgID'], 'persisted-failure');
            expect(
              (message['fileElem'] as Map)['filePath'],
              '/fixture/persisted.txt',
            );
            return jsonEncode({...message, 'status': 2});
          }
          if (call.method == 'setMessageLocalEx') {
            final arguments = call.arguments as Map;
            expect(arguments['conversationID'], 'si_peer_self');
            expect(arguments['clientMsgID'], 'persisted-failure');
            failedFile['localEx'] = arguments['localEx'];
          }
          return null;
        });
    addTearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(im.sdk.channel, null);
      im.dispose();
    });
    await tester.pumpWidget(
      MaterialApp(
        theme: LinkxTheme.light,
        home: ChatPage(app: app, conversation: conversation),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byTooltip('重试发送'), findsOneWidget);
    expect(find.widgetWithText(TextButton, '重试'), findsOneWidget);
    expect(find.text('发送失败'), findsOneWidget);
    await tester.tap(find.widgetWithText(TextButton, '重试'));
    await tester.pumpAndSettle();
    expect(sends, 1);
    expect(find.byTooltip('重试发送'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  for (final historyRefresh in ['missing', 'stale_failed']) {
    testWidgets(
      'uncertain file stays retryable after $historyRefresh history and restart at 320px 2x text',
      (tester) async {
        const size = Size(320, 640);
        tester.view.physicalSize = size;
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        final fixture = ApiFixture((_) => ok());
        final im = OpenImService(fixture.origins, 2)
          ..ready = true
          ..userId = 'self';
        final app = AppController(
          api: fixture.api,
          vault: fixture.vault,
          im: im,
        );
        final conversation = ConversationInfo(
          conversationID: 'si_peer_self',
          userID: 'peer',
          conversationType: 1,
          showName: '测试会话',
        );
        final original = <String, dynamic>{
          'clientMsgID': 'uncertain-file',
          'contentType': 105,
          'sendID': 'self',
          'recvID': 'peer',
          'sessionType': 1,
          'status': 3,
          'sendTime': DateTime.now().millisecondsSinceEpoch,
          'localEx': '{"draft":"preserve-local-metadata"}',
          'fileElem': {
            'filePath': '/fixture/uncertain.txt',
            'fileName': '需要确认结果的测试文件.txt',
          },
        };
        var persisted = Map<String, dynamic>.from(original);
        var refresh = 'persisted';
        var sends = 0;
        var historyReads = 0;
        var localWrites = 0;
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(im.sdk.channel, (call) async {
              if (call.method == 'getAdvancedHistoryMessageList') {
                historyReads++;
                return jsonEncode({
                  'errCode': 0,
                  'isEnd': true,
                  'messageList': switch (refresh) {
                    'missing' => <Object>[],
                    'stale_failed' => [original],
                    _ => [persisted],
                  },
                });
              }
              if (call.method == 'setMessageLocalEx') {
                localWrites++;
                final arguments = call.arguments as Map;
                expect(arguments['conversationID'], 'si_peer_self');
                expect(arguments['clientMsgID'], 'uncertain-file');
                persisted['localEx'] = arguments['localEx'];
                return null;
              }
              if (call.method == 'sendMessage') {
                sends++;
                final message = Map<String, dynamic>.from(
                  (call.arguments as Map)['message'] as Map,
                );
                expect(message['clientMsgID'], 'uncertain-file');
                expect(
                  FileSendFence.contains(message['localEx'] as String?),
                  isTrue,
                );
                // Model an existing native row that retained its local fence.
                // Returning a non-ACK status must never authorize another send.
                persisted = {...message, 'status': 3};
                return jsonEncode({...message, 'status': 1});
              }
              return null;
            });
        addTearDown(() {
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
              .setMockMethodCallHandler(im.sdk.channel, null);
          im.dispose();
        });
        Future<void> render() => tester.pumpWidget(
          MaterialApp(
            theme: LinkxTheme.light,
            home: MediaQuery(
              data: const MediaQueryData(
                size: size,
                textScaler: TextScaler.linear(2),
              ),
              child: ChatPage(app: app, conversation: conversation),
            ),
          ),
        );
        void expectUncertain() {
          expect(find.text('发送失败'), findsWidgets);
          expect(find.textContaining('待确认'), findsNothing);
          expect(find.widgetWithText(TextButton, '刷新'), findsNothing);
          expect(find.byTooltip('重试发送'), findsOneWidget);
          expect(find.widgetWithText(TextButton, '重试'), findsOneWidget);
          expect(sends, 1);
          expect(tester.takeException(), isNull);
        }

        await render();
        await tester.pumpAndSettle();
        expect(find.widgetWithText(TextButton, '重试'), findsOneWidget);
        expect(tester.takeException(), isNull);
        await tester.tap(find.widgetWithText(TextButton, '重试'));
        await tester.pumpAndSettle();
        expect(localWrites, 1);
        expect(FileSendFence.contains(persisted['localEx'] as String?), isTrue);
        expect(
          FileSendFence.restore(persisted['localEx'] as String?),
          original['localEx'],
        );
        expectUncertain();

        refresh = historyRefresh;
        final beforeRefresh = historyReads;
        await tester.pumpWidget(const SizedBox());
        await tester.pump();
        await render();
        await tester.pumpAndSettle();
        expect(find.textContaining('待确认'), findsNothing);
        expect(find.widgetWithText(TextButton, '刷新'), findsNothing);
        if (historyRefresh == 'stale_failed') expectUncertain();
        expect(historyReads, greaterThan(beforeRefresh));
        expect(localWrites, 1);

        await tester.pumpWidget(const SizedBox());
        await tester.pump();
        refresh = 'persisted';
        await render();
        await tester.pumpAndSettle();
        expectUncertain();
        expect(localWrites, 1);

        persisted['status'] = 2;
        await tester.pumpWidget(const SizedBox());
        await tester.pump();
        await render();
        await tester.pumpAndSettle();
        expect(find.textContaining('待确认'), findsNothing);
        expect(find.widgetWithText(TextButton, '刷新'), findsNothing);
        expect(find.widgetWithText(TextButton, '重试'), findsNothing);
        expect(find.text('发送失败'), findsNothing);
        expect(sends, 1);
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox());
        await tester.pump();
      },
    );
  }

  test('chat time labels distinguish today, yesterday and previous years', () {
    final now = DateTime(2026, 10, 19, 20);
    expect(
      chatTimeLabel(
        DateTime(2026, 10, 19, 9, 5).millisecondsSinceEpoch,
        now: now,
      ),
      '09:05',
    );
    expect(
      chatTimeLabel(
        DateTime(2026, 10, 18, 9, 5).millisecondsSinceEpoch,
        now: now,
      ),
      '昨天 09:05',
    );
    expect(
      chatTimeLabel(
        DateTime(2025, 10, 18, 9, 5).millisecondsSinceEpoch,
        now: now,
      ),
      '2025年10月18日 09:05',
    );
  });

  for (final size in [const Size(320, 640), const Size(390, 844)]) {
    testWidgets(
      'chat preserves composer and attachment actions with keyboard and large text $size',
      (tester) async {
        tester.view.physicalSize = size;
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        final fixture = ApiFixture(
          (request) => request.path.endsWith('/group/get_full_join_group_ids')
              ? reply({
                  'errCode': 0,
                  'data': {
                    'equal': false,
                    'groupIDs': ['group'],
                  },
                })
              : ok(),
        );
        // The real authenticated page always has matching business and IM owners.
        fixture.vault.session = session(user: 'self');
        final im = OpenImService(fixture.origins, 2, imToken: () => 'im-token')
          ..ready = true
          ..userId = 'self';
        final app = AppController(
          api: fixture.api,
          vault: fixture.vault,
          im: im,
        );
        final conversation = ConversationInfo(
          conversationID: 'group-test',
          groupID: 'group',
          conversationType: 3,
          showName: '设计讨论与很长的测试群聊名称',
        );
        final timestamp = DateTime(2026, 10, 19, 9, 5).millisecondsSinceEpoch;
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(im.sdk.channel, (call) async {
              if (call.method == 'getGroupsInfo') {
                return jsonEncode([
                  {'groupID': 'group', 'status': 0},
                ]);
              }
              if (call.method == 'getAdvancedHistoryMessageList') {
                return jsonEncode({
                  'errCode': 0,
                  'isEnd': true,
                  'messageList': [
                    {
                      'clientMsgID': 'incoming',
                      'contentType': 101,
                      'sendID': 'peer',
                      'senderNickname': '很长的测试昵称',
                      'groupID': 'group',
                      'sendTime': timestamp,
                      'textElem': {'content': '这是一条用于确认消息布局和换行的测试消息。'},
                    },
                    {
                      'clientMsgID': 'outgoing',
                      'contentType': 101,
                      'sendID': 'self',
                      'groupID': 'group',
                      'sendTime': timestamp + 1000,
                      'status': 2,
                      'textElem': {'content': '收到，我来确认。'},
                    },
                  ],
                });
              }
              return null;
            });
        addTearDown(() {
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
              .setMockMethodCallHandler(im.sdk.channel, null);
          im.dispose();
        });
        Future<void> render(double keyboard) => tester.pumpWidget(
          MaterialApp(
            theme: LinkxTheme.light,
            home: MediaQuery(
              data: MediaQueryData(
                size: size,
                textScaler: const TextScaler.linear(1.5),
                viewInsets: EdgeInsets.only(bottom: keyboard),
                viewPadding: const EdgeInsets.only(bottom: 24),
                padding: EdgeInsets.only(bottom: keyboard == 0 ? 24 : 0),
              ),
              child: ChatPage(app: app, conversation: conversation),
            ),
          ),
        );
        await render(0);
        await tester.pumpAndSettle();
        expect(find.text('收到，我来确认。'), findsOneWidget);
        expect(tester.takeException(), isNull);
        IconButton send() => tester.widget<IconButton>(
          find.widgetWithIcon(IconButton, Icons.arrow_upward_rounded),
        );
        expect(find.byTooltip('发送'), findsNothing);
        await tester.longPress(find.text('收到，我来确认。'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('引用回复'));
        await tester.pumpAndSettle();
        expect(find.text('回复：收到，我来确认。'), findsOneWidget);
        await tester.enterText(find.byType(TextField), '需要保留的输入内容\n第二行');
        await render(240);
        await tester.pumpAndSettle();
        expect(send().onPressed, isNotNull);
        final sendRect = tester.getRect(find.byTooltip('发送'));
        expect(sendRect.bottom, lessThanOrEqualTo(size.height - 240));
        expect(sendRect.width, greaterThanOrEqualTo(48));
        expect(sendRect.height, greaterThanOrEqualTo(48));
        expect(find.byTooltip('语音消息'), findsOneWidget);
        expect(tester.takeException(), isNull);
        await tester.tap(find.byTooltip('添加附件'));
        await tester.pumpAndSettle();
        expect(find.text('更多功能'), findsOneWidget);
        expect(find.text('@群成员'), findsOneWidget);
        expect(find.text('相册图片'), findsOneWidget);
        final grid = find.byKey(const ValueKey('chat-attachment-grid'));
        await tester.drag(grid, const Offset(0, -280));
        await tester.pumpAndSettle();
        expect(find.text('拍摄视频'), findsOneWidget);
        expect(find.text('文件'), findsOneWidget);
        expect(tester.takeException(), isNull);
        final fileRect = tester.getRect(
          find.byKey(const ValueKey('attachment-file')),
        );
        expect(fileRect.width, greaterThanOrEqualTo(48));
        expect(fileRect.height, greaterThanOrEqualTo(48));
        await tester.tap(find.byTooltip('关闭附件面板'));
        await tester.pumpAndSettle();
        expect(find.text('更多功能'), findsNothing);
        expect(
          tester.widget<TextField>(find.byType(TextField)).controller!.text,
          '需要保留的输入内容\n第二行',
        );
        expect(find.text('回复：收到，我来确认。'), findsOneWidget);
        expect(tester.takeException(), isNull);
        await render(0);
        await tester.tap(find.byTooltip('语音消息'));
        await tester.pumpAndSettle();
        expect(find.text('开始录音'), findsNothing);
        expect(find.byType(BottomSheet), findsNothing);
        expect(find.byTooltip('切换文字'), findsOneWidget);
        expect(find.byType(TextField), findsNothing);
        await tester.tap(find.byTooltip('切换文字'));
        await tester.pumpAndSettle();
        expect(
          tester.widget<TextField>(find.byType(TextField)).controller!.text,
          '需要保留的输入内容\n第二行',
        );
        expect(find.text('回复：收到，我来确认。'), findsOneWidget);
        expect(tester.takeException(), isNull);
        final previousPicker = FilePickerPlatform.instance;
        final picker = _CancelledFilePicker();
        FilePickerPlatform.instance = picker;
        addTearDown(() => FilePickerPlatform.instance = previousPicker);
        await tester.tap(find.byTooltip('添加附件'));
        await tester.pumpAndSettle();
        await tester.drag(
          find.byKey(const ValueKey('chat-attachment-grid')),
          const Offset(0, -280),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('attachment-file')));
        await tester.pumpAndSettle();
        expect(find.byType(FileAttachmentPage), findsOneWidget);
        expect(picker.picks, 1);
        await tester.pageBack();
        await tester.pumpAndSettle();
        expect(
          tester.widget<TextField>(find.byType(TextField)).controller!.text,
          '需要保留的输入内容\n第二行',
        );
        expect(find.text('回复：收到，我来确认。'), findsOneWidget);
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox());
        await tester.pump();
      },
    );
  }
}
