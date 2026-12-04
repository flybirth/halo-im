import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_openim_sdk/flutter_openim_sdk.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:linkx_flutter/im/chat_controller.dart';
import 'package:linkx_flutter/im/openim_service.dart';

import 'support/fakes.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late OpenImService im;
  late ChatController chat;
  final conversation = ConversationInfo(
    conversationID: 'si_peer_self',
    conversationType: 1,
    userID: 'peer',
  );
  setUp(() {
    im = OpenImService(ApiFixture((_) => ok()).origins, 2)
      ..ready = true
      ..userId = 'self';
    chat = ChatController(im, conversation);
  });
  tearDown(() async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(im.sdk.channel, null);
    chat.dispose();
    await im.messages.close();
    await im.invalidations.close();
    await im.uploadProgress.close();
    im.dispose();
  });
  test('rapid double send creates only one native message and preserves legacy push fields', () async {
    final creating = Completer<void>();
    var creates = 0;
    var sends = 0;
    var queued = 0;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(im.sdk.channel, (call) async {
          if (call.method == 'createTextMessage') {
            creates++;
            await creating.future;
            return jsonEncode({
              'clientMsgID': 'message-one',
              'contentType': 101,
              'textElem': {'content': 'hello'},
              'sendTime': 10,
            });
          }
          if (call.method == 'sendMessage') {
            sends++;
            final data = call.arguments as Map;
            expect(data['userID'], 'peer');
            expect(data['groupID'], '');
            final push = data['offlinePushInfo'] as Map;
            expect(push['iOSPushSound'], 'linkx-message.wav');
            expect(jsonDecode(push['ex'] as String), {
              'conversationID': 'si_peer_self',
              'conversationType': 1,
              'userID': 'peer',
              'groupID': '',
            });
            return jsonEncode({
              ...Map<String, dynamic>.from(data['message'] as Map),
              'status': 2,
            });
          }
          return null;
        });
    final first = chat.sendText('hello', onQueued: () => queued++);
    await expectLater(
      chat.sendText('hello', onQueued: () => queued++),
      throwsStateError,
    );
    creating.complete();
    await first;
    expect(creates, 1);
    expect(sends, 1);
    expect(queued, 1);
    expect(chat.items.length, 1);
    expect(chat.sending, isFalse);
  });
  test(
    'voice enters local queue before ACK and preserves original codec fields',
    () async {
      final nativeSend = Completer<void>();
      final started = Completer<void>();
      var queued = 0;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(im.sdk.channel, (call) async {
            if (call.method == 'createSoundMessageFromFullPath') {
              final data = call.arguments as Map;
              expect(data['soundPath'], '/fixture/voice.m4a');
              expect(data['duration'], 7);
              return jsonEncode({
                'clientMsgID': 'voice-one',
                'contentType': 103,
                'soundElem': {'soundPath': '/fixture/voice.m4a', 'duration': 7},
                'sendTime': 10,
              });
            }
            if (call.method == 'sendMessage') {
              started.complete();
              await nativeSend.future;
              throw PlatformException(code: 'network');
            }
            return null;
          });
      final sending = chat.sendVoice(
        '/fixture/voice.m4a',
        7,
        onQueued: () => queued++,
      );
      final failure = expectLater(sending, throwsA(isA<PlatformException>()));
      await started.future;
      expect(queued, 1);
      expect(chat.items.single.clientMsgID, 'voice-one');
      expect(chat.items.single.soundElem?.soundPath, '/fixture/voice.m4a');
      expect(chat.sending, isFalse);
      expect(chat.isPending(chat.items.single), isTrue);
      nativeSend.complete();
      await failure;
      expect(queued, 1);
      expect(chat.failed, contains('voice-one'));
      expect(chat.sending, isFalse);
    },
  );
  test(
    'file keeps legacy fields, enters queue before ACK and retries same ID',
    () async {
      final nativeSend = Completer<void>();
      final started = Completer<void>();
      var creates = 0, sends = 0, queued = 0;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(im.sdk.channel, (call) async {
            if (call.method == 'createFileMessageFromFullPath') {
              creates++;
              final data = call.arguments as Map;
              expect(data['filePath'], '/fixture/file-copy.pdf');
              expect(data['fileName'], '会议资料.pdf');
              return jsonEncode({
                'clientMsgID': 'file-one',
                'contentType': 105,
                'fileElem': {
                  'filePath': '/fixture/file-copy.pdf',
                  'fileName': '会议资料.pdf',
                },
                'sendTime': 10,
              });
            }
            if (call.method == 'sendMessage') {
              sends++;
              if (sends == 1) {
                started.complete();
                await nativeSend.future;
                throw PlatformException(
                  code: '10005',
                  message: 'Post "https://im.example.test/object/auth_sign": unexpected EOF',
                );
              }
              return jsonEncode({
                ...((call.arguments as Map)['message'] as Map),
                'status': 2,
              });
            }
            return null;
          });
      final sending = chat.sendFile(
        '/fixture/file-copy.pdf',
        '会议资料.pdf',
        onQueued: () => queued++,
      );
      final failure = expectLater(sending, throwsA(isA<PlatformException>()));
      await started.future;
      expect(queued, 1);
      expect(chat.items.single.fileElem?.fileName, '会议资料.pdf');
      expect(chat.sending, isFalse);
      expect(chat.isPending(chat.items.single), isTrue);
      nativeSend.complete();
      await failure;
      expect(chat.failed, contains('file-one'));
      await chat.send(chat.items.single);
      expect(chat.items.single.clientMsgID, 'file-one');
      expect(chat.failed, isEmpty);
      expect(creates, 1);
      expect(sends, 2);
    },
  );
  test('failed send retries same client message id rather than constructing a duplicate', () async {
    var sends = 0;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(im.sdk.channel, (call) async {
          if (call.method == 'createTextMessage') {
            return jsonEncode({
              'clientMsgID': 'same-id',
              'contentType': 101,
              'sendTime': 10,
            });
          }
          if (call.method == 'sendMessage') {
            sends++;
            if (sends == 1) throw PlatformException(code: 'network');
            return jsonEncode({
              ...((call.arguments as Map)['message'] as Map),
              'status': 2,
            });
          }
          return null;
        });
    await expectLater(
      chat.sendText('hello'),
      throwsA(isA<PlatformException>()),
    );
    expect(chat.failed, contains('same-id'));
    await chat.send(chat.items.single);
    expect(chat.items.single.clientMsgID, 'same-id');
    expect(chat.failed, isEmpty);
    expect(sends, 2);
  });
  test('refreshed history removes deleted entries while preserving failed local sends', () async {
    chat.items = [
      Message(clientMsgID: 'deleted', sendTime: 20),
      Message(clientMsgID: 'old-page', sendTime: 1),
      Message(clientMsgID: 'failed', sendTime: 30),
    ];
    chat.failed.add('failed');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(im.sdk.channel, (call) async {
          if (call.method == 'getAdvancedHistoryMessageList') {
            return jsonEncode({
              'errCode': 0,
              'isEnd': true,
              'messageList': [
                {'clientMsgID': 'kept', 'sendTime': 10},
              ],
            });
          }
          return null;
        });
    await chat.load();
    expect(chat.items.map((m) => m.clientMsgID), [
      'old-page',
      'kept',
      'failed',
    ]);
  });
  test('attachment progress stays pending until server ACK and is scoped to this send', () async {
    final nativeSend = Completer<void>();
    final started = Completer<void>();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(im.sdk.channel, (call) async {
          if (call.method == 'sendMessage') {
            started.complete();
            await nativeSend.future;
            return jsonEncode({
              ...((call.arguments as Map)['message'] as Map),
              'status': 2,
            });
          }
          return null;
        });
    final message = Message.fromJson({
      'clientMsgID': 'upload',
      'contentType': 104,
    });
    final sending = chat.send(message);
    await started.future;
    Future<void> progress(
      String id,
      int percent, {
      String userId = 'self',
      int epoch = 0,
    }) async {
      im.uploadProgress.add(
        MessageUploadProgress(
          userId: userId,
          sessionEpoch: epoch,
          clientMsgId: id,
          percent: percent,
        ),
      );
      await Future<void>.delayed(Duration.zero);
    }

    await progress('another-conversation', 60);
    await progress('upload', 70, userId: 'other-account');
    await progress('upload', 80, epoch: -1);
    expect(chat.attachmentProgress(message), isNull);
    await progress('upload', -5);
    expect(chat.attachmentProgress(message), 0);
    await progress('upload', 48);
    expect(chat.pendingLabel(message), '上传中 48%');
    await progress('upload', 130);
    expect(chat.pendingLabel(message), '上传完成，发送中');
    expect(chat.sending, isFalse);
    expect(chat.isPending(message), isTrue);
    nativeSend.complete();
    await sending;
    expect(chat.attachmentProgress(message), isNull);
    expect(chat.pendingLabel(message), isNull);
    await progress('upload', 90);
    expect(chat.attachmentProgress(message), isNull);
  });
  test(
    'failed attachment retry clears old progress and waits for a fresh ACK',
    () async {
      var sends = 0;
      final started = Completer<void>();
      final retry = Completer<void>();
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(im.sdk.channel, (call) async {
            if (call.method == 'sendMessage') {
              sends++;
              if (sends == 1) {
                im.uploadProgress.add(
                  MessageUploadProgress(
                    userId: 'self',
                    sessionEpoch: im.sessionEpoch,
                    clientMsgId: 'file',
                    percent: 99,
                  ),
                );
                await Future<void>.delayed(Duration.zero);
                throw PlatformException(
                  code: '10005',
                  message: 'Post "https://im.example.test/object/auth_sign": unexpected EOF',
                );
              }
              started.complete();
              await retry.future;
              return jsonEncode({
                ...((call.arguments as Map)['message'] as Map),
                'status': 2,
              });
            }
            return null;
          });
      final message = Message.fromJson({
        'clientMsgID': 'file',
        'contentType': 105,
      });
      await expectLater(chat.send(message), throwsA(isA<PlatformException>()));
      expect(chat.failed, contains('file'));
      expect(chat.attachmentProgress(message), isNull);
      final pending = chat.send(message);
      await started.future;
      expect(chat.attachmentProgress(message), isNull);
      expect(chat.pendingLabel(message), '发送中');
      retry.complete();
      await pending;
      expect(chat.failed, isEmpty);
      expect(sends, 2);
    },
  );
  test(
    'account switch during message creation never sends under the new account',
    () async {
      final started = Completer<void>();
      final created = Completer<void>();
      var sends = 0;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(im.sdk.channel, (call) async {
            if (call.method == 'createTextMessage') {
              started.complete();
              await created.future;
              return jsonEncode({'clientMsgID': 'stale', 'contentType': 101});
            }
            if (call.method == 'sendMessage') sends++;
            return null;
          });
      final pending = chat.sendText('old account draft');
      final failed = expectLater(pending, throwsStateError);
      await started.future;
      await im.disconnect();
      im
        ..userId = 'replacement'
        ..ready = true;
      created.complete();
      await failed;
      expect(sends, 0);
      expect(chat.items, isEmpty);
      await expectLater(chat.sendText('old route'), throwsStateError);
    },
  );
  test(
    'same-user reconnect invalidates old history requests and progress events',
    () async {
      final loaded = Completer<void>();
      final started = Completer<void>();
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(im.sdk.channel, (call) async {
            if (call.method == 'getAdvancedHistoryMessageList') {
              started.complete();
              await loaded.future;
              return jsonEncode({
                'errCode': 0,
                'isEnd': true,
                'messageList': [
                  {'clientMsgID': 'old-history', 'sendTime': 10},
                ],
              });
            }
            return null;
          });
      final loading = chat.load();
      await started.future;
      await im.disconnect();
      im
        ..userId = 'self'
        ..ready = true;
      loaded.complete();
      await loading;
      im.messages.add(
        Message(
          clientMsgID: 'new-session',
          sendID: 'peer',
          recvID: 'self',
          contentType: 101,
        ),
      );
      await Future<void>.delayed(Duration.zero);
      expect(chat.items, isEmpty);
    },
  );
  test('token repair preserves the active chat while explicit logout invalidates it', () async {
    await im.disconnect(preserveSession: true);
    im
      ..userId = 'self'
      ..ready = true;
    im.messages.add(
      Message(
        clientMsgID: 'after-repair',
        sendID: 'peer',
        recvID: 'self',
        contentType: 101,
      ),
    );
    await Future<void>.delayed(Duration.zero);
    expect(chat.items.single.clientMsgID, 'after-repair');
    await im.disconnect();
    im
      ..userId = 'self'
      ..ready = true;
    im.messages.add(
      Message(
        clientMsgID: 'after-login',
        sendID: 'peer',
        recvID: 'self',
        contentType: 101,
      ),
    );
    await Future<void>.delayed(Duration.zero);
    expect(chat.items.single.clientMsgID, 'after-repair');
  });
}
