// Opt-in REAL test-server mutation, never a distributable application target.
// Requires LINKX_GROUP_READONLY_PROBE=true and a unique
// LINKX_GROUP_PROBE_RUN_ID (8-48 lowercase letters, digits or hyphens).
// Also requires LINKX_GROUP_PROBE_SENDER_ID / LINKX_GROUP_PROBE_RECIPIENT_ID,
// supplied only from the existing encrypted flutter-test-0312-a/b registry.
// Their pinned digests below reject arbitrary compile-time account choices.
// Creates ONE dedicated A+B group, sends ONE synthetic history message,
// transfers that new group to B, and leaves as A. Never logs in as B, retries
// mutations, touches existing groups, deletes history, or dissolves any group.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

// Diagnostic-only dependency already present in pubspec.lock.
// ignore: depend_on_referenced_packages
import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart' show debugPrintSynchronously;
import 'package:flutter/material.dart';
import 'package:flutter_openim_sdk/flutter_openim_sdk.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:linkx_flutter/app_controller.dart';
import 'package:linkx_flutter/core/app_environment.dart';
import 'package:linkx_flutter/core/session_vault.dart';
import 'package:linkx_flutter/im/chat_controller.dart';
import 'package:linkx_flutter/main.dart' as product;
import 'package:linkx_flutter/ui/chat_composer.dart';
import 'package:linkx_flutter/ui/chat_page.dart';

const _origin = 'https://test.linkx.buzz';
const _expectedSenderId = String.fromEnvironment('LINKX_GROUP_PROBE_SENDER_ID');
const _expectedRecipientId = String.fromEnvironment(
  'LINKX_GROUP_PROBE_RECIPIENT_ID',
);
// SHA-256 of UserId from the two exact Account entries in
// linkx-tools/test-accounts-0312/accounts.clixml; no credential is read or used.
const _senderIdDigest =
    'd506642c832572d127b742448ad9363b843647afb19eb9066a4f5e9300d7b435';
const _recipientIdDigest =
    '82a71f1520a8c0125a42e4cd803a8d0d7b6d4cbb35ed8273349b7a8dd590a9ef';
const _runId = String.fromEnvironment('LINKX_GROUP_PROBE_RUN_ID');
const _historyText = '群聊只读验证：退出前的历史消息。';
const _blockedText = '群聊只读验证：此消息应被阻止。';
const _leftReason = '无法在已退出群聊中发送消息';
const _readTimeout = Duration(seconds: 20);

class _Stop implements Exception {
  const _Stop(this.reason);
  final String reason;
  @override
  String toString() => 'Group readonly probe stopped: $reason';
}

void _require(bool condition, String fixedReason) {
  if (!condition) throw _Stop(fixedReason);
}

void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  testWidgets('explicit test-only exited group readonly probe', (tester) async {
    final events = <Map<String, Object>>[];
    var stopped = false;
    var completed = false;
    var stage = 'guards';
    ChatController? chat;

    void emit(String event, [Map<String, Object> facts = const {}]) {
      // Fixed labels, booleans and counts only. Never accept native responses,
      // IDs, group names, credentials, paths, URLs or raw exception messages.
      final row = <String, Object>{'event': event, ...facts};
      events.add(row);
      binding.reportData = {
        'schema': 1,
        'real_sdk': true,
        'test_only': true,
        'completed': completed,
        'stopped': stopped,
        'events': events,
      };
      debugPrintSynchronously('LINKX_GROUP_PROBE ${jsonEncode(row)}');
    }

    try {
      _require(
        Platform.isAndroid &&
            const bool.fromEnvironment('LINKX_GROUP_READONLY_PROBE') &&
            const String.fromEnvironment('LINKX_ENVIRONMENT') == 'test' &&
            const String.fromEnvironment('LINKX_TEST_ORIGIN') == _origin &&
            RegExp(r'^[a-z0-9-]{8,48}$').hasMatch(_runId),
        'environment_guard',
      );
      _require(
        _expectedSenderId.isNotEmpty &&
            _expectedRecipientId.isNotEmpty &&
            _expectedSenderId != _expectedRecipientId &&
            sha256.convert(utf8.encode(_expectedSenderId)).toString() ==
                _senderIdDigest &&
            sha256.convert(utf8.encode(_expectedRecipientId)).toString() ==
                _recipientIdDigest,
        'pinned_test_identity_guard',
      );
      final environment = AppEnvironment.fromDefines();
      final persisted = SessionVault(
        environment.scopedStore(const PlatformSecretStore()),
      );
      await persisted.load().timeout(_readTimeout);
      final persistedComplete = persisted.session?.complete == true;
      final persistedOwnerMatches =
          persisted.session?.userId == _expectedSenderId;
      if (!persistedComplete || !persistedOwnerMatches) {
        emit('persisted_sender_guard', {
          'complete': persistedComplete,
          'owner_match': persistedOwnerMatches,
          'guardReason': persistedComplete ? 'ownerMismatch' : 'complete',
        });
        throw const _Stop('persisted_sender_guard');
      }
      final owner = _expectedSenderId;

      // Check persisted A BEFORE product.main can reconnect an SDK account.
      product.main();
      AppController? app;
      final startup = Stopwatch()..start();
      while (startup.elapsed < const Duration(seconds: 60)) {
        await tester.pump(const Duration(milliseconds: 100));
        final roots = find.byType(product.LinkxApp);
        if (roots.evaluate().length == 1) {
          app = tester.widget<product.LinkxApp>(roots).app;
          if (!app.initializing) break;
        }
        await Future<void>.delayed(const Duration(milliseconds: 100));
      }
      _require(app != null && !app.initializing, 'startup_unavailable');
      final activeApp = app!;
      final epoch = activeApp.im.sessionEpoch;
      final generation = activeApp.vault.generation;
      void checkOwner() {
        _require(
          activeApp.authenticated &&
              activeApp.im.ready &&
              activeApp.vault.session?.complete == true &&
              activeApp.vault.session?.userId == owner &&
              activeApp.im.userId == owner &&
              activeApp.im.sessionEpoch == epoch &&
              activeApp.vault.generation == generation &&
              activeApp.api.origins.environment.isTest &&
              activeApp.api.origins.current?.toString() == _origin &&
              !activeApp.calls.active &&
              !activeApp.meetingActive,
          'active_sender_guard',
        );
      }

      checkOwner();
      await activeApp.im.refreshConversations().timeout(_readTimeout);
      for (var page = 0; activeApp.im.hasMore && page < 10; page++) {
        checkOwner();
        await activeApp.im
            .refreshConversations(more: true)
            .timeout(_readTimeout);
      }
      _require(
        !activeApp.im.hasMore && activeApp.im.lastError == null,
        'conversation_list_incomplete',
      );
      final matches = activeApp.im.conversations
          .where(
            (row) =>
                row.conversationType == ConversationType.single &&
                (row.groupID ?? '').isEmpty &&
                row.userID == _expectedRecipientId,
          )
          .toList();
      _require(matches.length == 1, 'recipient_not_unique');
      final recipient = matches.single.userID!;
      Future<void> checkIdentities() async {
        checkOwner();
        final users = await activeApp.im.sdk.userManager
            .getUsersInfo(userIDList: [owner, recipient])
            .timeout(_readTimeout);
        checkOwner();
        _require(
          users.length == 2 &&
              users.where((u) => u.userID == owner).length == 1 &&
              users.where((u) => u.userID == recipient).length == 1,
          'sdk_identity_guard',
        );
      }

      await checkIdentities();
      final groups = activeApp.im.sdk.groupManager;
      final existing = await groups.getJoinedGroupList().timeout(_readTimeout);
      final random = Random.secure();
      final nonce = List.generate(
        12,
        (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0'),
      ).join();
      final name = '只读验收-${DateTime.now().millisecondsSinceEpoch}-$nonce';
      final marker = 'linkx-test-group-readonly-v1:$nonce';
      _require(
        !existing.any((g) => g.groupName == name),
        'group_name_collision',
      );

      // Leave a one-shot latch even on unknown outcomes. Reopening this same
      // diagnostic binary cannot accidentally create another group. A reviewer
      // must choose a new compile-time run ID for a separate intentional run.
      checkOwner();
      try {
        await File(
          '${Directory.systemTemp.path}/linkx-group-probe-$_runId.started',
        ).create(exclusive: true);
      } catch (_) {
        throw const _Stop('run_already_started_or_latch_unavailable');
      }
      emit('guards_passed');
      stage = 'create';
      final created = await groups
          .createGroup(
            groupInfo: GroupInfo(
              groupID: '',
              groupName: name,
              groupType: GroupType.work,
              ex: marker,
            ),
            ownerUserID: owner,
            memberUserIDs: [recipient],
          )
          .timeout(const Duration(seconds: 45));
      checkOwner();
      final groupId = created.groupID;
      _require(
        groupId.isNotEmpty &&
            !existing.any((g) => g.groupID == groupId) &&
            created.groupName == name &&
            created.ex == marker &&
            created.ownerUserID == owner,
        'created_group_identity_unknown',
      );

      Future<void> checkDedicatedGroup(String expectedOwner) async {
        await checkIdentities();
        final info = await groups
            .getGroupsInfo(groupIDList: [groupId])
            .timeout(_readTimeout);
        final members = await groups
            .getGroupMemberList(groupID: groupId, count: 10)
            .timeout(_readTimeout);
        checkOwner();
        _require(
          info.length == 1 &&
              info.single.groupID == groupId &&
              info.single.groupName == name &&
              info.single.ex == marker &&
              info.single.ownerUserID == expectedOwner &&
              info.single.status == 0 &&
              info.single.memberCount == 2 &&
              members.length == 2 &&
              members.every((m) => m.groupID == groupId) &&
              members.where((m) => m.userID == owner).length == 1 &&
              members.where((m) => m.userID == recipient).length == 1 &&
              members
                      .where(
                        (m) => m.userID == expectedOwner && m.roleLevel == 100,
                      )
                      .length ==
                  1,
          'dedicated_group_guard',
        );
      }

      await checkDedicatedGroup(owner);
      emit('dedicated_group_created', {'member_count': 2});
      final conversation = await activeApp.im
          .conversationFor(groupId, group: true)
          .timeout(_readTimeout);
      _require(
        conversation.groupID == groupId &&
            conversation.conversationType == ConversationType.superGroup &&
            conversation.conversationID.isNotEmpty,
        'new_conversation_guard',
      );
      chat = ChatController(activeApp.im, conversation)..visible = false;
      final controller = chat;
      await controller.refreshGroupAccess().timeout(_readTimeout);
      _require(controller.canSend, 'new_group_not_writable');
      stage = 'history_send';
      await checkDedicatedGroup(owner);
      var queued = false;
      await controller
          .sendText(_historyText, onQueued: () => queued = true)
          .timeout(const Duration(seconds: 45));
      checkOwner();
      final sent = controller.items.where(
        (m) =>
            m.sendID == owner &&
            m.groupID == groupId &&
            m.textElem?.content == _historyText &&
            m.status == 2,
      );
      _require(queued && sent.length == 1, 'history_acknowledgement_unknown');
      final sentId = sent.single.clientMsgID;
      _require(sentId?.isNotEmpty == true, 'history_message_identity_unknown');
      await controller.load().timeout(_readTimeout);
      _require(
        controller.items.any((m) => m.clientMsgID == sentId),
        'history_missing_before_exit',
      );
      emit('history_message_acknowledged');

      // The server requires the creator to be the initial owner. Transfer ONLY
      // the group created above, after proving the exact marker and two users.
      stage = 'transfer';
      await checkDedicatedGroup(owner);
      await groups
          .transferGroupOwner(groupID: groupId, userID: recipient)
          .timeout(const Duration(seconds: 45));
      await checkDedicatedGroup(recipient);
      emit('ownership_transferred_to_test_recipient');
      stage = 'quit';
      checkOwner();
      await activeApp.im
          .quitGroup(groupId)
          .timeout(const Duration(seconds: 45));
      checkOwner();
      final stillJoined = await groups
          .isJoinedGroup(groupID: groupId)
          .timeout(_readTimeout);
      _require(!stillJoined, 'exit_not_confirmed');
      emit('exit_confirmed');

      stage = 'readonly';
      await controller.refreshGroupAccess().timeout(_readTimeout);
      _require(
        !controller.canSend && controller.sendBlockedReason == _leftReason,
        'readonly_state_missing',
      );
      await controller.load().timeout(_readTimeout);
      _require(
        controller.items.any((m) => m.clientMsgID == sentId),
        'history_missing_after_exit',
      );
      final ownTextIds = controller.items
          .where((m) => m.sendID == owner && m.contentType == 101)
          .map((m) => m.clientMsgID)
          .toSet();
      var blocked = false;
      var attemptedQueue = false;
      try {
        await controller
            .sendText(_blockedText, onQueued: () => attemptedQueue = true)
            .timeout(const Duration(seconds: 10));
      } on TimeoutException {
        throw const _Stop('blocked_send_outcome_unknown');
      } catch (_) {
        blocked = true;
      }
      checkOwner();
      _require(
        blocked && !attemptedQueue && !controller.sending,
        'send_not_blocked_before_queue',
      );
      await controller.load().timeout(_readTimeout);
      _require(
        controller.items
                .where((m) => m.sendID == owner && m.contentType == 101)
                .every((m) => ownTextIds.contains(m.clientMsgID)) &&
            !controller.items.any((m) => m.textElem?.content == _blockedText) &&
            controller.items.any((m) => m.clientMsgID == sentId),
        'blocked_send_changed_history',
      );
      emit('readonly_controller_verified', {
        'can_send': false,
        'chinese_reason': true,
        'history_preserved': true,
        'blocked_before_queue': true,
      });

      stage = 'ui';
      checkOwner();
      _require(
        find.byType(Navigator).evaluate().length == 1,
        'navigator_not_unique',
      );
      unawaited(
        tester
            .state<NavigatorState>(find.byType(Navigator))
            .push<void>(
              MaterialPageRoute<void>(
                builder: (_) =>
                    ChatPage(app: activeApp, conversation: conversation),
              ),
            ),
      );
      final uiWait = Stopwatch()..start();
      while (uiWait.elapsed < const Duration(seconds: 30)) {
        await tester.pump(const Duration(milliseconds: 100));
        checkOwner();
        if (find.text(_leftReason).evaluate().isNotEmpty &&
            find.text(_historyText).evaluate().isNotEmpty) {
          break;
        }
        await Future<void>.delayed(const Duration(milliseconds: 100));
      }
      final page = find.byType(ChatPage);
      _require(
        page.evaluate().length == 1 &&
            find
                .descendant(of: page, matching: find.byType(TextField))
                .evaluate()
                .isEmpty &&
            find
                .descendant(of: page, matching: find.byType(ChatComposer))
                .evaluate()
                .isEmpty &&
            find
                .descendant(of: page, matching: find.text(_leftReason))
                .evaluate()
                .isNotEmpty &&
            find
                .descendant(of: page, matching: find.text(_historyText))
                .evaluate()
                .isNotEmpty,
        'readonly_ui_not_verified',
      );
      completed = true;
      emit('readonly_ui_verified', {
        'composer_hidden': true,
        'chinese_reason': true,
        'history_visible': true,
        'dedicated_group_retained': true,
      });
    } catch (error) {
      stopped = true;
      emit('probe_stopped', {
        'stage': stage,
        'reason': error is _Stop
            ? error.reason
            : error is TimeoutException
            ? 'operation_outcome_unknown'
            : 'operation_failed',
      });
      // A mutation may have completed even if its response was lost. Stop;
      // never retry create/send/transfer/quit and never print a native error.
      throw const _Stop('see_safe_events');
    } finally {
      chat?.dispose();
      // Deliberately retain the dedicated group/history and one-shot latch.
      // Normal package must be restored by the host with adb install -r.
    }
  }, timeout: const Timeout(Duration(minutes: 12)));
}
