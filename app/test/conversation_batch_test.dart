import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_openim_sdk/flutter_openim_sdk.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:linkx_flutter/app_controller.dart';
import 'package:linkx_flutter/im/openim_service.dart';
import 'package:linkx_flutter/im/social_service.dart';
import 'package:linkx_flutter/ui/inbox_page.dart';

import 'support/fakes.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late OpenImService im;
  setUp(() {
    im = OpenImService(ApiFixture((_) => ok()).origins, 2)
      ..ready = true
      ..userId = 'self'
      ..conversations = [
        ConversationInfo(conversationID: 'one', unreadCount: 3),
        ConversationInfo(conversationID: 'two', unreadCount: 2),
      ];
  });
  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(im.sdk.channel, null);
    im.dispose();
  });
  test(
    'bulk read deduplicates selection and keeps failed unread counts',
    () async {
      final sent = <String>[];
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(im.sdk.channel, (call) async {
            expect(call.method, 'markConversationMessageAsRead');
            final id = (call.arguments as Map)['conversationID'] as String;
            sent.add(id);
            if (id == 'two') throw PlatformException(code: 'network');
            return null;
          });
      final result = await im.processConversations([
        'one',
        'one',
        'two',
        'unknown',
      ], delete: false);
      expect(sent, ['one', 'two']);
      expect(result.completed, {'one'});
      expect(result.failed, {'two', 'unknown'});
      expect(im.conversations.map((item) => item.unreadCount), [0, 2]);
      expect(im.unreadCount.value, 2);
    },
  );
  test(
    'successful mute/pin keep projections current if follow-up refresh fails',
    () async {
      final fixture = ApiFixture((_) => ok())
        ..vault.session = session(user: 'self');
      final app = AppController(api: fixture.api, vault: fixture.vault, im: im);
      final original = im.conversations.first;
      final replacement = ConversationInfo(
        conversationID: 'one',
        showName: 'New name',
        unreadCount: 9,
        draftText: 'unsent draft',
      );
      // Simulate a native message update replacing the row while settings were
      // open. Applying a flag must not replace it with that stale settings row.
      im.conversations = [im.conversations.last, replacement];
      final revision = im.conversationRevision;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(im.sdk.channel, (call) async {
            if (call.method == 'getConversationListSplit') {
              throw PlatformException(code: 'network');
            }
            return null;
          });
      await SocialService(app).setConversationFlag(original, muted: true);
      expect(im.lastError, isNotNull);
      expect(im.unreadCount.value, 2);
      expect(im.conversationRevision, greaterThan(revision));
      expect(replacement.showName, 'New name');
      expect(replacement.unreadCount, 9);
      expect(replacement.draftText, 'unsent draft');
      await SocialService(app).setConversationFlag(original, pinned: true);
      expect(im.conversations.first, same(replacement));
      expect(replacement.isPinned, true);
      expect(im.unreadCount.value, 2);
    },
  );
  test('bulk delete uses old SDK operation and removes only successful conversations', () async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(im.sdk.channel, (call) async {
          expect(call.method, 'deleteConversationAndDeleteAllMsg');
          if ((call.arguments as Map)['conversationID'] == 'two') {
            throw PlatformException(code: 'network');
          }
          return null;
        });
    final result = await im.processConversations(['one', 'two'], delete: true);
    expect(result.completed, {'one'});
    expect(result.failed, {'two'});
    expect(im.conversations.single.conversationID, 'two');
    expect(im.unreadCount.value, 2);
  });
  test(
    'account switch interrupts destructive batch and ignores late completion',
    () async {
      final pending = Completer<void>();
      final started = Completer<void>();
      final sent = <String>[];
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(im.sdk.channel, (call) async {
            sent.add((call.arguments as Map)['conversationID'] as String);
            started.complete();
            await pending.future;
            return null;
          });
      final result = im.processConversations(['one', 'two'], delete: true);
      await started.future;
      await im.disconnect();
      im
        ..ready = true
        ..userId = 'next'
        ..conversations = [ConversationInfo(conversationID: 'one')];
      pending.complete();
      await result;
      expect(sent, ['one']);
      expect(im.conversations.single.conversationID, 'one');
    },
  );
  test(
    'conversation clock matches existing today yesterday and year display',
    () {
      final now = DateTime(2026, 10, 19, 0, 5);
      expect(conversationTime(null, now: now), '');
      expect(conversationTime(now.millisecondsSinceEpoch, now: now), '00:05');
      expect(
        conversationTime(
          DateTime(2026, 10, 18, 23, 59).millisecondsSinceEpoch,
          now: now,
        ),
        '昨天',
      );
      expect(
        conversationTime(
          DateTime(2026, 10, 17).millisecondsSinceEpoch,
          now: now,
        ),
        '10/17',
      );
      expect(
        conversationTime(
          DateTime(2025, 10, 19).millisecondsSinceEpoch,
          now: now,
        ),
        '2025/10/19',
      );
    },
  );
}
