import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_openim_sdk/flutter_openim_sdk.dart';

import 'openim_service.dart';
import 'custom_messages.dart';
import '../core/api_error.dart';
import '../core/attachment_cache.dart';
import '../core/send_diagnostics.dart';
import '../core/file_upload_retry_policy.dart';
import '../core/file_send_fence.dart';

bool belongsToConversation(
  Message message,
  ConversationInfo conversation,
  String self,
) {
  if ((conversation.groupID ?? '').isNotEmpty) {
    return message.groupID == conversation.groupID;
  }
  final peer = conversation.userID;
  if (peer == null || peer.isEmpty || (message.groupID ?? '').isNotEmpty) {
    return false;
  }
  return (message.sendID == self && message.recvID == peer) ||
      (message.sendID == peer && message.recvID == self);
}

List<Message> mergeMessages(Iterable<Message> messages) {
  final keyed = <String, Message>{};
  final anonymous = <Message>[];
  for (final message in messages) {
    final id = message.clientMsgID ?? message.serverMsgID;
    if (id == null || id.isEmpty) {
      anonymous.add(message);
    } else {
      keyed[id] = message;
    }
  }
  return [...keyed.values, ...anonymous]..sort(
    (a, b) => (a.sendTime ?? a.createTime ?? 0).compareTo(
      b.sendTime ?? b.createTime ?? 0,
    ),
  );
}

/// The history is already ordered. Live messages and ACKs only change one row;
/// do not sort and re-key every loaded history page on each SDK callback.
List<Message> upsertMessage(List<Message> ordered, Message message) {
  final id = message.clientMsgID ?? message.serverMsgID;
  final existing = id == null || id.isEmpty
      ? -1
      : ordered.indexWhere(
          (item) => (item.clientMsgID ?? item.serverMsgID) == id,
        );
  final result = List<Message>.of(ordered);
  final timestamp = message.sendTime ?? message.createTime ?? 0;
  if (existing >= 0) {
    final previous = ordered[existing];
    if ((previous.sendTime ?? previous.createTime ?? 0) == timestamp) {
      result[existing] = message;
      return result;
    }
    result.removeAt(existing);
  }
  var low = 0, high = result.length;
  while (low < high) {
    final middle = low + ((high - low) >> 1);
    final item = result[middle];
    if ((item.sendTime ?? item.createTime ?? 0) <= timestamp) {
      low = middle + 1;
    } else {
      high = middle;
    }
  }
  result.insert(low, message);
  return result;
}

String messageSummary(Message? message, {String? selfUserId}) {
  if (message == null) return '';
  return switch (message.contentType) {
    101 => message.textElem?.content ?? '',
    106 => message.atTextElem?.text ?? '',
    114 => message.quoteElem?.text ?? '',
    102 => '[图片]',
    103 => '[语音]',
    104 => '[视频]',
    105 => '[文件] ${message.fileElem?.fileName ?? ''}',
    107 => '[聊天记录] ${message.mergeElem?.title ?? ''}',
    108 => '[名片] ${message.cardElem?.nickname ?? ''}',
    109 => '[位置]',
    110 => customMessageSummary(message),
    111 => '[消息已撤回]',
    2101 => notificationText(message, selfUserId: selfUserId),
    115 => '[表情]',
    _ =>
      message.notificationElem != null
          ? notificationText(message, selfUserId: selfUserId)
          : '[暂不支持的消息类型]',
  };
}

class ChatController extends ChangeNotifier {
  ChatController(
    this.im,
    this.conversation, {
    this.authorizeRevoke,
    this.loadGroupReadCounts,
    this.diagnosticSink,
  }) : _owner = im.userId,
       _sessionEpoch = im.sessionEpoch {
    _incoming = im.messages.stream.listen((message) {
      if (_departed) return;
      if (_active && belongsToConversation(message, conversation, _owner)) {
        message = _preserveFileAcknowledgement(message);
        if (loading && message.clientMsgID != null) {
          _arrivedDuringLoad.add(message.clientMsgID!);
        }
        _observeFileDelivery(message);
        _forgetConfirmedFailure(message);
        items = upsertMessage(items, message);
        notifyListeners();
        if (visible) unawaited(markRead());
      }
    }, onError: (Object _, StackTrace _) => _streamError('消息同步暂时中断，请稍后刷新聊天记录'));
    _invalidations = im.invalidations.stream.listen((_) {
      if (_active) unawaited(load());
    }, onError: (Object _, StackTrace _) => _streamError('聊天记录更新暂时中断，请稍后刷新'));
    _uploads = im.uploadProgress.stream.listen(
      (event) {
        if (!_active ||
            event.userId != _owner ||
            event.sessionEpoch != _sessionEpoch ||
            (!_pending.contains(event.clientMsgId) &&
                !im.outgoing.contains(event.clientMsgId))) {
          return;
        }
        im.noteOutgoingProgress(event.clientMsgId, event.percent);
        final percent = event.percent.clamp(0, 100);
        final wasRecovering =
            percent > 0 && _recoveringUploads.remove(event.clientMsgId);
        if (_progress[event.clientMsgId] == percent && !wasRecovering) return;
        _progress[event.clientMsgId] = percent;
        notifyListeners();
      },
      onError: (Object _, StackTrace _) => _streamError('发送进度暂时无法更新，正在等待发送结果'),
    );
    _groupAccessChanges = im.groupAccessChanges.stream.listen((event) {
      if (!_active ||
          event.userId != _owner ||
          event.sessionEpoch != _sessionEpoch ||
          event.groupId != conversation.groupID) {
        return;
      }
      if (event.state == GroupAccessState.left ||
          event.state == GroupAccessState.dismissed) {
        quote = null;
        if (_pending.isEmpty && !sending) {
          items = [];
          hasMore = false;
        }
      }
      notifyListeners();
    });
    im.addListener(_connectionChanged);
    if ((conversation.groupID ?? '').isNotEmpty) {
      unawaited(refreshGroupAccess());
    }
  }
  final OpenImService im;
  final ConversationInfo conversation;
  final Future<void> Function(Message message)? authorizeRevoke;

  /// The Flutter SDK has no group read-receipt callback. While this group chat
  /// is on screen, unread messages sent by us are refreshed through this.
  final Future<GroupHasReadInfo> Function(Message message)? loadGroupReadCounts;
  final void Function(Map<String, Object> event)? diagnosticSink;
  late final StreamSubscription<Message> _incoming;
  late final StreamSubscription<void> _invalidations;
  late final StreamSubscription<MessageUploadProgress> _uploads;
  late final StreamSubscription<GroupAccessChange> _groupAccessChanges;
  final String _owner;
  final int _sessionEpoch;
  final Map<String, int> _progress = {};
  final Set<String> _uncertain = {};
  final Set<String> _definiteFileFailures = {};
  final Set<String> _recoveringUploads = {};
  static const _sendFailed = '发送失败';
  List<Message> items = [];
  final Set<String> failed = {};
  bool loading = false;
  bool sending = false;
  bool hasMore = true;
  bool _visible = true;
  bool get visible => _visible;
  set visible(bool value) {
    if (_visible == value) return;
    _visible = value;
    if (!value) {
      _groupReadEpoch++;
      _stopGroupReadTimer();
    }
  }

  bool _disposed = false;
  bool _reloadRequested = false;
  final Set<String> _pending = {};
  final Set<String> _arrivedDuringLoad = {};
  String? error;
  Message? quote;
  final Map<String, Timer> _watchdogs = {};
  String? _slowPendingId;
  Future<void>? _groupAccessCheck;
  bool _groupCheckFailed = false;
  static const _groupReadInterval = Duration(seconds: 4);
  static const _groupReadBatch = 8;
  static const _groupReadConcurrency = 3;
  Timer? _groupReadTimer;
  Future<void>? _groupReadFlight;
  int _groupReadEpoch = 0;
  int _groupReadFlightEpoch = -1;
  final Set<String> _groupReadSettled = {};

  bool get _isGroup => (conversation.groupID ?? '').isNotEmpty;
  bool get _departed {
    final id = conversation.groupID ?? '';
    if (id.isEmpty) return false;
    final access = im.groupAccess(id);
    return access == GroupAccessState.left ||
        access == GroupAccessState.dismissed;
  }
  bool get canSend =>
      _active &&
      im.ready &&
      (!_isGroup ||
          im.groupAccess(conversation.groupID!) == GroupAccessState.member);

  String? get sendBlockedReason {
    if (!_isGroup) return null;
    return switch (im.groupAccess(conversation.groupID!)) {
      GroupAccessState.left => '无法在已退出群聊中发送消息',
      GroupAccessState.dismissed => '群聊已解散，无法发送消息',
      GroupAccessState.unknown =>
        _groupCheckFailed ? '暂时无法确认群成员状态，请稍后重试' : '正在确认群聊状态…',
      GroupAccessState.member => null,
    };
  }

  void _connectionChanged() {
    if (!_active) return;
    if (im.ready &&
        _isGroup &&
        im.groupAccess(conversation.groupID!) == GroupAccessState.unknown) {
      unawaited(refreshGroupAccess());
    }
    notifyListeners();
  }

  Future<void> refreshGroupAccess({bool force = false}) {
    if (!_active || !im.ready || !_isGroup) return Future<void>.value();
    if (_groupAccessCheck != null) {
      // A permission denial must not reuse a request started before it.
      return force
          ? _groupAccessCheck!.then((_) => refreshGroupAccess(force: true))
          : _groupAccessCheck!;
    }
    final groupId = conversation.groupID!;
    _groupCheckFailed = false;
    final pending = () async {
      try {
        await im.checkGroupAccess(groupId, force: force);
      } catch (_) {
        if (_active && conversation.groupID == groupId) {
          _groupCheckFailed = true;
        }
      } finally {
        if (_active && conversation.groupID == groupId) notifyListeners();
      }
    }();
    _groupAccessCheck = pending;
    return pending.whenComplete(() {
      if (identical(_groupAccessCheck, pending)) _groupAccessCheck = null;
    });
  }

  Future<void> _ensureCanSend() async {
    if (!_active || !im.ready) throw const ApiError('聊天连接尚未就绪，请稍后重试');
    if (_isGroup &&
        im.groupAccess(conversation.groupID!) == GroupAccessState.unknown) {
      await refreshGroupAccess();
    }
    if (!canSend) throw ApiError(sendBlockedReason ?? '聊天连接已变化，请稍后重试');
  }

  void _streamError(String message) {
    if (!_active) return;
    error = message;
    notifyListeners();
  }

  bool get _active =>
      !_disposed && im.userId == _owner && im.sessionEpoch == _sessionEpoch;
  bool isPending(Message message) {
    final id = message.clientMsgID;
    if (id == null || id.isEmpty) return false;
    if (_pending.contains(id)) return true;
    return im.outgoing.contains(id) &&
        message.sendID == _owner &&
        belongsToConversation(message, conversation, _owner);
  }

  bool isUncertain(Message message) =>
      _active &&
      message.contentType == 105 &&
      message.status != 2 &&
      message.sendID == _owner &&
      belongsToConversation(message, conversation, _owner) &&
      !isPending(message) &&
      (_uncertain.contains(message.clientMsgID) ||
          FileSendFence.contains(message.localEx));
  String? uncertaintyLabel(Message message) => null;
  String? failureLabel(Message message) =>
      isFailed(message) ? _sendFailed : null;
  bool isFailed(Message message) =>
      _active &&
      message.status != 2 &&
      (message.clientMsgID?.trim().isNotEmpty ?? false) &&
      message.sendID == _owner &&
      belongsToConversation(message, conversation, _owner) &&
      !isPending(message) &&
      (isUncertain(message) ||
          failed.contains(message.clientMsgID) ||
          message.status == 3);

  void _forgetConfirmedFailure(Message message) {
    if (message.status == 2 &&
        message.sendID == _owner &&
        belongsToConversation(message, conversation, _owner)) {
      failed.remove(message.clientMsgID);
      _uncertain.remove(message.clientMsgID);
      _definiteFileFailures.remove(message.clientMsgID);
      if (error == _sendFailed &&
          _uncertain.isEmpty &&
          failed.isEmpty &&
          !items.any(
            (row) => row.clientMsgID != message.clientMsgID && isFailed(row),
          )) {
        error = null;
      }
    }
  }

  void _observeFileDelivery(Message message) {
    final id = message.clientMsgID;
    if (message.contentType != 105 ||
        id == null ||
        id.isEmpty ||
        message.sendID != _owner ||
        !belongsToConversation(message, conversation, _owner) ||
        message.status == 2) {
      return;
    }
    if (_definiteFileFailures.contains(id) && !_pending.contains(id)) {
      // A history request may have captured the fence before a proven
      // pre-message failure was durably cleared. That old snapshot cannot
      // undo the newer local decision.
      message.localEx = FileSendFence.restore(message.localEx);
      return;
    }
    if (_uncertain.contains(id) ||
        FileSendFence.contains(message.localEx) ||
        items.any((row) => row.clientMsgID == id && isUncertain(row))) {
      _uncertain.add(id);
      // A stale history snapshot lacking localEx must not erase the fence.
      // Preserve that snapshot's own metadata inside the envelope as well.
      message.localEx = FileSendFence.mark(message.localEx);
    }
  }

  Message _preserveFileAcknowledgement(Message message) {
    if (message.contentType != 105 ||
        !const {1, 3}.contains(message.status) ||
        message.sendID != _owner ||
        !belongsToConversation(message, conversation, _owner)) {
      return message;
    }
    for (final row in items) {
      if (row.clientMsgID == message.clientMsgID &&
          row.status == 2 &&
          row.sendID == _owner &&
          belongsToConversation(row, conversation, _owner)) {
        return row;
      }
    }
    return message;
  }

  Message _latestFailedMessage(Message requested) {
    final id = requested.clientMsgID;
    if (id == null ||
        id.trim().isEmpty ||
        requested.sendID != _owner ||
        !belongsToConversation(requested, conversation, _owner)) {
      throw StateError('这条消息不能在当前会话中重试');
    }
    final index = items.indexWhere((item) => item.clientMsgID == id);
    if (index < 0 || !isFailed(items[index])) {
      throw StateError('这条消息已更新或不再需要重试');
    }
    return items[index];
  }

  int? attachmentProgress(Message message) {
    final id = message.clientMsgID;
    if (id == null ||
        ![102, 103, 104, 105].contains(message.contentType) ||
        !isPending(message)) {
      return null;
    }
    // A retry must not keep showing the percentage from the attempt that failed.
    if (_recoveringUploads.contains(id)) return null;
    return _progress[id] ?? im.outgoingProgressOf(id);
  }

  String? pendingLabel(Message message) {
    if (!isPending(message)) return null;
    final percent = attachmentProgress(message);
    if (percent == null) return '发送中';
    return percent < 100 ? '上传中 $percent%' : '发送中';
  }

  Future<void> load({bool older = false}) async {
    if (!_active || !im.ready) return;
    if (_departed && _pending.isEmpty && !sending) {
      items = [];
      hasMore = false;
      notifyListeners();
      return;
    }
    if (!older && _isGroup) unawaited(refreshGroupAccess());
    if (loading) {
      if (!older) _reloadRequested = true;
      return;
    }
    if (older && !hasMore) return;
    loading = true;
    _arrivedDuringLoad.clear();
    error = null;
    notifyListeners();
    try {
      final result = await im.sdk.messageManager.getAdvancedHistoryMessageList(
        conversationID: conversation.conversationID,
        startMsg: older && items.isNotEmpty ? items.first : null,
        count: 40,
      );
      if (!_active) return;
      if (_departed && _pending.isEmpty && !sending) {
        items = [];
        hasMore = false;
        return;
      }
      if (result.errCode != null && result.errCode != 0) {
        throw StateError('History failed');
      }
      final page = (result.messageList ?? [])
          .map(_preserveFileAcknowledgement)
          .toList();
      for (final message in items) {
        if (isUncertain(message) && message.clientMsgID != null) {
          _uncertain.add(message.clientMsgID!);
        }
      }
      for (final message in page) {
        _observeFileDelivery(message);
        _forgetConfirmedFailure(message);
      }
      // The SDK's refreshed history is authoritative for that window (including
      // deletions and revocations). Preserve older pages and unsent local work.
      final firstTime = page.isEmpty
          ? null
          : page
                .map((m) => m.sendTime ?? m.createTime ?? 0)
                .reduce((a, b) => a < b ? a : b);
      final retained = older
          ? items
          : items.where(
              (m) =>
                  failed.contains(m.clientMsgID) ||
                  isUncertain(m) ||
                  _pending.contains(m.clientMsgID) ||
                  _arrivedDuringLoad.contains(m.clientMsgID) ||
                  (firstTime != null &&
                      (m.sendTime ?? m.createTime ?? 0) < firstTime),
            );
      items = mergeMessages([...retained, ...page]);
      hasMore = result.isEnd != true && page.length >= 40;
      // History puts the send-time snapshot back on screen. Forget earlier
      // server results for this window and do not apply a refresh that was
      // aimed at the objects just replaced.
      if (!older) {
        _groupReadSettled.clear();
        _groupReadEpoch++;
      }
      if (visible) {
        await markRead();
        if (!older) unawaited(refreshVisibleGroupReads());
      }
    } catch (_) {
      if (_active) error = '聊天记录加载失败，请重试';
    } finally {
      if (_active) {
        loading = false;
        notifyListeners();
        if (_reloadRequested) {
          _reloadRequested = false;
          unawaited(load());
        }
      }
    }
  }

  Future<void> markRead() async {
    if (!_active || !visible || !im.ready) return;
    try {
      await im.sdk.conversationManager.markConversationMessageAsRead(
        conversationID: conversation.conversationID,
      );
    } catch (_) {}
  }

  Future<void> sendText(
    String text, {
    VoidCallback? onQueued,
    Map<String, String> mentions = const {},
  }) async {
    if (text.trim().isEmpty) return;
    final quoted = quote;
    await _createAndSend(
      () => mentions.isNotEmpty
          ? im.sdk.messageManager.createTextAtMessage(
              text: text,
              atUserIDList: mentions.keys.toList(),
              atUserInfoList: mentions.entries
                  .where((entry) => entry.key != 'AtAllTag')
                  .map(
                    (entry) => AtUserInfo(
                      atUserID: entry.key,
                      groupNickname: entry.value,
                    ),
                  )
                  .toList(),
              quoteMessage: quoted,
            )
          : quoted == null
          ? im.sdk.messageManager.createTextMessage(text: text)
          : im.sdk.messageManager.createQuoteMessage(
              text: text,
              quoteMsg: quoted,
            ),
      onQueued: () {
        quote = null;
        onQueued?.call();
      },
    );
  }

  Future<void> sendSticker(Map<String, dynamic> payload) => _createAndSend(
    () => im.sdk.messageManager.createCustomMessage(
      data: jsonEncode(payload),
      extension: 'linkx.sticker.v1',
      description: '[表情] ${payload['name']}',
    ),
  );

  Future<void> sendImage(String path, {VoidCallback? onQueued}) =>
      _createAndSend(
        () => im.sdk.messageManager.createImageMessageFromFullPath(
          imagePath: path,
        ),
        onQueued: onQueued,
      );
  Future<void> sendVoice(String path, int seconds, {VoidCallback? onQueued}) =>
      _createAndSend(
        () => im.sdk.messageManager.createSoundMessageFromFullPath(
          soundPath: path,
          duration: seconds,
        ),
        onQueued: onQueued,
      );
  Future<void> sendVideo(
    String path,
    String snapshot,
    int seconds, {
    VoidCallback? onQueued,
  }) => _createAndSend(
    () => im.sdk.messageManager.createVideoMessageFromFullPath(
      videoPath: path,
      videoType: path.split('.').last.toLowerCase(),
      duration: seconds,
      snapshotPath: snapshot,
    ),
    onQueued: onQueued,
  );
  Future<void> sendFile(String path, String name, {VoidCallback? onQueued}) =>
      _createAndSend(
        () => im.sdk.messageManager.createFileMessageFromFullPath(
          filePath: path,
          fileName: name,
        ),
        onQueued: onQueued,
      );

  Future<void> send(Message message) => _createAndSend(
    () async => message,
    retry: failed.contains(message.clientMsgID) || message.status == 3,
  );

  Future<void> retryFailed(Message message) =>
      _createAndSend(() async => message, retry: true, failedRetryOnly: true);

  bool _mentionsEveryone(Message message) =>
      message.atTextElem?.atUserList?.contains('AtAllTag') ?? false;

  Future<void> _ensureMentionPermission(Message message) async {
    if (!_isGroup) throw const ApiError('只能在群聊中提醒所有人');
    if (!canSend) throw ApiError(sendBlockedReason ?? '聊天连接已变化，请稍后重试');
    final groupId = conversation.groupID!;
    late final List<GroupMembersInfo> members;
    try {
      members = await im.sdk.groupManager.getGroupMembersInfo(
        groupID: groupId,
        userIDList: [_owner],
      );
    } catch (_) {
      throw const ApiError('群权限暂时无法确认，请稍后重试');
    }
    if (!_active || !im.ready || conversation.groupID != groupId) {
      throw const ApiError('聊天连接已变化，消息未发送，请重试');
    }
    if (!canSend) throw ApiError(sendBlockedReason ?? '当前会话无法发送消息');
    final member = members
        .where((item) => item.groupID == groupId && item.userID == _owner)
        .firstOrNull;
    if (member == null || (member.roleLevel ?? 0) < 60) {
      throw const ApiError('只有群主和管理员可以提醒所有人，请移除 @所有人后重试');
    }
  }

  Future<void> _createAndSend(
    Future<Message> Function() create, {
    VoidCallback? onQueued,
    bool retry = false,
    bool failedRetryOnly = false,
  }) async {
    if (!_active || !im.ready) throw StateError('聊天连接尚未就绪，请稍后重试');
    await _ensureCanSend();
    // Lock only while this message is prepared. The upload continues after the
    // composer is released, and after this page is closed.
    var ownsComposer = false;
    if (sending) throw StateError('上一条消息正在发送，请稍后再试');
    sending = true;
    ownsComposer = true;
    void releaseComposer() {
      if (!ownsComposer) return;
      sending = false;
      ownsComposer = false;
    }

    final trace = SendDiagnostics(sink: diagnosticSink)..retry = retry;
    trace.enter(SendStage.create);
    error = null;
    notifyListeners();
    try {
      var message = await create().timeout(
        const Duration(seconds: 20),
        onTimeout: () => throw StateError('准备消息超时，内容未发送，请重试'),
      );
      if (!_active || !im.ready) throw StateError('聊天连接已变化，消息未发送，请重试');
      if (isUncertain(message) ||
          items.any(
            (row) => row.clientMsgID == message.clientMsgID && isUncertain(row),
          )) {
        if (!retry) throw StateError(_sendFailed);
      }
      if (!canSend) throw ApiError(sendBlockedReason ?? '当前会话无法发送消息');
      // The row may have been replaced by history or a late ACK since the tap.
      // Resolve and validate it after the asynchronous boundary, before changing
      // its recipients or handing the original client message ID to the SDK.
      if (failedRetryOnly) message = _latestFailedMessage(message);
      // The picker may have been opened before a demotion. Validate the actual
      // outgoing message, also covering retained failed-message retries.
      if (_mentionsEveryone(message)) {
        await _ensureMentionPermission(message);
        // A late ACK may have replaced a failed row during the role request.
        if (failedRetryOnly || retry) message = _latestFailedMessage(message);
      }
      if (!_active || !im.ready) throw StateError('聊天连接已变化，消息未发送，请重试');
      if (!canSend) throw ApiError(sendBlockedReason ?? '当前会话无法发送消息');
      final id = message.clientMsgID;
      trace.contentType = message.contentType;
      if (id == null || id.trim().isEmpty) {
        throw StateError('消息未能准备完成，内容未发送，请重试');
      }
      if (_pending.contains(id) || im.outgoing.contains(id)) {
        throw StateError('上一条消息正在发送，请稍后再试');
      }
      message.sendID = _owner;
      message.recvID = conversation.userID;
      message.groupID = conversation.groupID;
      _pending.add(id);
      im.beginOutgoing(id);
      _definiteFileFailures.remove(id);
      _progress.remove(message.clientMsgID);
      failed.remove(message.clientMsgID);
      items = upsertMessage(items, message);
      var nativeStarted = false;
      var fenceWriteUncertain = false;
      try {
        trace.enter(SendStage.queue);
        // UI callbacks may fail after taking ownership of a queued attachment.
        // Keep this inside the same failure/finally boundary as native send so
        // that the existing message remains retryable and pending locks clear.
        onQueued?.call();
        // The native upload keeps this message pending. The composer can send
        // the next message, and leaving the page must not cancel this one.
        releaseComposer();
        notifyListeners();
        _watchdogs[id]?.cancel();
        _watchdogs[id] = Timer(const Duration(seconds: 60), () {
          if (!_active || !_pending.contains(id)) return;
          _slowPendingId = id;
          // A native upload cannot be cancelled here. Do not call a slow ACK a
          // failed send or enable a duplicate retry while it is still running.
          notifyListeners();
        });
        // The SDK future includes upload, message send and response decoding.
        trace.enter(SendStage.sdkSend);
        if (message.contentType == 105) {
          final marked = FileSendFence.mark(message.localEx);
          // The first native insert persists localEx with the message before
          // upload. A retry reuses an existing DB row, so fence it first.
          if (retry || message.status == 3) {
            fenceWriteUncertain = true;
            await im.sdk.messageManager.setMessageLocalEx(
              conversationID: conversation.conversationID,
              clientMsgID: id,
              localEx: marked,
            );
            fenceWriteUncertain = false;
            if (!_active || !im.ready) {
              throw StateError('聊天连接已变化，消息未发送，请重试');
            }
            if (items.any(
              (row) =>
                  row.clientMsgID == id &&
                  row.status == 2 &&
                  row.sendID == _owner &&
                  belongsToConversation(row, conversation, _owner),
            )) {
              trace.enter(SendStage.acknowledge);
              trace.succeeded();
              return;
            }
          }
          message.localEx = marked;
        }
        nativeStarted = true;
        final sent = await _sendWithUploadRecovery(message, trace);
        // A returned SDK object is not proof of successful delivery by itself.
        // Only an acknowledged message for this owner and conversation can
        // replace the queued row or make its attachment eligible for cleanup.
        final acknowledged =
            sent.clientMsgID == id &&
            sent.status == 2 &&
            sent.sendID == _owner &&
            belongsToConversation(sent, conversation, _owner);
        if (acknowledged) {
          trace.enter(SendStage.acknowledge);
          trace.succeeded();
          // Clear the in-flight mark first, then hand the ACK to whatever
          // chat is open now. The page that started the send may already be gone.
          im.endOutgoing(id);
          im.publishMessage(sent);
          final cache = AttachmentCache.forUser(_owner);
          for (final path in [
            message.soundElem?.soundPath,
            message.pictureElem?.sourcePath,
            message.videoElem?.snapshotPath,
            message.fileElem?.filePath,
          ]) {
            if (path != null && path.isNotEmpty) {
              unawaited(cache.allowCleanup(path));
            }
          }
        } else {
          trace.enter(SendStage.acknowledge);
          throw StateError(_sendFailed);
        }
        if (!_active) return;
        failed.remove(message.clientMsgID);
        _uncertain.remove(id);
        items = upsertMessage(items, sent);
      } catch (failure, stack) {
        // A history/incoming ACK may arrive between the native failure and
        // this callback. It remains authoritative over a local error.
        if (_active &&
            items.any(
              (row) =>
                  row.clientMsgID == id &&
                  row.status == 2 &&
                  row.sendID == _owner &&
                  belongsToConversation(row, conversation, _owner),
            )) {
          trace.enter(SendStage.acknowledge);
          trace.succeeded();
          failed.remove(id);
          _uncertain.remove(id);
          error = null;
          return;
        }
        trace.failed(failure, stack, progress: _progress[id]);
        // Permission denial is not proof of departure (mute/admin restrictions
        // also use it). Reconcile membership before choosing the user message.
        final groupPermissionDenied =
            _isGroup && failure is PlatformException && failure.code == '1002';
        if (_active && groupPermissionDenied) {
          await refreshGroupAccess(force: true);
        }
        var uncertain =
            message.contentType == 105 &&
            (fenceWriteUncertain ||
                (nativeStarted &&
                    (trace.stage == SendStage.acknowledge ||
                        !_definiteFileUploadFailure(failure))));
        if (_active && message.contentType == 105 && !uncertain) {
          // Clear only after a proven pre-message failure. No write is needed
          // on ACK: status=2 always wins, including over a stale persisted fence.
          final restored = FileSendFence.restore(message.localEx);
          if (FileSendFence.contains(message.localEx)) {
            try {
              await im.sdk.messageManager.setMessageLocalEx(
                conversationID: conversation.conversationID,
                clientMsgID: id,
                localEx: restored ?? '',
              );
              if (_active) {
                message.localEx = restored;
                _uncertain.remove(id);
                for (final row in items) {
                  if (row.clientMsgID == id &&
                      row.sendID == _owner &&
                      belongsToConversation(row, conversation, _owner)) {
                    row.localEx = FileSendFence.restore(row.localEx);
                  }
                }
              }
            } catch (_) {
              // A failed persistence acknowledgement cannot authorize a retry
              // after restart; retain the fence and ask for reconciliation.
              uncertain = true;
            }
          }
        }
        if (_active &&
            items.any(
              (row) =>
                  row.clientMsgID == id &&
                  row.status == 2 &&
                  row.sendID == _owner &&
                  belongsToConversation(row, conversation, _owner),
            )) {
          failed.remove(id);
          _uncertain.remove(id);
          error = null;
          return;
        }
        if (_active) {
          if (uncertain) {
            failed.remove(id);
            _uncertain.add(id);
          } else {
            failed.add(id);
            if (message.contentType == 105) _definiteFileFailures.add(id);
          }
          error = sendBlockedReason ??
              (groupPermissionDenied ? '当前没有在该群发送消息的权限' : null);
        }
        if (_active && _isGroup && !canSend && sendBlockedReason != null) {
          throw ApiError(sendBlockedReason!);
        }
        if (groupPermissionDenied) {
          throw const ApiError('当前没有在该群发送消息的权限，请检查群聊状态');
        }
        rethrow;
      } finally {
        _watchdogs.remove(id)?.cancel();
        if (_slowPendingId == id) _slowPendingId = null;
        _pending.remove(message.clientMsgID);
        _progress.remove(message.clientMsgID);
        _recoveringUploads.remove(id);
        im.endOutgoing(id);
        if (_active) notifyListeners();
      }
    } catch (failure, stack) {
      trace.failed(failure, stack);
      rethrow;
    } finally {
      if (ownsComposer && _active) {
        sending = false;
        notifyListeners();
      }
    }
  }

  bool _definiteFileUploadFailure(Object failure) {
    final origin = im.origins.current;
    return origin != null &&
        FileUploadRetryPolicy.allows(
          error: failure,
          apiOrigin: origin,
          retriesUsed: 0,
        );
  }

  Future<Message> _sendWithUploadRecovery(
    Message message,
    SendDiagnostics trace,
  ) async {
    final id = message.clientMsgID!;
    final peer = conversation.userID;
    final group = conversation.groupID;
    final conversationId = conversation.conversationID;
    final conversationType = conversation.conversationType;
    final origin = im.origins.current;
    final snapshot = await _FileUploadSnapshot.capture(message);

    bool sameSession() =>
        _active &&
        im.ready &&
        conversation.userID == peer &&
        conversation.groupID == group &&
        conversation.conversationID == conversationId &&
        conversation.conversationType == conversationType &&
        im.origins.current == origin;

    Message? confirmed() {
      if (!sameSession()) return null;
      for (final row in items) {
        if (row.clientMsgID == id &&
            row.status == 2 &&
            row.sendID == _owner &&
            belongsToConversation(row, conversation, _owner)) {
          return row;
        }
      }
      return null;
    }

    bool recoverableRow() {
      if (!sameSession() || !canSend || !_pending.contains(id)) return false;
      final rows = items.where((row) => row.clientMsgID == id);
      return rows.length == 1 &&
          snapshot != null &&
          snapshot.matches(message) &&
          snapshot.matches(rows.single) &&
          rows.single.status != 2 &&
          rows.single.sendID == _owner &&
          belongsToConversation(rows.single, conversation, _owner);
    }

    var retriesUsed = 0;
    while (true) {
      if (!sameSession()) throw StateError('聊天连接已变化，请稍后重试');
      if (!canSend) throw ApiError(sendBlockedReason ?? '当前会话无法发送消息');
      if (_mentionsEveryone(message)) {
        await _ensureMentionPermission(message);
        if (!sameSession()) throw StateError('聊天连接已变化，请稍后重试');
        if (!canSend) throw ApiError(sendBlockedReason ?? '当前会话无法发送消息');
        final ack = confirmed();
        if (ack != null) return ack;
      }
      try {
        return await im.sdk.messageManager.sendMessage(
          message: message,
          operationID: trace.operationId(retriesUsed),
          userID: peer,
          groupID: group,
          offlinePushInfo: OfflinePushInfo(
            title: '新消息',
            desc: '',
            iOSPushSound: 'linkx-message.wav',
            ex: jsonEncode({
              'conversationID': conversationId,
              'conversationType': conversationType,
              'userID': peer ?? '',
              'groupID': group ?? '',
            }),
          ),
        );
      } catch (failure) {
        // Only a terminal native upload error reaches here. A pending/slow
        // send has no timeout wrapper and can never enter automatic recovery.
        final ack = confirmed();
        if (ack != null) return ack;
        if (origin == null ||
            !recoverableRow() ||
            !FileUploadRetryPolicy.allows(
              error: failure,
              apiOrigin: origin,
              retriesUsed: retriesUsed,
            )) {
          rethrow;
        }
        final unchanged = await snapshot!.unchanged();
        final checkedAck = confirmed();
        if (checkedAck != null) return checkedAck;
        if (!unchanged || !recoverableRow()) rethrow;
        _recoveringUploads.add(id);
        _progress.remove(id);
        im.outgoingProgress.remove(id);
        notifyListeners();
        await Future<void>.delayed(FileUploadRetryPolicy.delay);
        final lateAck = confirmed();
        if (lateAck != null) return lateAck;
        if (!recoverableRow()) rethrow;
        final stillUnchanged = await snapshot.unchanged();
        final finalAck = confirmed();
        if (finalAck != null) return finalAck;
        // File IO is asynchronous: check identity again after it, immediately
        // before re-entering native send with exactly the original message ID.
        if (!stillUnchanged || !recoverableRow()) rethrow;
        retriesUsed++;
        trace.recoveringUpload(
          failure,
          progress: _progress[id],
          attempt: retriesUsed,
        );
      }
    }
  }

  void setQuote(Message? message) {
    if (message != null && !canSend) return;
    quote = message;
    notifyListeners();
  }

  Future<void> saveDraft(String text) async {
    if (!_active || !im.ready) return;
    try {
      await im.sdk.conversationManager.setConversationDraft(
        conversationID: conversation.conversationID,
        draftText: text,
      );
    } catch (_) {}
  }

  Future<void> revoke(Message message) async {
    if (!_active ||
        !im.ready ||
        !belongsToConversation(message, conversation, im.userId) ||
        (message.clientMsgID ?? '').isEmpty ||
        isRevokeNotice(message) ||
        [1, 3].contains(message.status)) {
      throw const ApiError('该消息当前不能撤回');
    }
    final self = im.userId;
    if (authorizeRevoke != null) {
      await authorizeRevoke!(message);
    } else if (message.sendID != self) {
      throw const ApiError('没有撤回该成员消息的权限');
    }
    if (!_active || !im.ready || im.userId != self) {
      throw const ApiError('聊天会话已改变');
    }
    await im.sdk.messageManager.revokeMessage(
      conversationID: conversation.conversationID,
      clientMsgID: message.clientMsgID!,
    );
    await load();
  }

  void updateGroupReadStatus(String clientMsgId, GroupHasReadInfo status) {
    if (!_active || clientMsgId.isEmpty) return;
    // The send-time snapshot often omits unreadCount, which parses as 0.
    // Only a server response may decide that nobody is left to read it.
    if ((status.unreadCount ?? 0) <= 0) {
      _groupReadSettled.add(clientMsgId);
    } else {
      _groupReadSettled.remove(clientMsgId);
    }
    var changed = false;
    for (final message in items) {
      if (message.clientMsgID != clientMsgId) continue;
      final current = message.attachedInfoElem?.groupHasReadInfo;
      if (current?.hasReadCount == status.hasReadCount &&
          current?.unreadCount == status.unreadCount) {
        continue;
      }
      message.attachedInfoElem ??= AttachedInfoElem.fromJson({});
      message.attachedInfoElem!.groupHasReadInfo = status;
      changed = true;
    }
    if (changed) notifyListeners();
  }

  bool get _groupReadRefreshEnabled =>
      _active && visible && im.ready && _isGroup && loadGroupReadCounts != null;

  void _stopGroupReadTimer() {
    _groupReadTimer?.cancel();
    _groupReadTimer = null;
  }

  void _ensureGroupReadTimer() {
    if (_groupReadTimer != null || loadGroupReadCounts == null || !_isGroup) {
      return;
    }
    _groupReadTimer = Timer.periodic(_groupReadInterval, (_) {
      if (!_active || !visible) {
        _stopGroupReadTimer();
        return;
      }
      unawaited(refreshVisibleGroupReads());
    });
  }

  bool _shouldQueryGroupRead(Message message) {
    final id = message.clientMsgID;
    return message.sendID == _owner &&
        id != null &&
        id.isNotEmpty &&
        !_groupReadSettled.contains(id) &&
        (message.seq ?? 0) > 0 &&
        !isRevokeNotice(message) &&
        message.status != 1 &&
        message.status != 3;
  }

  List<Message> _groupReadTargets() {
    final pending = items.where(_shouldQueryGroupRead).toList()
      ..sort((a, b) {
        final aUnread =
            (a.attachedInfoElem?.groupHasReadInfo?.unreadCount ?? 0) > 0
            ? 1
            : 0;
        final bUnread =
            (b.attachedInfoElem?.groupHasReadInfo?.unreadCount ?? 0) > 0
            ? 1
            : 0;
        final byUnread = bUnread.compareTo(aUnread);
        if (byUnread != 0) return byUnread;
        return (b.sendTime ?? b.createTime ?? 0).compareTo(
          a.sendTime ?? a.createTime ?? 0,
        );
      });
    if (pending.length <= _groupReadBatch) return pending;
    return pending.sublist(0, _groupReadBatch);
  }

  /// Re-reads our own group messages. A send-time count of zero is not final
  /// until the server says nobody is still unread. A hidden, disposed, or
  /// replaced history window cannot apply the result.
  Future<void> refreshVisibleGroupReads() {
    if (!_groupReadRefreshEnabled) return Future<void>.value();
    if (_groupReadFlight != null && _groupReadFlightEpoch == _groupReadEpoch) {
      return _groupReadFlight!;
    }
    final epoch = _groupReadEpoch;
    final run = _refreshVisibleGroupReads(epoch);
    _groupReadFlight = run;
    _groupReadFlightEpoch = epoch;
    return run.whenComplete(() {
      if (identical(_groupReadFlight, run)) _groupReadFlight = null;
    });
  }

  Future<void> _refreshVisibleGroupReads(int epoch) async {
    if (!_groupReadRefreshEnabled || epoch != _groupReadEpoch) return;
    final targets = _groupReadTargets();
    _ensureGroupReadTimer();
    if (targets.isEmpty) return;
    var cursor = 0;
    Future<void> worker() async {
      while (_groupReadRefreshEnabled && epoch == _groupReadEpoch) {
        if (cursor >= targets.length) return;
        final message = targets[cursor++];
        final id = message.clientMsgID;
        if (id == null || id.isEmpty) continue;
        try {
          final status = await loadGroupReadCounts!(message);
          if (!_groupReadRefreshEnabled || epoch != _groupReadEpoch) return;
          updateGroupReadStatus(id, status);
        } catch (_) {}
      }
    }

    final width = targets.length < _groupReadConcurrency
        ? targets.length
        : _groupReadConcurrency;
    await Future.wait(List<Future<void>>.generate(width, (_) => worker()));
  }

  @override
  void dispose() {
    _disposed = true;
    _groupReadEpoch++;
    _stopGroupReadTimer();
    im.removeListener(_connectionChanged);
    for (final timer in _watchdogs.values) {
      timer.cancel();
    }
    _watchdogs.clear();
    unawaited(_incoming.cancel().catchError((Object _) {}));
    unawaited(_invalidations.cancel().catchError((Object _) {}));
    unawaited(_uploads.cancel().catchError((Object _) {}));
    unawaited(_groupAccessChanges.cancel().catchError((Object _) {}));
    super.dispose();
  }
}

/// Copies prepared by FileAttachmentPreparer are immutable. Record the exact
/// file/metadata before native send, and fail closed if anything changes while
/// waiting for a recoverable upload failure. No original file is modified.
class _FileUploadSnapshot {
  _FileUploadSnapshot(
    this.id,
    this.path,
    this.name,
    this.declaredSize,
    this.stat,
  );

  final String id;
  final String path;
  final String? name;
  final int? declaredSize;
  final FileStat stat;

  static Future<_FileUploadSnapshot?> capture(Message message) async {
    if (message.contentType != 105 ||
        (message.fileElem?.fileSize ?? 0) <= 0 ||
        (message.fileElem?.sourceUrl?.isNotEmpty ?? false)) {
      return null;
    }
    final path = message.fileElem?.filePath;
    final id = message.clientMsgID;
    if (path == null || path.isEmpty || id == null || id.isEmpty) return null;
    try {
      final stat = await File(path).stat();
      if (stat.type != FileSystemEntityType.file ||
          stat.size != message.fileElem?.fileSize) {
        return null;
      }
      return _FileUploadSnapshot(
        id,
        path,
        message.fileElem?.fileName,
        message.fileElem?.fileSize,
        stat,
      );
    } catch (_) {
      return null;
    }
  }

  bool matches(Message message) =>
      message.clientMsgID == id &&
      message.contentType == 105 &&
      message.fileElem?.filePath == path &&
      message.fileElem?.fileName == name &&
      message.fileElem?.fileSize == declaredSize &&
      (message.fileElem?.sourceUrl?.isEmpty ?? true);

  Future<bool> unchanged() async {
    try {
      final current = await File(path).stat();
      return current.type == FileSystemEntityType.file &&
          current.size == stat.size &&
          current.modified == stat.modified;
    } catch (_) {
      return false;
    }
  }
}
