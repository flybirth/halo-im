import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_openim_sdk/flutter_openim_sdk.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:linkx_flutter/im/chat_controller.dart';
import 'package:linkx_flutter/im/openim_service.dart';
import 'package:linkx_flutter/core/file_send_fence.dart';

import 'support/fakes.dart';

PlatformException _uploadDisconnect({String route = 'auth_sign'}) =>
    PlatformException(
      code: '10005',
      message: 'Post "https://im.example.test/object/$route": unexpected EOF',
    );

class _UploadFixture {
  _UploadFixture(this.directory) {
    file = File('${directory.path}${Platform.pathSeparator}fixture.txt')
      ..writeAsStringSync('Synthetic immutable file upload recovery fixture.');
    im = OpenImService(ApiFixture((_) => ok()).origins, 2)
      ..ready = true
      ..userId = 'self';
    conversation = ConversationInfo(
      conversationID: 'si_peer_self',
      conversationType: 1,
      userID: 'peer',
    );
    chat = ChatController(im, conversation, diagnosticSink: events.add);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(im.sdk.channel, _handle);
  }

  final Directory directory;
  late final File file;
  late final OpenImService im;
  late final ConversationInfo conversation;
  late ChatController chat;
  final events = <Map<String, Object>>[];
  final sentArguments = <Map<String, dynamic>>[];
  final localExWrites = <String>[];
  Map<String, dynamic>? persisted;
  FutureOr<void> Function(String localEx)? onLocalExWrite;
  FutureOr<Object?> Function()? onHistory;
  FutureOr<Object?> Function(int attempt, Map<String, dynamic> arguments)?
  onNativeSend;
  int creates = 0, sends = 0, queued = 0;
  bool disposed = false;

  Map<String, dynamic> createdMessage() => {
    'clientMsgID': 'same-file-id',
    'contentType': 105,
    'sendID': 'self',
    'recvID': 'peer',
    'status': 1,
    'sendTime': 10,
    'fileElem': {
      'filePath': file.path,
      'fileName': '资料.txt',
      'fileSize': file.lengthSync(),
      'uuid': 'same-file-uuid',
    },
  };

  String acknowledged(Map<String, dynamic> arguments) => jsonEncode({
    ...Map<String, dynamic>.from(arguments['message'] as Map),
    'status': 2,
  });

  Future<Object?> _handle(MethodCall call) async {
    if (call.method == 'setMessageLocalEx') {
      final localEx = (call.arguments as Map)['localEx'] as String;
      localExWrites.add(localEx);
      await onLocalExWrite?.call(localEx);
      persisted?['localEx'] = localEx;
      return null;
    }
    if (call.method == 'getAdvancedHistoryMessageList') {
      if (onHistory != null) return await onHistory!();
      return jsonEncode({
        'messageList': [if (persisted != null) persisted],
        'isEnd': true,
      });
    }
    if (call.method == 'createFileMessageFromFullPath') {
      creates++;
      return jsonEncode(createdMessage());
    }
    if (call.method == 'sendMessage') {
      sends++;
      // Record an immutable snapshot, not the message map reused by a retry.
      final arguments = Map<String, dynamic>.from(
        jsonDecode(jsonEncode(call.arguments)) as Map,
      );
      sentArguments.add(arguments);
      // Match native storage: only the initial insertion writes localEx;
      // retries of an existing failed row do not rewrite it automatically.
      persisted ??= Map<String, dynamic>.from(arguments['message'] as Map);
      try {
        final result = onNativeSend != null
            ? await onNativeSend!(sends, arguments)
            : acknowledged(arguments);
        if (result is String) {
          final row = jsonDecode(result);
          if (row is Map && row['clientMsgID'] == persisted?['clientMsgID']) {
            persisted = Map<String, dynamic>.from(row);
          }
        }
        return result;
      } catch (_) {
        persisted?['status'] = 3;
        rethrow;
      }
    }
    return null;
  }

  Future<void> send() =>
      chat.sendFile(file.path, '资料.txt', onQueued: () => queued++);

  void reopen() {
    disposeChat();
    chat = ChatController(im, conversation, diagnosticSink: events.add);
    disposed = false;
  }

  void disposeChat() {
    if (!disposed) chat.dispose();
    disposed = true;
  }

  Future<void> close() async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(im.sdk.channel, null);
    disposeChat();
    await im.messages.close();
    await im.invalidations.close();
    await im.uploadProgress.close();
    im.dispose();
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory directory;
  late _UploadFixture fixture;

  setUp(() async {
    directory = await Directory.systemTemp.createTemp('linkx-upload-recovery-');
    fixture = _UploadFixture(directory);
  });

  tearDown(() async {
    await fixture.close();
    final resolved = Directory(await directory.resolveSymbolicLinks());
    final temporary = await Directory.systemTemp.resolveSymbolicLinks();
    // Only remove the generated leaf after checking its absolute boundary.
    expect(resolved.parent.path, temporary);
    expect(
      resolved.uri.pathSegments.where((part) => part.isNotEmpty).last,
      startsWith('linkx-upload-recovery-'),
    );
    await resolved.delete(recursive: true);
  });

  for (final route in [
    'part_limit',
    'initiate_multipart_upload',
    'auth_sign',
    'complete_multipart_upload',
  ]) {
    test(
      'file $route transport failure recovers once with original ID and file',
      () async {
        fixture.onNativeSend = (attempt, arguments) {
          if (attempt == 1) throw _uploadDisconnect(route: route);
          return fixture.acknowledged(arguments);
        };
        await fixture.send();
        expect(fixture.creates, 1);
        expect(fixture.queued, 1);
        expect(fixture.sends, 2);
        final traceId = fixture.events.first['trace_id'];
        expect(traceId, matches(r'^lxfs_[a-f0-9]{32}$'));
        expect(fixture.sentArguments[0]['operationID'], '$traceId-0');
        expect(fixture.sentArguments[1]['operationID'], '$traceId-1');
        expect(fixture.events.map((event) => event['trace_id']).toSet(), {
          traceId,
        });
        // SDK operationID identifies an individual native invocation and must
        // be fresh; delivery identity, recipients and push payload stay equal.
        final first = Map.of(fixture.sentArguments[0])..remove('operationID');
        final recovered = Map.of(fixture.sentArguments[1])
          ..remove('operationID');
        expect(recovered, first);
        expect(fixture.chat.items, hasLength(1));
        expect(fixture.chat.items.single.clientMsgID, 'same-file-id');
        expect(fixture.chat.items.single.status, 2);
        expect(fixture.chat.failed, isEmpty);
        expect(fixture.chat.sending, isFalse);
        expect(fixture.chat.isPending(fixture.chat.items.single), isFalse);
        expect(fixture.file.existsSync(), isTrue);
      },
    );
  }

  test('real wrapped native network error recovers without leaking diagnostic text', () async {
    fixture.onNativeSend = (attempt, arguments) {
      if (attempt == 1) {
        throw PlatformException(
          code: '10005',
          message:
              'Error: 10000 Network error ApiPost http.Client.Do failed '
              'Post "https://im.example.test/object/auth_sign": unexpected EOF |'
              ' -> network.ApiPost() /build/sdk/pkg/network/http_client.go:107'
              ' -> file.(*File).authSign() /build/sdk/internal/third/file/upload.go:247',
        );
      }
      return fixture.acknowledged(arguments);
    };
    await fixture.send();
    expect(fixture.sends, 2);
    expect(fixture.creates, 1);
    expect(fixture.queued, 1);
    expect(fixture.chat.items.single.clientMsgID, 'same-file-id');
    expect(fixture.chat.items.single.status, 2);
    final recoveries = fixture.events.where(
      (event) => event['outcome'] == 'recovering',
    );
    expect(recoveries, hasLength(1));
    expect(recoveries.single['automatic_retry'], 1);
    expect(recoveries.single['upload_phase'], 'sign');
    expect(recoveries.single['reason'], 'unexpected_eof');
    final diagnostics = jsonEncode(fixture.events);
    for (final private in [
      'im.example.test',
      'same-file-id',
      '/build/sdk',
      fixture.file.path,
    ]) {
      expect(diagnostics, isNot(contains(private)));
    }
  });

  test('native upload must terminate before recovery; elapsed time alone never resends', () async {
    final started = Completer<void>();
    final nativeCompletion = Completer<void>();
    fixture.onNativeSend = (attempt, arguments) async {
      if (attempt == 1) {
        started.complete();
        await nativeCompletion.future;
      }
      return fixture.acknowledged(arguments);
    };
    final pending = fixture.send();
    await started.future;
    await Future<void>.delayed(const Duration(milliseconds: 850));
    expect(fixture.sends, 1);
    expect(fixture.chat.sending, isFalse);
    expect(fixture.chat.isPending(fixture.chat.items.single), isTrue);
    await expectLater(fixture.send(), throwsStateError);
    nativeCompletion.complete();
    await pending;
    expect(fixture.sends, 1);
    expect(fixture.creates, 2);
  });

  test(
    'leaving the chat keeps the upload and reopening shows it finish',
    () async {
      final started = Completer<void>();
      final nativeCompletion = Completer<void>();
      fixture.onNativeSend = (attempt, arguments) async {
        started.complete();
        await nativeCompletion.future;
        return fixture.acknowledged(arguments);
      };
      final pending = fixture.send();
      await started.future;
      expect(fixture.chat.sending, isFalse);
      expect(fixture.chat.isPending(fixture.chat.items.single), isTrue);
      expect(fixture.im.outgoing, contains('same-file-id'));
      fixture.reopen();
      expect(fixture.im.outgoing, contains('same-file-id'));
      await fixture.chat.load();
      final row = fixture.chat.items.single;
      expect(row.clientMsgID, 'same-file-id');
      expect(row.status, 1);
      expect(fixture.chat.isPending(row), isTrue);
      nativeCompletion.complete();
      await pending;
      await Future<void>.delayed(Duration.zero);
      expect(fixture.im.outgoing, isNot(contains('same-file-id')));
      expect(fixture.sends, 1);
      expect(fixture.chat.items.single.status, 2);
      expect(fixture.chat.isPending(fixture.chat.items.single), isFalse);
      expect(fixture.chat.sending, isFalse);
    },
  );

  test(
    'recovery keeps pending and single-flight while rejecting a second tap',
    () async {
      final firstCall = Completer<void>();
      final secondCall = Completer<void>();
      final secondAcknowledgement = Completer<void>();
      fixture.onNativeSend = (attempt, arguments) async {
        if (attempt == 1) {
          firstCall.complete();
          throw _uploadDisconnect();
        }
        secondCall.complete();
        await secondAcknowledgement.future;
        return fixture.acknowledged(arguments);
      };
      final pending = fixture.send();
      await firstCall.future;
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(fixture.sends, 1);
      expect(fixture.chat.sending, isFalse);
      expect(fixture.chat.isPending(fixture.chat.items.single), isTrue);
      expect(fixture.chat.isFailed(fixture.chat.items.single), isFalse);
      await expectLater(fixture.send(), throwsStateError);
      await expectLater(
        fixture.chat.retryFailed(fixture.chat.items.single),
        throwsStateError,
      );
      await secondCall.future;
      expect(fixture.chat.sending, isFalse);
      secondAcknowledgement.complete();
      await pending;
      expect(fixture.sends, 2);
      expect(fixture.creates, 2);
      expect(fixture.queued, 1);
    },
  );

  test(
    'exhausted upload failures stop and preserve one retryable local file',
    () async {
      fixture.onNativeSend = (_, _) => throw _uploadDisconnect();
      await expectLater(fixture.send(), throwsA(isA<PlatformException>()));
      await Future<void>.delayed(const Duration(milliseconds: 800));
      expect(fixture.sends, 4);
      expect(fixture.creates, 1);
      expect(fixture.queued, 1);
      expect(fixture.chat.items, hasLength(1));
      expect(fixture.chat.isFailed(fixture.chat.items.single), isTrue);
      expect(fixture.chat.sending, isFalse);
      expect(fixture.chat.isPending(fixture.chat.items.single), isFalse);
      expect(fixture.file.existsSync(), isTrue);
      expect(fixture.chat.items.single.fileElem?.filePath, fixture.file.path);
    },
  );

  test('terminal initiate deadlines stop automatic recovery then explicit retry preserves the original message', () async {
    var restored = false;
    var acknowledgements = 0;
    final originalBytes = fixture.file.readAsBytesSync();
    fixture.onNativeSend = (_, arguments) {
      if (!restored) {
        // This is a completed native upload-init failure, not a Dart
        // Future timeout with an unknown message acknowledgement.
        throw PlatformException(
          code: '10005',
          message:
              'Error: 10000 Network error ApiPost http.Client.Do failed '
              'Post "https://im.example.test/object/initiate_multipart_upload": '
              'context deadline exceeded '
              '(Client.Timeout exceeded while awaiting headers) |'
              ' -> network.ApiPost() /build/sdk/pkg/network/http_client.go:107'
              ' -> file.(*File).initiateMultipartUploadResp() '
              '/build/sdk/internal/third/file/upload.go:244',
        );
      }
      acknowledgements++;
      return fixture.acknowledged(arguments);
    };

    await expectLater(
      fixture.send(),
      throwsA(
        isA<PlatformException>().having(
          (error) => error.code,
          'native code',
          '10005',
        ),
      ),
    );
    await Future<void>.delayed(const Duration(milliseconds: 800));
    expect(fixture.sends, 4);
    expect(fixture.creates, 1);
    expect(fixture.queued, 1);
    expect(acknowledgements, 0);
    expect(fixture.chat.items, hasLength(1));
    final originalRow = fixture.chat.items.single;
    expect(originalRow.clientMsgID, 'same-file-id');
    expect(originalRow.status, isNot(2));
    expect(fixture.chat.isFailed(originalRow), isTrue);
    expect(fixture.chat.sending, isFalse);
    expect(fixture.chat.isPending(originalRow), isFalse);
    expect(originalRow.fileElem?.filePath, fixture.file.path);
    expect(fixture.file.readAsBytesSync(), orderedEquals(originalBytes));

    final recoveries = fixture.events.where(
      (event) => event['outcome'] == 'recovering',
    );
    expect(recoveries, hasLength(3));
    expect(recoveries.map((event) => event['automatic_retry']), [1, 2, 3]);
    final failures = fixture.events.where(
      (event) => event['outcome'] == 'failure',
    );
    expect(failures, hasLength(1));
    final failure = failures.single;
    expect(failure['stage'], 'sdkSend');
    expect(failure['category'], 'timeout');
    expect(failure['reason'], 'deadline');
    expect(failure['operation'], 'initiate_multipart_upload');
    expect(failure['upload_phase'], 'initiate');
    final initialTrace = failure['trace_id'];
    expect(initialTrace, matches(r'^lxfs_[a-f0-9]{32}$'));
    expect(fixture.sentArguments[0]['operationID'], '$initialTrace-0');
    expect(fixture.sentArguments[1]['operationID'], '$initialTrace-1');
    expect(fixture.sentArguments[2]['operationID'], '$initialTrace-2');
    expect(fixture.sentArguments[3]['operationID'], '$initialTrace-3');
    expect(fixture.events.map((event) => event['trace_id']).toSet(), {
      initialTrace,
    });

    restored = true;
    await fixture.chat.retryFailed(originalRow);

    expect(fixture.sends, 5);
    expect(fixture.creates, 1);
    expect(fixture.queued, 1);
    expect(acknowledgements, 1);
    expect(fixture.chat.items, hasLength(1));
    expect(fixture.chat.items.single.clientMsgID, 'same-file-id');
    expect(fixture.chat.items.single.status, 2);
    expect(fixture.chat.failed, isEmpty);
    expect(fixture.chat.sending, isFalse);
    expect(fixture.chat.isPending(fixture.chat.items.single), isFalse);
    expect(fixture.file.readAsBytesSync(), orderedEquals(originalBytes));
    for (final arguments in fixture.sentArguments) {
      final message = arguments['message'] as Map;
      expect(message['clientMsgID'], 'same-file-id');
      expect(message['recvID'], 'peer');
      expect((message['fileElem'] as Map)['filePath'], fixture.file.path);
      expect((message['fileElem'] as Map)['uuid'], 'same-file-uuid');
    }
    final successes = fixture.events.where(
      (event) => event['outcome'] == 'success',
    );
    expect(successes, hasLength(1));
    final retryTrace = successes.single['trace_id'];
    expect(retryTrace, matches(r'^lxfs_[a-f0-9]{32}$'));
    expect(retryTrace, isNot(initialTrace));
    expect(fixture.sentArguments[4]['operationID'], '$retryTrace-0');
    expect(
      fixture.events
          .where((event) => event['trace_id'] == retryTrace)
          .every((event) => event['retry'] == true),
      isTrue,
    );
    expect(recoveries, hasLength(3));
    expect(failures, hasLength(1));
  });

  test(
    'a queue callback error is not mistaken for a native upload failure',
    () async {
      await expectLater(
        fixture.chat.sendFile(
          fixture.file.path,
          '资料.txt',
          onQueued: () {
            fixture.queued++;
            throw _uploadDisconnect();
          },
        ),
        throwsA(isA<PlatformException>()),
      );
      expect(fixture.creates, 1);
      expect(fixture.queued, 1);
      expect(fixture.sends, 0);
      expect(fixture.file.existsSync(), isTrue);
    },
  );

  test(
    'an upload-shaped error never authorizes a text message retry',
    () async {
      fixture.onNativeSend = (_, _) => throw _uploadDisconnect();
      await expectLater(
        fixture.chat.send(
          Message.fromJson({
            ...fixture.createdMessage(),
            'contentType': 101,
            'textElem': {'content': 'synthetic text'},
          }),
        ),
        throwsA(isA<PlatformException>()),
      );
      expect(fixture.creates, 0);
      expect(fixture.sends, 1);
    },
  );

  final refusedErrors = <String, Object>{
    'generic 10005': PlatformException(
      code: '10005',
      message: 'network failed',
    ),
    'authentication': PlatformException(
      code: '10004',
      message: 'token expired',
    ),
    'parse': const FormatException('Unexpected end of input'),
    'response parse text': PlatformException(
      code: '10005',
      message: 'unexpected EOF decoding JSON response',
    ),
    'unknown ACK timeout': TimeoutException(
      'waiting for message acknowledgement',
    ),
    'message endpoint': PlatformException(
      code: '10005',
      message: 'Post "https://im.example.test/msg/send_msg": unexpected EOF',
    ),
    'storage PUT': PlatformException(
      code: '10005',
      message: 'Put "https://storage.example.test/file": unexpected EOF',
    ),
    'foreign API': PlatformException(
      code: '10005',
      message:
          'Post "https://other.example.test/object/auth_sign": unexpected EOF',
    ),
  };
  for (final entry in refusedErrors.entries) {
    test('${entry.key} never automatically resends the message', () async {
      fixture.onNativeSend = (_, _) => throw entry.value;
      await expectLater(fixture.send(), throwsA(isA<Object>()));
      expect(fixture.sends, 1);
      expect(fixture.creates, 1);
      expect(fixture.queued, 1);
      expect(fixture.chat.isFailed(fixture.chat.items.single), isTrue);
      expect(fixture.chat.isUncertain(fixture.chat.items.single), isTrue);
      expect(fixture.chat.failureLabel(fixture.chat.items.single), '发送失败');
      expect(fixture.chat.uncertaintyLabel(fixture.chat.items.single), isNull);
      expect(fixture.sends, 1);
      expect(fixture.file.existsSync(), isTrue);
    });
  }

  test(
    'uncertain native result is fenced before send and after controller reopen',
    () async {
      fixture.onNativeSend = (_, arguments) {
        expect(
          FileSendFence.contains(
            (arguments['message'] as Map)['localEx'] as String?,
          ),
          isTrue,
        );
        throw TimeoutException('unknown message ACK');
      };
      await expectLater(fixture.send(), throwsA(isA<PlatformException>()));
      expect(fixture.chat.sending, isFalse);
      expect(fixture.chat.isPending(fixture.chat.items.single), isFalse);
      expect(
        FileSendFence.contains(fixture.persisted?['localEx'] as String?),
        isTrue,
      );
      expect(fixture.localExWrites, isEmpty);
      fixture.reopen();
      await fixture.chat.load();
      final row = fixture.chat.items.single;
      expect(fixture.chat.isUncertain(row), isTrue);
      expect(fixture.chat.isFailed(row), isTrue);
      expect(fixture.chat.failureLabel(row), '发送失败');
      expect(fixture.chat.uncertaintyLabel(row), isNull);
      expect(fixture.sends, 1);
    },
  );

  test('missing or stale history without metadata cannot authorize uncertain retry', () async {
    fixture.onNativeSend = (_, _) => throw const FormatException('bad ACK');
    await expectLater(fixture.send(), throwsA(isA<PlatformException>()));
    fixture.onHistory = () => jsonEncode({'messageList': [], 'isEnd': true});
    await fixture.chat.load();
    expect(fixture.chat.items, hasLength(1));
    expect(fixture.chat.isUncertain(fixture.chat.items.single), isTrue);
    fixture.onHistory = () => jsonEncode({
      'messageList': [
        {...fixture.persisted!, 'localEx': '', 'status': 3},
      ],
      'isEnd': true,
    });
    await fixture.chat.load();
    final row = fixture.chat.items.single;
    expect(fixture.chat.isUncertain(row), isTrue);
    expect(fixture.chat.isFailed(row), isTrue);
    expect(FileSendFence.contains(row.localEx), isTrue);
    expect(fixture.sends, 1);
  });

  test(
    'malformed native file ACK remains uncertain and cannot be manually resent',
    () async {
      fixture.onNativeSend = (_, _) => jsonEncode({'status': 2});
      await expectLater(fixture.send(), throwsStateError);
      final row = fixture.chat.items.single;
      expect(fixture.chat.isUncertain(row), isTrue);
      expect(fixture.chat.isFailed(row), isTrue);
      expect(fixture.chat.sending, isFalse);
      expect(fixture.sends, 1);
      fixture.reopen();
      await fixture.chat.load();
      expect(fixture.chat.isUncertain(fixture.chat.items.single), isTrue);
    },
  );

  test(
    'late ACK clears uncertainty feedback and dominates stale incoming failure',
    () async {
      fixture.onNativeSend = (_, _) => throw TimeoutException('unknown ACK');
      await expectLater(fixture.send(), throwsA(isA<PlatformException>()));
      expect(fixture.chat.error, isNull);
      final stale = Map<String, dynamic>.from(fixture.persisted!);
      final ack = Message.fromJson({...stale, 'status': 2});
      fixture.im.messages.add(ack);
      await Future<void>.delayed(Duration.zero);
      expect(fixture.chat.items.single.status, 2);
      expect(fixture.chat.error, isNull);
      expect(fixture.chat.isUncertain(fixture.chat.items.single), isFalse);
      fixture.im.messages.add(Message.fromJson(stale));
      await Future<void>.delayed(Duration.zero);
      expect(fixture.chat.items.single.status, 2);
      expect(fixture.chat.isFailed(fixture.chat.items.single), isFalse);
      expect(fixture.localExWrites, isEmpty);
    },
  );

  test(
    'late ACK during history read cannot be downgraded by the old result',
    () async {
      fixture.onNativeSend = (_, _) => throw TimeoutException('unknown ACK');
      await expectLater(fixture.send(), throwsA(isA<PlatformException>()));
      final old = Map<String, dynamic>.from(fixture.persisted!);
      final started = Completer<void>();
      final history = Completer<String>();
      fixture.onHistory = () {
        started.complete();
        return history.future;
      };
      final loading = fixture.chat.load();
      await started.future;
      fixture.im.messages.add(Message.fromJson({...old, 'status': 2}));
      await Future<void>.delayed(Duration.zero);
      history.complete(
        jsonEncode({
          'messageList': [old],
          'isEnd': true,
        }),
      );
      await loading;
      expect(fixture.chat.items.single.status, 2);
      expect(fixture.chat.isUncertain(fixture.chat.items.single), isFalse);
      expect(fixture.chat.isFailed(fixture.chat.items.single), isFalse);
    },
  );

  test(
    'confirmed upload failure restores metadata and remains safe after reopen',
    () async {
      const original = '{ "customer_note" : ["kept", 1], "other": true }';
      final message = Message.fromJson({
        ...fixture.createdMessage(),
        'localEx': original,
      });
      fixture.onNativeSend = (_, _) => throw _uploadDisconnect();
      await expectLater(
        fixture.chat.send(message),
        throwsA(isA<PlatformException>()),
      );
      expect(fixture.sends, 4);
      expect(fixture.chat.items.single.localEx, original);
      expect(fixture.persisted?['localEx'], original);
      expect(fixture.localExWrites, [original]);
      fixture.reopen();
      await fixture.chat.load();
      expect(fixture.chat.isUncertain(fixture.chat.items.single), isFalse);
      expect(fixture.chat.isFailed(fixture.chat.items.single), isTrue);
    },
  );

  test('failed fence clearance stays uncertain across restart', () async {
    fixture.onNativeSend = (_, _) => throw _uploadDisconnect();
    fixture.onLocalExWrite = (_) =>
        throw PlatformException(code: 'local_db_error');
    await expectLater(fixture.send(), throwsA(isA<PlatformException>()));
    expect(fixture.sends, 4);
    expect(fixture.chat.isUncertain(fixture.chat.items.single), isTrue);
    fixture.reopen();
    await fixture.chat.load();
    expect(fixture.chat.isUncertain(fixture.chat.items.single), isTrue);
    await expectLater(
      fixture.chat.retryFailed(fixture.chat.items.single),
      throwsA(isA<PlatformException>()),
    );
    expect(fixture.sends, 4);
    expect(fixture.chat.isUncertain(fixture.chat.items.single), isTrue);
    expect(fixture.chat.isFailed(fixture.chat.items.single), isTrue);
    expect(fixture.chat.failureLabel(fixture.chat.items.single), '发送失败');
  });

  test(
    'clearing a confirmed failure updates a replacement history row',
    () async {
      fixture.onNativeSend = (_, _) => throw _uploadDisconnect();
      fixture.onLocalExWrite = (_) {
        fixture.chat.items = [
          Message.fromJson({...fixture.persisted!}),
        ];
      };
      await expectLater(fixture.send(), throwsA(isA<PlatformException>()));
      final row = fixture.chat.items.single;
      expect(fixture.chat.isUncertain(row), isFalse);
      expect(fixture.chat.isFailed(row), isTrue);
      expect(FileSendFence.contains(row.localEx), isFalse);
    },
  );

  test(
    'history captured before fence clearance cannot reintroduce uncertainty',
    () async {
      final history = Completer<String>();
      final started = Completer<void>();
      Future<void>? loading;
      fixture.onNativeSend = (_, _) => throw _uploadDisconnect();
      fixture.onHistory = () {
        started.complete();
        return history.future;
      };
      Map<String, dynamic>? old;
      fixture.onLocalExWrite = (_) async {
        old = Map<String, dynamic>.from(fixture.persisted!);
        loading = fixture.chat.load();
        await started.future;
      };
      await expectLater(fixture.send(), throwsA(isA<PlatformException>()));
      expect(fixture.chat.isFailed(fixture.chat.items.single), isTrue);
      history.complete(
        jsonEncode({
          'messageList': [old],
          'isEnd': true,
        }),
      );
      await loading;
      expect(fixture.chat.isUncertain(fixture.chat.items.single), isFalse);
      expect(fixture.chat.isFailed(fixture.chat.items.single), isTrue);
      expect(
        FileSendFence.contains(fixture.chat.items.single.localEx),
        isFalse,
      );
    },
  );

  test('ACK arriving during confirmed-failure fence clearance remains authoritative', () async {
    fixture.onNativeSend = (_, _) => throw _uploadDisconnect();
    fixture.onLocalExWrite = (_) async {
      fixture.persisted = {...fixture.persisted!, 'status': 2};
      fixture.im.messages.add(Message.fromJson(fixture.persisted!));
      await Future<void>.delayed(Duration.zero);
    };
    await fixture.send();
    expect(fixture.chat.items.single.status, 2);
    expect(fixture.chat.failed, isEmpty);
    expect(fixture.chat.isUncertain(fixture.chat.items.single), isFalse);
    expect(fixture.chat.sending, isFalse);
    expect(fixture.chat.error, isNull);
  });

  test(
    'existing failed row must persist fence before explicit native retry',
    () async {
      fixture.persisted = {...fixture.createdMessage(), 'status': 3};
      fixture.chat.items = [Message.fromJson(fixture.persisted!)];
      fixture.onLocalExWrite = (value) async {
        expect(FileSendFence.contains(value), isTrue);
        expect(fixture.sends, 0);
        // The DB may commit before a later SDK callback fails.
        fixture.persisted?['localEx'] = value;
        throw PlatformException(code: 'local_db_error');
      };
      await expectLater(
        fixture.chat.retryFailed(fixture.chat.items.single),
        throwsA(isA<PlatformException>()),
      );
      expect(fixture.sends, 0);
      fixture.reopen();
      await fixture.chat.load();
      expect(fixture.chat.isUncertain(fixture.chat.items.single), isTrue);
    },
  );

  test('recovery feedback replaces stale percentage until positive progress arrives', () async {
    final first = Completer<void>();
    final second = Completer<void>();
    final complete = Completer<void>();
    fixture.onNativeSend = (attempt, arguments) async {
      if (attempt == 1) {
        fixture.im.uploadProgress.add(
          MessageUploadProgress(
            userId: 'self',
            sessionEpoch: fixture.im.sessionEpoch,
            clientMsgId: 'same-file-id',
            percent: 80,
          ),
        );
        await Future<void>.delayed(Duration.zero);
        first.complete();
        throw _uploadDisconnect();
      }
      second.complete();
      await complete.future;
      return fixture.acknowledged(arguments);
    };
    final pending = fixture.send();
    await first.future;
    await Future<void>.delayed(const Duration(milliseconds: 100));
    final row = fixture.chat.items.single;
    expect(fixture.chat.pendingLabel(row), '发送中');
    expect(fixture.chat.attachmentProgress(row), isNull);
    expect(fixture.chat.isFailed(row), isFalse);
    expect(fixture.chat.isUncertain(row), isFalse);
    await second.future;
    fixture.im.uploadProgress.add(
      MessageUploadProgress(
        userId: 'self',
        sessionEpoch: fixture.im.sessionEpoch,
        clientMsgId: 'same-file-id',
        percent: 20,
      ),
    );
    await Future<void>.delayed(Duration.zero);
    expect(fixture.chat.pendingLabel(row), '上传中 20%');
    complete.complete();
    await pending;
  });

  final invalidations = <String, FutureOr<void> Function(_UploadFixture)>{
    'account switch': (value) => value.im.userId = 'replacement-account',
    'same-account new session epoch': (value) async {
      await value.im.disconnect();
      value.im
        ..userId = 'self'
        ..ready = true;
    },
    'connection no longer ready': (value) => value.im.ready = false,
    'controller disposed': (value) => value.disposeChat(),
    'API origin changed': (value) => value.im.origins.current = Uri.parse(
      'https://replacement.example.test',
    ),
    'recipient changed': (value) => value.conversation.userID = 'another-peer',
    'group changed': (value) => value.conversation.groupID = 'another-group',
    'conversation changed': (value) =>
        value.conversation.conversationID = 'si_another_self',
    'conversation type changed': (value) =>
        value.conversation.conversationType = 3,
    'source file removed': (value) => value.file.deleteSync(),
    'source file contents changed': (value) =>
        value.file.writeAsStringSync('Changed source bytes cannot be retried.'),
  };
  for (final entry in invalidations.entries) {
    test('${entry.key} during backoff prevents recovery', () async {
      final firstCall = Completer<void>();
      fixture.onNativeSend = (attempt, arguments) {
        if (attempt == 1) {
          firstCall.complete();
          throw _uploadDisconnect();
        }
        return fixture.acknowledged(arguments);
      };
      final outcome = fixture.send().then<Object?>(
        (_) => null,
        onError: (Object error, StackTrace _) => error,
      );
      await firstCall.future;
      await Future<void>.delayed(const Duration(milliseconds: 100));
      await entry.value(fixture);
      await outcome;
      expect(fixture.sends, 1);
      expect(fixture.creates, 1);
      expect(fixture.queued, 1);
      if (entry.key != 'source file removed') {
        expect(fixture.file.existsSync(), isTrue);
      }
    });
  }

  test(
    'late successful incoming ACK during backoff wins over upload failure',
    () async {
      final firstCall = Completer<void>();
      fixture.onNativeSend = (attempt, arguments) {
        if (attempt == 1) {
          firstCall.complete();
          throw _uploadDisconnect();
        }
        return fixture.acknowledged(arguments);
      };
      final outcome = fixture.send().then<Object?>(
        (_) => null,
        onError: (Object error, StackTrace _) => error,
      );
      await firstCall.future;
      await Future<void>.delayed(const Duration(milliseconds: 100));
      fixture.im.messages.add(
        Message.fromJson({...fixture.createdMessage(), 'status': 2}),
      );
      await Future<void>.delayed(Duration.zero);
      expect(await outcome, isNull);
      expect(fixture.sends, 1);
      expect(fixture.chat.items, hasLength(1));
      expect(fixture.chat.items.single.status, 2);
      expect(fixture.chat.failed, isEmpty);
      expect(fixture.chat.error, isNull);
      expect(fixture.chat.sending, isFalse);
      expect(fixture.chat.isPending(fixture.chat.items.single), isFalse);
    },
  );
}
