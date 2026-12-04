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
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  (OpenImService, ChatController) fixture({
    void Function(Map<String, Object>)? diagnosticSink,
  }) {
    final im = OpenImService(ApiFixture((_) => ok()).origins, 2)
      ..ready = true
      ..userId = 'self';
    final chat = ChatController(
      im,
      ConversationInfo(
        conversationID: 'si_peer_self',
        conversationType: 1,
        userID: 'peer',
      ),
      diagnosticSink: diagnosticSink,
    );
    return (im, chat);
  }

  Future<void> release(OpenImService im, ChatController chat) async {
    messenger.setMockMethodCallHandler(im.sdk.channel, null);
    chat.dispose();
    await im.messages.close();
    await im.invalidations.close();
    await im.uploadProgress.close();
    im.dispose();
  }

  test(
    'SDK stream errors are handled without escaping as async exceptions',
    () async {
      final escaped = <Object>[];
      final done = Completer<void>();
      String? error;
      runZonedGuarded(() async {
        final (im, chat) = fixture();
        im.messages.addError(StateError('fixture message stream'));
        im.invalidations.addError(StateError('fixture history stream'));
        im.uploadProgress.addError(StateError('fixture progress stream'));
        await Future<void>.delayed(Duration.zero);
        error = chat.error;
        await release(im, chat);
        done.complete();
      }, (error, _) => escaped.add(error));
      await done.future;
      expect(escaped, isEmpty);
      expect(error, isNotNull);
    },
  );

  test(
    'SDK-persisted failed file remains retryable after controller restart',
    () async {
      final events = <Map<String, Object>>[];
      final (im, chat) = fixture(diagnosticSink: events.add);
      addTearDown(() => release(im, chat));
      final message = Message.fromJson({
        'clientMsgID': 'persisted-failed',
        'contentType': 105,
        'status': 3,
        'sendID': 'self',
        'recvID': 'peer',
        'fileElem': {'filePath': '/fixture/owned.txt', 'fileName': 'test.txt'},
      });
      chat.items = [message];
      expect(chat.failed, isEmpty);
      expect(chat.isFailed(message), isTrue);
      var sends = 0;
      messenger.setMockMethodCallHandler(im.sdk.channel, (call) async {
        if (call.method == 'setMessageLocalEx') return null;
        expect(call.method, 'sendMessage');
        sends++;
        final sent = (call.arguments as Map)['message'] as Map;
        expect(sent['clientMsgID'], 'persisted-failed');
        expect((sent['fileElem'] as Map)['filePath'], '/fixture/owned.txt');
        return jsonEncode({...sent, 'status': 2});
      });
      await chat.retryFailed(message);
      expect(sends, 1);
      expect(chat.items, hasLength(1));
      expect(chat.isFailed(chat.items.single), isFalse);
      expect(events.last['retry'], isTrue);
      expect(events.last['outcome'], 'success');
    },
  );

  test(
    'received, foreign-conversation and anonymous failures cannot be retried',
    () async {
      final (im, chat) = fixture();
      addTearDown(() => release(im, chat));
      var sends = 0;
      messenger.setMockMethodCallHandler(im.sdk.channel, (call) async {
        if (call.method == 'sendMessage') sends++;
        return null;
      });
      for (final value in [
        Message(
          clientMsgID: 'received',
          sendID: 'peer',
          recvID: 'self',
          status: 3,
        ),
        Message(
          clientMsgID: 'other',
          sendID: 'self',
          recvID: 'other',
          status: 3,
        ),
        Message(sendID: 'self', recvID: 'peer', status: 3),
      ]) {
        chat.items = [value];
        expect(chat.isFailed(value), isFalse);
        await expectLater(chat.retryFailed(value), throwsStateError);
      }
      expect(sends, 0);
      expect(chat.sending, isFalse);
    },
  );

  test(
    'late successful incoming message clears failure and blocks stale retry',
    () async {
      final (im, chat) = fixture();
      addTearDown(() => release(im, chat));
      final stale = Message(
        clientMsgID: 'late-ack',
        sendID: 'self',
        recvID: 'peer',
        status: 3,
      );
      chat.items = [stale];
      chat.failed.add('late-ack');
      var sends = 0;
      messenger.setMockMethodCallHandler(im.sdk.channel, (call) async {
        if (call.method == 'sendMessage') sends++;
        return null;
      });
      im.messages.add(
        Message(
          clientMsgID: 'late-ack',
          sendID: 'self',
          recvID: 'peer',
          status: 2,
        ),
      );
      await Future<void>.delayed(Duration.zero);
      expect(chat.failed, isEmpty);
      expect(chat.isFailed(chat.items.single), isFalse);
      await expectLater(chat.retryFailed(stale), throwsStateError);
      expect(sends, 0);
    },
  );

  test(
    'successful history is authoritative over the local failure marker',
    () async {
      final (im, chat) = fixture();
      addTearDown(() => release(im, chat));
      final stale = Message(
        clientMsgID: 'history-ack',
        sendID: 'self',
        recvID: 'peer',
        status: 3,
      );
      chat.items = [stale];
      chat.failed.add('history-ack');
      var sends = 0;
      messenger.setMockMethodCallHandler(im.sdk.channel, (call) async {
        if (call.method == 'sendMessage') sends++;
        if (call.method == 'getAdvancedHistoryMessageList') {
          return jsonEncode({
            'errCode': 0,
            'isEnd': true,
            'messageList': [
              {...stale.toJson(), 'status': 2},
            ],
          });
        }
        return null;
      });
      await chat.load();
      expect(chat.failed, isEmpty);
      expect(chat.items.single.status, 2);
      expect(chat.isFailed(chat.items.single), isFalse);
      await expectLater(chat.retryFailed(stale), throwsStateError);
      expect(sends, 0);
    },
  );

  test(
    'successful or removed current messages reject stale retry references',
    () async {
      final (im, chat) = fixture();
      addTearDown(() => release(im, chat));
      final stale = Message(
        clientMsgID: 'stale-reference',
        sendID: 'self',
        recvID: 'peer',
        status: 3,
      );
      final acknowledged = Message.fromJson({...stale.toJson(), 'status': 2});
      chat.items = [acknowledged];
      chat.failed.add('stale-reference');
      var sends = 0;
      messenger.setMockMethodCallHandler(im.sdk.channel, (call) async {
        if (call.method == 'sendMessage') sends++;
        return null;
      });
      expect(chat.isFailed(acknowledged), isFalse);
      await expectLater(chat.retryFailed(stale), throwsStateError);
      chat.items = [];
      await expectLater(chat.retryFailed(stale), throwsStateError);
      expect(sends, 0);
    },
  );

  test('retry resolves the latest same-ID failed message and remains single-flight', () async {
    final (im, chat) = fixture();
    addTearDown(() => release(im, chat));
    final stale = Message.fromJson({
      'clientMsgID': 'latest-failed',
      'contentType': 105,
      'sendID': 'self',
      'recvID': 'peer',
      'status': 3,
      'fileElem': {'filePath': '/fixture/old.txt', 'fileName': 'test.txt'},
    });
    final latest = Message.fromJson({
      ...stale.toJson(),
      'fileElem': {
        'filePath': '/fixture/current.txt',
        'fileName': 'test.txt',
        'uuid': 'current-upload',
      },
    });
    chat.items = [stale];
    final started = Completer<void>();
    final ack = Completer<void>();
    var sends = 0;
    messenger.setMockMethodCallHandler(im.sdk.channel, (call) async {
      if (call.method == 'setMessageLocalEx') return null;
      expect(call.method, 'sendMessage');
      sends++;
      final sent = (call.arguments as Map)['message'] as Map;
      expect(sent['clientMsgID'], 'latest-failed');
      expect((sent['fileElem'] as Map)['filePath'], '/fixture/current.txt');
      expect((sent['fileElem'] as Map)['uuid'], 'current-upload');
      started.complete();
      await ack.future;
      return jsonEncode({...sent, 'status': 2});
    });
    final pending = chat.retryFailed(stale);
    // A history update can replace the row between the tap and native send.
    chat.items = [latest];
    await started.future;
    expect(chat.isFailed(latest), isFalse);
    await expectLater(chat.retryFailed(stale), throwsStateError);
    expect(sends, 1);
    ack.complete();
    await pending;
    expect(chat.items, hasLength(1));
    expect(chat.isFailed(chat.items.single), isFalse);
  });

  test(
    'numeric native errors are recorded once without exposing payloads',
    () async {
      final events = <Map<String, Object>>[];
      final (im, chat) = fixture(diagnosticSink: events.add);
      addTearDown(() => release(im, chat));
      messenger.setMockMethodCallHandler(im.sdk.channel, (call) async {
        if (call.method == 'createFileMessageFromFullPath') {
          return jsonEncode({'clientMsgID': 'private-id', 'contentType': 105});
        }
        throw PlatformException(
          code: '10005',
          message:
              'Put "https://private.test/secret": connection reset by peer',
        );
      });
      await expectLater(
        chat.sendFile('/fixture/private.txt', 'private.txt'),
        throwsA(isA<PlatformException>()),
      );
      final failures = events.where((e) => e['outcome'] == 'failure').toList();
      expect(failures, hasLength(1));
      expect(failures.single['stage'], 'sdkSend');
      expect(failures.single['code'], 10005);
      expect(failures.single['reason'], 'connection_reset');
      expect(jsonEncode(events), isNot(contains('private')));
    },
  );

  test(
    'malformed created message cannot enter queue or call sendMessage',
    () async {
      final (im, chat) = fixture();
      addTearDown(() => release(im, chat));
      var sends = 0, queued = 0;
      messenger.setMockMethodCallHandler(im.sdk.channel, (call) async {
        if (call.method == 'createTextMessage') {
          return jsonEncode({'contentType': 101});
        }
        if (call.method == 'sendMessage') {
          sends++;
          return jsonEncode({
            'clientMsgID': 'invalid-result',
            'contentType': 101,
          });
        }
        return null;
      });
      await expectLater(
        chat.sendText('keep draft', onQueued: () => queued++),
        throwsStateError,
      );
      expect(sends, 0);
      expect(queued, 0);
      expect(chat.items, isEmpty);
      expect(chat.sending, isFalse);
    },
  );

  test(
    'queue callback failure retains a retryable message and releases locks',
    () async {
      final (im, chat) = fixture();
      addTearDown(() => release(im, chat));
      var sends = 0;
      messenger.setMockMethodCallHandler(im.sdk.channel, (call) async {
        if (call.method == 'createTextMessage') {
          return jsonEncode({'clientMsgID': 'kept-id', 'contentType': 101});
        }
        if (call.method == 'sendMessage') {
          sends++;
          return jsonEncode({
            ...((call.arguments as Map)['message'] as Map),
            'status': 2,
          });
        }
        return null;
      });
      await expectLater(
        chat.sendText(
          'keep content',
          onQueued: () => throw StateError('fixture view already changed'),
        ),
        throwsStateError,
      );
      expect(chat.items.single.clientMsgID, 'kept-id');
      expect(chat.isPending(chat.items.single), isFalse);
      expect(chat.failed, contains('kept-id'));
      expect(chat.sending, isFalse);
      await chat.send(chat.items.single);
      expect(sends, 1);
      expect(chat.items, hasLength(1));
      expect(chat.failed, isEmpty);
    },
  );

  testWidgets(
    'message creation timeout unlocks composer without later sending',
    (tester) async {
      final (im, chat) = fixture();
      addTearDown(() => release(im, chat));
      final creating = Completer<void>();
      var sends = 0, queued = 0;
      Object? failure;
      messenger.setMockMethodCallHandler(im.sdk.channel, (call) async {
        if (call.method == 'createTextMessage') {
          await creating.future;
          return jsonEncode({
            'clientMsgID': 'late-created',
            'contentType': 101,
          });
        }
        if (call.method == 'sendMessage') {
          sends++;
          return jsonEncode({
            ...((call.arguments as Map)['message'] as Map),
            'status': 2,
          });
        }
        return null;
      });
      final pending = chat
          .sendText('not cleared', onQueued: () => queued++)
          .catchError((Object error) {
            failure = error;
          });
      await tester.pump(const Duration(seconds: 21));
      try {
        expect(failure, isNotNull);
        expect(chat.sending, isFalse);
        expect(queued, 0);
      } finally {
        creating.complete();
        await tester.pump();
        await pending;
      }
      expect(sends, 0);
      expect(chat.items, isEmpty);
    },
  );

  testWidgets(
    'slow upload remains in flight and cannot be retried before ACK',
    (tester) async {
      final (im, chat) = fixture();
      addTearDown(() => release(im, chat));
      final uploading = Completer<void>();
      var sends = 0;
      messenger.setMockMethodCallHandler(im.sdk.channel, (call) async {
        if (call.method == 'createFileMessageFromFullPath') {
          return jsonEncode({
            'clientMsgID': 'slow-file',
            'contentType': 105,
            'fileElem': {'filePath': '/fixture/file.pdf', 'fileName': '资料.pdf'},
          });
        }
        if (call.method == 'sendMessage') {
          sends++;
          await uploading.future;
          return jsonEncode({
            ...((call.arguments as Map)['message'] as Map),
            'status': 2,
          });
        }
        return null;
      });
      final pending = chat.sendFile('/fixture/file.pdf', '资料.pdf');
      await tester.pump();
      await tester.pump(const Duration(seconds: 61));
      final message = chat.items.single;
      expect(chat.pendingLabel(message), '发送中');
      expect(chat.failed, isEmpty);
      expect(chat.sending, isFalse);
      expect(chat.isPending(message), isTrue);
      im.uploadProgress.add(
        MessageUploadProgress(
          userId: 'self',
          sessionEpoch: im.sessionEpoch,
          clientMsgId: 'slow-file',
          percent: 48,
        ),
      );
      await tester.pump();
      expect(chat.pendingLabel(message), '上传中 48%');
      im.uploadProgress.add(
        MessageUploadProgress(
          userId: 'self',
          sessionEpoch: im.sessionEpoch,
          clientMsgId: 'slow-file',
          percent: 100,
        ),
      );
      await tester.pump();
      expect(chat.pendingLabel(message), '发送中');
      await expectLater(chat.send(message), throwsStateError);
      expect(sends, 1);
      uploading.complete();
      await tester.pump();
      await pending;
      expect(chat.sending, isFalse);
      expect(chat.pendingLabel(message), isNull);
      expect(chat.failed, isEmpty);
      expect(chat.items, hasLength(1));
    },
  );

  test(
    'invalid native ACK cannot add anonymous duplicate rows or mark success',
    () async {
      final (im, chat) = fixture();
      addTearDown(() => release(im, chat));
      messenger.setMockMethodCallHandler(im.sdk.channel, (call) async {
        if (call.method == 'createTextMessage') {
          return jsonEncode({
            'clientMsgID': 'original-message',
            'contentType': 101,
          });
        }
        if (call.method == 'sendMessage') return jsonEncode({'status': 2});
        return null;
      });
      await expectLater(chat.sendText('keep original'), throwsStateError);
      expect(chat.items.single.clientMsgID, 'original-message');
      expect(chat.failed, contains('original-message'));
      expect(chat.isPending(chat.items.single), isFalse);
      expect(chat.sending, isFalse);
    },
  );

  testWidgets(
    'slow native failure retains original file and retries its same ID',
    (tester) async {
      final (im, chat) = fixture();
      addTearDown(() => release(im, chat));
      final uploading = Completer<void>();
      var sends = 0, creates = 0;
      messenger.setMockMethodCallHandler(im.sdk.channel, (call) async {
        if (call.method == 'createFileMessageFromFullPath') {
          creates++;
          return jsonEncode({
            'clientMsgID': 'retry-file',
            'contentType': 105,
            'fileElem': {'filePath': '/fixture/file.pdf', 'fileName': '资料.pdf'},
          });
        }
        if (call.method == 'sendMessage') {
          if (++sends == 1) {
            await uploading.future;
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
      final pending = expectLater(
        chat.sendFile('/fixture/file.pdf', '资料.pdf'),
        throwsA(isA<PlatformException>()),
      );
      await tester.pump();
      await tester.pump(const Duration(seconds: 61));
      expect(chat.failed, isEmpty);
      uploading.complete();
      await tester.pump();
      await pending;
      expect(chat.failed, contains('retry-file'));
      expect(chat.items.single.fileElem?.filePath, '/fixture/file.pdf');
      await chat.send(chat.items.single);
      expect(chat.items.single.clientMsgID, 'retry-file');
      expect(creates, 1);
      expect(sends, 2);
      expect(chat.failed, isEmpty);
    },
  );

  for (final invalidAck in <String, Map<String, dynamic>>{
    'pending status': {'status': 1},
    'failed status': {'status': 3},
    'absent status': {'status': null},
    'foreign sender': {'status': 2, 'sendID': 'another-account'},
    'foreign recipient': {'status': 2, 'recvID': 'another-peer'},
    'foreign group': {'status': 2, 'groupID': 'another-group'},
  }.entries) {
    test(
      'same-ID ${invalidAck.key} cannot acknowledge or release a file',
      () async {
        final events = <Map<String, Object>>[];
        final (im, chat) = fixture(diagnosticSink: events.add);
        addTearDown(() => release(im, chat));
        var sends = 0;
        messenger.setMockMethodCallHandler(im.sdk.channel, (call) async {
          if (call.method == 'createFileMessageFromFullPath') {
            return jsonEncode({
              'clientMsgID': 'same-id-malformed-ack',
              'contentType': 105,
              'status': 1,
              'fileElem': {
                'filePath': '/fixture/preserve.txt',
                'fileName': '资料.txt',
              },
            });
          }
          if (call.method == 'sendMessage') {
            sends++;
            return jsonEncode({
              ...((call.arguments as Map)['message'] as Map),
              ...invalidAck.value,
            });
          }
          return null;
        });
        await expectLater(
          chat.sendFile('/fixture/preserve.txt', '资料.txt'),
          throwsStateError,
        );
        expect(
          sends,
          1,
          reason: 'Ambiguous ACK is never automatically replayed',
        );
        expect(chat.items, hasLength(1));
        expect(chat.items.single.sendID, 'self');
        expect(chat.items.single.recvID, 'peer');
        expect(chat.items.single.groupID, isNull);
        expect(chat.items.single.status, 1);
        expect(chat.isFailed(chat.items.single), isTrue);
        expect(chat.isUncertain(chat.items.single), isTrue);
        expect(chat.failureLabel(chat.items.single), '发送失败');
        expect(sends, 1);
        expect(chat.isPending(chat.items.single), isFalse);
        expect(chat.sending, isFalse);
        expect(events.where((event) => event['outcome'] == 'success'), isEmpty);
        expect(
          events.where(
            (event) =>
                event['outcome'] == 'failure' &&
                event['stage'] == 'acknowledge',
          ),
          hasLength(1),
        );
      },
    );
  }
}
