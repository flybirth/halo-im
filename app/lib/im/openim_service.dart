import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_openim_sdk/flutter_openim_sdk.dart';
import 'package:path_provider/path_provider.dart';

import '../core/runtime_origins.dart';
import '../core/session_vault.dart';
import 'purged_groups.dart';

class MessageUploadProgress {
  const MessageUploadProgress({
    required this.userId,
    required this.sessionEpoch,
    required this.clientMsgId,
    required this.percent,
  });
  final String userId, clientMsgId;
  final int sessionEpoch, percent;
}

class ConversationBatchResult {
  const ConversationBatchResult(this.completed, this.failed);
  final Set<String> completed, failed;
}

enum GroupAccessState { unknown, member, left, dismissed }

class GroupAccessChange {
  const GroupAccessChange({
    required this.userId,
    required this.sessionEpoch,
    required this.groupId,
    required this.state,
  });
  final String userId, groupId;
  final int sessionEpoch;
  final GroupAccessState state;
}

class OpenImService extends ChangeNotifier {
  OpenImService(
    this.origins,
    this.platformId, {
    String Function()? imToken,
    PurgedGroupIds? purgedGroups,
  }) : _imTokenProvider = imToken,
       _purgedGroups = purgedGroups ?? PurgedGroupIds();
  final RuntimeOrigins origins;
  final int platformId;
  final String Function()? _imTokenProvider;
  final PurgedGroupIds _purgedGroups;
  final Set<String> _purgedGroupIds = {};
  final Set<String> _purgeDeletes = {};
  String _sessionImToken = '';
  final sdk = OpenIM.iMManager;
  final messages = StreamController<Message>.broadcast();
  final businessMessages = StreamController<String>.broadcast();
  final uploadProgress = StreamController<MessageUploadProgress>.broadcast();
  final outgoing = <String>{};
  final outgoingProgress = <String, int>{};

  /// The chat page can close while a file is still uploading. The native send
  /// stays on this service so the next visit can show the same transfer.
  void beginOutgoing(String clientMsgId) {
    if (clientMsgId.isEmpty) return;
    outgoing.add(clientMsgId);
  }

  void noteOutgoingProgress(String clientMsgId, int percent) {
    if (!outgoing.contains(clientMsgId)) return;
    outgoingProgress[clientMsgId] = percent.clamp(0, 100);
  }

  int? outgoingProgressOf(String clientMsgId) => outgoingProgress[clientMsgId];

  void endOutgoing(String clientMsgId) {
    final tracked = outgoing.remove(clientMsgId);
    outgoingProgress.remove(clientMsgId);
    if (tracked && !_disposed) notifyListeners();
  }

  void publishMessage(Message message) {
    if (!messages.isClosed) messages.add(message);
  }

  final invalidations = StreamController<void>.broadcast();
  final socialChanges = StreamController<void>.broadcast();
  final groupAccessChanges = StreamController<GroupAccessChange>.broadcast();
  final Map<String, GroupAccessState> _groupAccess = {};
  final Map<String, int> _groupAccessRevision = {};
  Set<String>? _joinedGroupIds;
  DateTime? _joinedGroupIdsAt;
  Future<Set<String>>? _joinedGroupsRequest;
  (String, int, int, Uri, String)? _joinedGroupsIdentity;
  int _membershipGeneration = 0;
  List<ConversationInfo> _conversations = [];
  List<ConversationInfo> get conversations => _conversations;
  set conversations(List<ConversationInfo> value) {
    _conversations = value;
    _conversationDataChanged();
  }

  int _conversationRevision = 0;
  int get conversationRevision => _conversationRevision;
  final _unreadCount = ValueNotifier<int>(0);
  ValueListenable<int> get unreadCount => _unreadCount;

  // SDK connection/sync notifications do not change conversation contents.
  // Publish this projection only on data changes, including in-place read
  // updates, so every navigation animation does not scan the entire inbox.
  void _conversationDataChanged() {
    _conversationRevision++;
    _unreadCount.value = conversations.fold<int>(
      0,
      (sum, item) => sum + ((item.recvMsgOpt ?? 0) == 0 ? item.unreadCount : 0),
    );
  }

  String connection = '未连接';
  String? lastError;
  bool ready = false;
  bool syncing = false;
  bool hasMore = true;
  bool _initialized = false;
  // initSDK keeps the first api/ws address for the life of the process.
  String? _sdkApi;
  Timer? _reconnectTimer;
  int _reconnectAttempts = 0;
  int _lineFailures = 0;
  int _reconnectGeneration = 0;
  int? _scheduledEpoch;
  bool _preserveReconnectBudget = false;
  bool _connectSuperseded = false;
  Future<void>? _connecting;
  bool _loading = false;
  bool _refreshAgain = false;
  String userId = '';
  int _epoch = 0;
  int _sessionEpoch = 0;
  // Set only after sdk.login for this epoch has succeeded. A kick that
  // arrives while logging out or while the next login is still starting
  // belongs to the previous connection.
  int _acceptedEpoch = 0;
  int get sessionEpoch => _sessionEpoch;
  bool get acceptsKick => _acceptedEpoch != 0 && _epoch == _acceptedEpoch;
  // True while this service is inside connect, so resume does not start a second login.
  bool get connectInFlight => _connecting != null;
  void Function()? onKickedOffline;
  // Fired once sdk.login for this epoch has succeeded. Kicks after this
  // belong to the new connection. Kicks before it stay inside the SDK.
  void Function()? onSessionAccepted;
  void Function()? onTokenExpired;

  void _status(String value) {
    connection = value;
    notifyListeners();
  }

  // Native login has no deadline. A socket that closes without a callback
  // used to leave the caller waiting forever.
  static const _loginTimeout = Duration(seconds: 20);
  static const _logoutTimeout = Duration(seconds: 8);
  static const _reconnectLimit = 6;
  static const _reconnectDelays = <Duration>[
    Duration(seconds: 2),
    Duration(seconds: 4),
    Duration(seconds: 8),
    Duration(seconds: 15),
  ];

  void _abandon(Future<Object?> pending) {
    unawaited(pending.then((_) {}, onError: (Object _, StackTrace _) {}));
  }

  Future<void> _awaitSdkLogin(AuthSession session, int epoch) async {
    final login = sdk.login(
      userID: session.userId,
      token: session.imToken,
      checkLoginStatus: false,
    );
    try {
      await login.timeout(_loginTimeout);
    } on TimeoutException {
      _abandon(login);
      if (epoch != _epoch) return;
      throw TimeoutException('消息登录超时');
    }
  }

  Future<void> connect(AuthSession session) {
    final pending = _connecting;
    if (pending != null && !_connectSuperseded) return pending;
    _connectSuperseded = false;
    final run = _connectBody(session);
    _connecting = run;
    return run.whenComplete(() {
      if (identical(_connecting, run)) _connecting = null;
    });
  }

  // The native SDK reconnects itself only after login has succeeded. A login
  // that never calls back used to leave the status on 正在重连 with no timer.
  Future<void> _connectBody(AuthSession session) async {
    final keepBudget = _preserveReconnectBudget;
    _preserveReconnectBudget = false;
    final generation = _reconnectGeneration;
    if (_disposed || (keepBudget && _scheduledEpoch != _epoch)) return;
    if (ready && userId == session.userId) return;
    final epochBefore = _epoch;
    if (ready || userId.isNotEmpty) {
      if (keepBudget) _preserveReconnectBudget = true;
      await disconnect();
      // Logout during this disconnect bumps the epoch a second time.
      if (_disposed || _epoch != epochBefore + 1) return;
      if (keepBudget && generation != _reconnectGeneration) return;
    }
    final epoch = _epoch;
    try {
      await origins.initialize();
    } catch (_) {
      _failConnect(session, epoch);
      return;
    }
    if (epoch != _epoch || _disposed) return;
    final apiAddr = origins.api.toString();
    final wsAddr = origins.websocket.toString();
    if (_initialized && _sdkApi != apiAddr) {
      // unInitSDK is ordered ahead of the next initSDK on the native queue.
      sdk.unInitSDK();
      _initialized = false;
      _sdkApi = null;
    }
    if (!_initialized) {
      final support = await getApplicationSupportDirectory();
      final database = Directory('${support.path}/openim');
      await database.create(recursive: true);
      await sdk.initSDK(
        platformID: platformId,
        apiAddr: apiAddr,
        wsAddr: wsAddr,
        dataDir: database.path,
        logLevel: 1,
        isLogStandardOutput: false,
        listener: OnConnectListener(
          onConnecting: () {
            if (!_disposed) _status('连接中');
          },
          onConnectSuccess: () {
            if (_disposed) return;
            _clearReconnect();
            _status('已连接');
          },
          onConnectFailed: (_, _) {
            if (_disposed) return;
            // Do not call connect() here. After a successful login the SDK
            // reconnects itself; before that, only _failConnect schedules one.
            if (_reconnectAttempts >= _reconnectLimit &&
                _reconnectTimer == null) {
              _status('连接中断');
              return;
            }
            _status('连接中断，正在重连');
          },
          onKickedOffline: () {
            // The listener lives for the whole process. Only a kick of the
            // login that has already succeeded may sign the account out.
            final current = acceptsKick;
            ready = false;
            _acceptedEpoch = 0;
            _status('账号已在其他设备登录');
            if (current) onKickedOffline?.call();
          },
          onUserTokenExpired: () => onTokenExpired?.call(),
          onUserTokenInvalid: () => onTokenExpired?.call(),
        ),
      );
      await sdk.conversationManager.setConversationListener(
        OnConversationListener(
          onConversationChanged: _mergeConversations,
          onNewConversation: _mergeConversations,
          onSyncServerStart: (_) {
            syncing = true;
            notifyListeners();
          },
          onSyncServerFinish: (_) {
            syncing = false;
            unawaited(_refreshThenSealDeparted());
          },
          onSyncServerFailed: (_) {
            syncing = false;
            lastError = '消息同步失败，请下拉重试';
            notifyListeners();
          },
        ),
      );
      await sdk.messageManager.setAdvancedMsgListener(
        OnAdvancedMsgListener(
          onRecvNewMessage: (message) {
            if (_ignorePurgedGroup(message)) return;
            messages.add(message);
          },
          onRecvOfflineNewMessage: (message) {
            if (_ignorePurgedGroup(message)) return;
            messages.add(message);
          },
          onRecvOnlineOnlyMessage: (message) {
            if (_ignorePurgedGroup(message)) return;
            messages.add(message);
          },
          onMsgDeleted: (_) => invalidations.add(null),
          onNewRecvMessageRevoked: (_) => invalidations.add(null),
          onRecvC2CReadReceipt: (_) => invalidations.add(null),
        ),
      );
      await sdk.messageManager.setCustomBusinessListener(
        OnCustomBusinessListener(
          onRecvCustomBusinessMessage: (value) {
            if (userId.isNotEmpty) businessMessages.add(value);
          },
        ),
      );
      sdk.messageManager.setMsgSendProgressListener(
        OnMsgSendProgressListener(
          onProgress: (clientMsgId, percent) {
            noteOutgoingProgress(clientMsgId, percent);
            if (ready && userId.isNotEmpty && clientMsgId.isNotEmpty) {
              uploadProgress.add(
                MessageUploadProgress(
                  userId: userId,
                  sessionEpoch: _sessionEpoch,
                  clientMsgId: clientMsgId,
                  percent: percent,
                ),
              );
            }
          },
        ),
      );
      void changed(Object _) {
        if (userId.isNotEmpty) socialChanges.add(null);
      }

      await sdk.friendshipManager.setFriendshipListener(
        OnFriendshipListener(
          onFriendAdded: changed,
          onFriendDeleted: changed,
          onFriendInfoChanged: changed,
          onBlackAdded: changed,
          onBlackDeleted: changed,
          onFriendApplicationAdded: changed,
          onFriendApplicationAccepted: changed,
          onFriendApplicationRejected: changed,
          onFriendApplicationDeleted: changed,
        ),
      );
      _sdkApi = apiAddr;
      _initialized = true;
    }
    if (epoch != _epoch || _disposed) return;
    userId = session.userId;
    _sessionImToken = session.imToken;
    final purgedLoad = _loadPurgedGroups();
    _status('连接中');
    try {
      // A listener belongs to one login generation, not the lifetime of the
      // singleton SDK. Late callbacks from a previous login are ignored.
      await sdk.groupManager.setGroupListener(createGroupListener());
      try {
        await _awaitSdkLogin(session, epoch);
      } on TimeoutException {
        if (epoch != _epoch) return;
        try {
          await sdk.logout().timeout(_logoutTimeout);
        } catch (_) {}
        if (epoch != _epoch) return;
        await _awaitSdkLogin(session, epoch);
      }
      if (epoch != _epoch) return;
      ready = true;
      _acceptedEpoch = epoch;
      onSessionAccepted?.call();
      _clearReconnect();
      lastError = null;
      await purgedLoad;
      if (epoch != _epoch) return;
      await _resolvePurgedMembership();
      if (epoch != _epoch) return;
      await _refreshThenSealDeparted();
    } on TimeoutException {
      _failConnect(session, epoch);
    } catch (_) {
      // A second native logout here blocks the UI thread.
      _failConnect(session, epoch);
    }
  }

  void _clearReconnect() {
    _reconnectTimer?.cancel();
    _reconnectTimer = null;
    _reconnectAttempts = 0;
    _lineFailures = 0;
    _scheduledEpoch = null;
    _preserveReconnectBudget = false;
  }

  void _stopReconnect() {
    _clearReconnect();
    _reconnectGeneration++;
    _connectSuperseded = true;
  }

  void _failConnect(AuthSession session, int epoch) {
    if (epoch != _epoch || _disposed) return;
    ready = false;
    _reconnectAttempts++;
    _lineFailures++;
    // Two failures on this host, and another published line is left.
    // Drop it even when the retry budget is spent, so a pull starts elsewhere.
    if (_lineFailures >= 2 && origins.origins.length > 1) {
      origins.dropCurrent();
      _lineFailures = 0;
    }
    if (_reconnectAttempts >= _reconnectLimit) {
      lastError = '消息连接失败，请下拉重试';
      _status('连接中断');
      return;
    }
    lastError = null;
    _scheduleReconnect(session, epoch);
  }

  void _scheduleReconnect(AuthSession session, int epoch) {
    _reconnectTimer?.cancel();
    final generation = _reconnectGeneration;
    var step = _reconnectAttempts - 1;
    if (step < 0) step = 0;
    if (step >= _reconnectDelays.length) step = _reconnectDelays.length - 1;
    _scheduledEpoch = epoch;
    _status('连接中断，正在重连');
    _reconnectTimer = Timer(_reconnectDelays[step], () {
      _reconnectTimer = null;
      if (_disposed ||
          generation != _reconnectGeneration ||
          epoch != _epoch ||
          ready) {
        return;
      }
      _preserveReconnectBudget = true;
      unawaited(connect(session));
    });
  }

  GroupAccessState groupAccess(String groupId) =>
      _groupAccess[groupId] ?? GroupAccessState.unknown;

  void recordGroupAccess(
    String groupId,
    GroupAccessState state, {
    bool invalidateMembership = true,
  }) {
    if (userId.isEmpty || groupId.isEmpty) return;
    if (invalidateMembership) _invalidateMembership();
    _groupAccessRevision[groupId] = (_groupAccessRevision[groupId] ?? 0) + 1;
    _groupAccess[groupId] = state;
    if (state == GroupAccessState.member && _purgedGroupIds.remove(groupId)) {
      final owner = userId;
      unawaited(_purgedGroups.remove(owner, groupId));
    }
    if (state == GroupAccessState.left ||
        state == GroupAccessState.dismissed) {
      // Kicked, quit, or dismissed. Remember it before the next message
      // can put the row back, and drop whatever is already on screen.
      _purgedGroupIds.add(groupId);
      _hideDepartedConversations(groupId);
      unawaited(_persistDepartedGroup(groupId));
    }
    groupAccessChanges.add(
      GroupAccessChange(
        userId: userId,
        sessionEpoch: _sessionEpoch,
        groupId: groupId,
        state: state,
      ),
    );
  }

  /// SDK callbacks are authoritative membership transitions. In particular,
  /// removing another member must never disable the current user's composer.
  @visibleForTesting
  OnGroupListener createGroupListener() {
    final owner = userId, epoch = _sessionEpoch, connectionEpoch = _epoch;
    bool current() =>
        owner.isNotEmpty &&
        userId == owner &&
        _sessionEpoch == epoch &&
        _epoch == connectionEpoch;
    void changed(Object _) {
      if (current()) socialChanges.add(null);
    }

    void state(String? id, GroupAccessState state) {
      if (!current()) return;
      if (id != null) recordGroupAccess(id, state);
      socialChanges.add(null);
    }

    return OnGroupListener(
      onGroupApplicationAdded: changed,
      onGroupApplicationAccepted: changed,
      onGroupApplicationRejected: changed,
      onGroupApplicationDeleted: changed,
      onGroupInfoChanged: (info) {
        if (info.status == 2) {
          state(info.groupID, GroupAccessState.dismissed);
        } else {
          changed(info);
        }
      },
      onGroupDismissed: (info) =>
          state(info.groupID, GroupAccessState.dismissed),
      onJoinedGroupAdded: (info) => state(
        info.groupID,
        info.status == 2 ? GroupAccessState.dismissed : GroupAccessState.member,
      ),
      onJoinedGroupDeleted: (info) => state(
        info.groupID,
        info.status == 2 ? GroupAccessState.dismissed : GroupAccessState.left,
      ),
      onGroupMemberAdded: (info) {
        if (info.userID == owner) {
          state(info.groupID, GroupAccessState.member);
        } else {
          changed(info);
        }
      },
      onGroupMemberDeleted: (info) {
        if (info.userID == owner) {
          state(info.groupID, GroupAccessState.left);
        } else {
          changed(info);
        }
      },
      onGroupMemberInfoChanged: changed,
    );
  }

  void _invalidateMembership() {
    _membershipGeneration++;
    _joinedGroupIds = null;
    _joinedGroupIdsAt = null;
    _joinedGroupsRequest = null;
    _joinedGroupsIdentity = null;
  }

  Future<Set<String>> _fetchJoinedGroupIds({required bool force}) {
    final owner = userId, epoch = _sessionEpoch, connectionEpoch = _epoch;
    final origin = origins.api;
    final token = _imTokenProvider?.call() ?? _sessionImToken;
    if (token.isEmpty) return Future.error(StateError('群成员状态暂时无法确认'));
    final identity = (owner, epoch, connectionEpoch, origin, token);
    if (_joinedGroupsIdentity != identity) {
      _invalidateMembership();
      _joinedGroupsIdentity = identity;
    }
    final cached = _joinedGroupIds, cachedAt = _joinedGroupIdsAt;
    if (!force &&
        cached != null &&
        cachedAt != null &&
        DateTime.now().difference(cachedAt) < const Duration(seconds: 5)) {
      return Future.value(cached);
    }
    if (_joinedGroupsRequest != null) return _joinedGroupsRequest!;
    final generation = _membershipGeneration;
    final request = () async {
      Future<dynamic> query(int hash) async {
        final response = await origins.dio
            .postUri<dynamic>(
              origin.resolve('/group/get_full_join_group_ids'),
              data: {'userID': owner, 'idHash': hash},
              options: Options(
                followRedirects: false,
                responseType: ResponseType.plain,
                sendTimeout: const Duration(seconds: 8),
                receiveTimeout: const Duration(seconds: 8),
                headers: {
                  'Content-Type': 'application/json',
                  'token': token,
                  'operationID': Utils.checkOperationID(null),
                },
              ),
            )
            .timeout(const Duration(seconds: 10));
        final body = response.data is String
            ? jsonDecode(response.data)
            : response.data;
        if (response.statusCode != 200 ||
            body is! Map ||
            body['errCode'] != 0 ||
            body['data'] is! Map) {
          throw StateError('群成员状态响应不完整');
        }
        return body['data'];
      }

      var data = await query(0) as Map;
      // This existing sync endpoint omits IDs when idHash matches. Without a
      // previously established hash/list pair, that is NOT an empty group list.
      if (data['equal'] == true) data = await query(1) as Map;
      if (data['equal'] != false ||
          !data.containsKey('groupIDs') ||
          (data['groupIDs'] != null && data['groupIDs'] is! List)) {
        throw StateError('群成员状态响应不完整');
      }
      final ids = (data['groupIDs'] ?? const []) as List;
      if (ids.any((id) => id is! String || id.isEmpty)) {
        throw StateError('群成员状态响应不完整');
      }
      if (!ready ||
          userId != owner ||
          _sessionEpoch != epoch ||
          _epoch != connectionEpoch ||
          origins.current != origin ||
          (_imTokenProvider?.call() ?? _sessionImToken) != token) {
        throw StateError('群聊会话已改变');
      }
      final result = ids.cast<String>().toSet();
      if (_membershipGeneration == generation) {
        _joinedGroupIds = result;
        _joinedGroupIdsAt = DateTime.now();
      }
      return result;
    }();
    _joinedGroupsRequest = request;
    return request.whenComplete(() {
      if (identical(_joinedGroupsRequest, request)) _joinedGroupsRequest = null;
    });
  }

  Future<GroupAccessState> checkGroupAccess(
    String groupId, {
    bool force = false,
  }) async {
    if (force) _invalidateMembership();
    final owner = userId, epoch = _sessionEpoch, connectionEpoch = _epoch;
    final origin = origins.current;
    final token = _imTokenProvider?.call() ?? _sessionImToken;
    final revision = _groupAccessRevision[groupId] ?? 0;
    if (!ready || owner.isEmpty || groupId.isEmpty) {
      throw StateError('群成员状态暂时无法确认');
    }
    bool current() =>
        ready &&
        userId == owner &&
        _sessionEpoch == epoch &&
        _epoch == connectionEpoch &&
        origins.current == origin &&
        (_imTokenProvider?.call() ?? _sessionImToken) == token;
    // isJoinGroup is only a local SDK database check. Ask the existing IM
    // server endpoint so stale/offline membership cannot authorize sending.
    final joined = await _fetchJoinedGroupIds(force: force);
    var next = joined.contains(groupId)
        ? GroupAccessState.member
        : GroupAccessState.left;
    try {
      final info = await sdk.groupManager
          .getGroupsInfo(groupIDList: [groupId])
          .timeout(const Duration(seconds: 8));
      if (info.any((group) => group.groupID == groupId && group.status == 2)) {
        next = GroupAccessState.dismissed;
      }
    } catch (_) {
      // A missing display/group-info response does not contradict an explicit
      // membership result. Keep the independently confirmed membership state.
    }
    if (!current()) throw StateError('群聊会话已改变');
    if ((_groupAccessRevision[groupId] ?? 0) != revision) {
      return groupAccess(groupId);
    }
    // A fresh authoritative response also repairs missed rejoin callbacks.
    // Revisions above prevent an older request from undoing a newer event.
    recordGroupAccess(groupId, next, invalidateMembership: false);
    return next;
  }

  Future<void> quitGroup(String groupId) async {
    final owner = userId, epoch = _sessionEpoch;
    if (!ready || owner.isEmpty) throw StateError('聊天连接尚未就绪');
    await sdk.groupManager.quitGroup(groupID: groupId);
    if (userId != owner || _sessionEpoch != epoch) return;
    recordGroupAccess(groupId, GroupAccessState.left);
    socialChanges.add(null);
  }

  bool _groupPurged(String? groupId) => departedGroupStaysHidden(
    groupId: groupId,
    purged: _purgedGroupIds,
    memberAgain: groupAccess(groupId ?? '') == GroupAccessState.member,
  );

  /// Hide while membership is still unknown. Delete only after the user is
  /// confirmed to have left or the group was dismissed.
  bool _canDeletePurged(String? groupId) {
    final id = groupId ?? '';
    if (id.isEmpty || !_purgedGroupIds.contains(id)) return false;
    final access = groupAccess(id);
    return access == GroupAccessState.left ||
        access == GroupAccessState.dismissed;
  }

  bool _ignorePurgedGroup(Message message) => _groupPurged(message.groupID);

  Future<void> _loadPurgedGroups() async {
    final owner = userId, epoch = _sessionEpoch;
    if (owner.isEmpty) return;
    final ids = await _purgedGroups.read(owner);
    if (userId != owner || _sessionEpoch != epoch) return;
    final rejoined = <String>[];
    for (final id in ids.toList()) {
      if (groupAccess(id) != GroupAccessState.member) continue;
      ids.remove(id);
      rejoined.add(id);
    }
    _purgedGroupIds
      ..clear()
      ..addAll(ids);
    for (final id in rejoined) {
      unawaited(_purgedGroups.remove(owner, id));
    }
  }

  /// Asks the server about purged groups before any row is deleted.
  /// Unknown membership only hides the row. Messages stay until the user
  /// is confirmed to be gone, so a rejoin that has not been observed yet
  /// cannot lose its history.
  Future<void> _resolvePurgedMembership() async {
    final owner = userId, epoch = _sessionEpoch;
    for (final id in _purgedGroupIds.toList()) {
      if (userId != owner || _sessionEpoch != epoch || !ready) return;
      if (!_purgedGroupIds.contains(id)) continue;
      final access = groupAccess(id);
      if (access != GroupAccessState.unknown) continue;
      try {
        await checkGroupAccess(id);
      } catch (_) {}
    }
  }

  @visibleForTesting
  Future<void> restorePurgedGroups() => _loadPurgedGroups();

  @visibleForTesting
  void acceptConversationChanges(List<ConversationInfo> changed) =>
      _mergeConversations(changed);

  Future<void> _refreshThenSealDeparted() async {
    await refreshConversations();
    await _sealUnjoinedGroups();
  }

  /// A group missing from the server's joined list is the same as a kick
  /// the app did not see while it was closed. A failed lookup changes nothing.
  Future<void> _sealUnjoinedGroups() async {
    final owner = userId, epoch = _sessionEpoch;
    if (!ready || owner.isEmpty) return;
    final Set<String> joined;
    try {
      joined = await _fetchJoinedGroupIds(force: true);
    } catch (_) {
      return;
    }
    if (!ready || userId != owner || _sessionEpoch != epoch) return;
    final groupIds = conversations
        .map((item) => (item.groupID ?? '').trim())
        .where((id) => id.isNotEmpty)
        .toSet();
    for (final id in groupIds) {
      if (!ready || userId != owner || _sessionEpoch != epoch) return;
      if (joined.contains(id)) continue;
      final access = groupAccess(id);
      if (access == GroupAccessState.member) continue;
      if (access == GroupAccessState.left ||
          access == GroupAccessState.dismissed) {
        _purgedGroupIds.add(id);
        _hideDepartedConversations(id);
        unawaited(_persistDepartedGroup(id));
        continue;
      }
      recordGroupAccess(id, GroupAccessState.left, invalidateMembership: false);
    }
  }

  void _hideDepartedConversations(String groupId) {
    final ids = <String>[
      for (final item in conversations)
        if ((item.groupID ?? '') == groupId && item.conversationID.isNotEmpty)
          item.conversationID,
    ];
    final next = conversations
        .where((item) => (item.groupID ?? '') != groupId)
        .toList();
    if (next.length != conversations.length) {
      conversations = next;
      notifyListeners();
    }
    if (ids.isNotEmpty) invalidations.add(null);
    for (final id in ids) {
      unawaited(_deleteSuppressedConversation(id));
    }
  }

  Future<void> _persistDepartedGroup(String groupId) async {
    final owner = userId, epoch = _sessionEpoch;
    final revision = _groupAccessRevision[groupId] ?? 0;
    if (owner.isEmpty || groupId.isEmpty) return;
    try {
      await _purgedGroups.add(owner, groupId);
    } catch (_) {
      return;
    }
    final stillGone =
        userId == owner &&
        _sessionEpoch == epoch &&
        (_groupAccessRevision[groupId] ?? 0) == revision &&
        _purgedGroupIds.contains(groupId) &&
        groupAccess(groupId) != GroupAccessState.member;
    if (stillGone) return;
    if (userId == owner && _sessionEpoch == epoch) {
      _purgedGroupIds.remove(groupId);
    }
    try {
      await _purgedGroups.remove(owner, groupId);
    } catch (_) {}
  }

  /// Remembers a departed group from a list delete. Still-member chats and
  /// private chats stay hide-only, so a new message can bring them back.
  Future<bool> _purgeDepartedGroup(ConversationInfo conversation) async {
    final groupId = (conversation.groupID ?? '').trim();
    if (groupId.isEmpty) return false;
    var access = groupAccess(groupId);
    if (access == GroupAccessState.unknown) {
      try {
        access = await checkGroupAccess(groupId);
      } catch (_) {
        return false;
      }
    }
    if (access != GroupAccessState.left &&
        access != GroupAccessState.dismissed) {
      return false;
    }
    final owner = userId, epoch = _sessionEpoch;
    _purgedGroupIds.add(groupId);
    try {
      await _purgedGroups.add(owner, groupId);
    } catch (_) {
      if (userId == owner && _sessionEpoch == epoch) {
        _purgedGroupIds.remove(groupId);
      }
      throw StateError('暂时无法记住已删除的群，请重试');
    }
    return true;
  }

  /// Deletes a group the user already left or that was dismissed, and keeps
  /// a later message from putting the row back.
  Future<void> deleteDepartedGroupConversation(
    ConversationInfo conversation,
  ) async {
    final groupId = (conversation.groupID ?? '').trim();
    final conversationId = conversation.conversationID;
    final owner = userId, epoch = _sessionEpoch;
    if (!ready || owner.isEmpty || groupId.isEmpty || conversationId.isEmpty) {
      throw StateError('聊天连接尚未就绪');
    }
    final access = groupAccess(groupId);
    if (access != GroupAccessState.left &&
        access != GroupAccessState.dismissed) {
      throw StateError('当前还在这个群里，只能先从列表隐藏');
    }
    _purgedGroupIds.add(groupId);
    try {
      await _purgedGroups.add(owner, groupId);
    } catch (_) {
      if (userId == owner && _sessionEpoch == epoch) {
        _purgedGroupIds.remove(groupId);
      }
      throw StateError('暂时无法记住已删除的群，请重试');
    }
    if (userId != owner || _sessionEpoch != epoch) return;
    try {
      await sdk.conversationManager.deleteConversationAndDeleteAllMsg(
        conversationID: conversationId,
      );
    } catch (_) {
      // The purge is saved. The next list refresh deletes the row again.
    }
    if (userId != owner || _sessionEpoch != epoch) return;
    conversations = conversations
        .where(
          (item) =>
              item.conversationID != conversationId &&
              !_groupPurged(item.groupID),
        )
        .toList();
    notifyListeners();
  }

  Future<void> _deleteSuppressedConversation(String conversationId) async {
    if (conversationId.isEmpty || !_purgeDeletes.add(conversationId)) return;
    final owner = userId, epoch = _sessionEpoch;
    try {
      if (!ready || userId != owner) return;
      await sdk.conversationManager.deleteConversationAndDeleteAllMsg(
        conversationID: conversationId,
      );
    } catch (_) {
    } finally {
      _purgeDeletes.remove(conversationId);
    }
    if (userId != owner || _sessionEpoch != epoch) return;
    if (!conversations.any((item) => item.conversationID == conversationId)) {
      return;
    }
    conversations = conversations
        .where((item) => item.conversationID != conversationId)
        .toList();
    notifyListeners();
  }

  void _mergeConversations(List<ConversationInfo> changed) {
    if (userId.isEmpty) return;
    final all = {for (final item in conversations) item.conversationID: item};
    final dropped = <String>[];
    for (final item in changed) {
      if (_groupPurged(item.groupID)) {
        all.remove(item.conversationID);
        if (_canDeletePurged(item.groupID) && item.conversationID.isNotEmpty) {
          dropped.add(item.conversationID);
        }
        continue;
      }
      all[item.conversationID] = item;
    }
    final hidden = all.entries
        .where((entry) => _groupPurged(entry.value.groupID))
        .toList();
    for (final entry in hidden) {
      all.remove(entry.key);
      if (_canDeletePurged(entry.value.groupID) && entry.key.isNotEmpty) {
        dropped.add(entry.key);
      }
    }
    conversations = all.values.toList()
      ..sort((a, b) {
        final pin = (b.isPinned == true ? 1 : 0).compareTo(
          a.isPinned == true ? 1 : 0,
        );
        return pin != 0
            ? pin
            : (b.latestMsgSendTime ?? 0).compareTo(a.latestMsgSendTime ?? 0);
      });
    notifyListeners();
    for (final id in dropped.toSet()) {
      unawaited(_deleteSuppressedConversation(id));
    }
  }

  void updateConversationFlags(String id, {bool? pinned, bool? muted}) {
    // Settings can finish while a newer message replaces the SDK object.
    // Apply only the changed fields to the current row, not the stale object.
    final current = conversations.where((row) => row.conversationID == id);
    if (current.isEmpty) return;
    final row = current.first;
    if (pinned != null) row.isPinned = pinned;
    if (muted != null) row.recvMsgOpt = muted ? 2 : 0;
    _mergeConversations([row]);
  }

  Future<void> refreshConversations({bool more = false}) async {
    if (!ready || (more && !hasMore)) return;
    // Login reads the list before server sync finishes. A sync-complete
    // refresh that arrives during that read used to be dropped, so the inbox
    // stayed empty while the message database already had history.
    if (_loading) {
      if (!more) _refreshAgain = true;
      return;
    }
    _loading = true;
    final epoch = _epoch;
    try {
      final pending = sdk.conversationManager.getConversationListSplit(
        offset: more ? conversations.length : 0,
        count: 50,
      );
      final List<ConversationInfo> page;
      try {
        page = await pending.timeout(const Duration(seconds: 15));
      } on TimeoutException {
        _abandon(pending);
        if (epoch == _epoch) {
          lastError = '会话加载超时，请下拉重试';
          notifyListeners();
        }
        return;
      }
      if (epoch != _epoch) return;
      if (!more) conversations = [];
      hasMore = page.length == 50;
      lastError = null;
      _mergeConversations(page);
    } catch (_) {
      if (epoch == _epoch) {
        lastError = '会话加载失败，请下拉重试';
        notifyListeners();
      }
    } finally {
      _loading = false;
      final again = _refreshAgain;
      _refreshAgain = false;
      if (again && epoch == _epoch && ready && !_disposed) {
        unawaited(refreshConversations());
      }
    }
  }

  Future<void> disconnect({bool preserveSession = false}) async {
    final keepBudget = _preserveReconnectBudget;
    _preserveReconnectBudget = false;
    if (keepBudget) {
      _reconnectTimer?.cancel();
      _reconnectTimer = null;
    } else {
      _stopReconnect();
    }
    _epoch++;
    _acceptedEpoch = 0;
    if (!preserveSession) _sessionEpoch++;
    _groupAccess.clear();
    _groupAccessRevision.clear();
    _purgedGroupIds.clear();
    _purgeDeletes.clear();
    _invalidateMembership();
    _sessionImToken = '';
    ready = false;
    userId = '';
    conversations = [];
    lastError = null;
    if (_initialized) {
      try {
        // Native logout runs on the UI thread. Calling it again after the SDK
        // is already logged out blocks that thread and returns 10005.
        final status = await sdk.getLoginStatus().timeout(
          const Duration(seconds: 2),
        );
        if (status == LoginStatus.logged || status == LoginStatus.logging) {
          await sdk.logout().timeout(_logoutTimeout);
        }
      } catch (_) {
        // Already logged out, or the native call did not return.
      }
      _status('未连接');
    }
    notifyListeners();
  }

  Future<ConversationBatchResult> processConversations(
    Iterable<String> selected, {
    required bool delete,
  }) async {
    final owner = userId, epoch = _sessionEpoch;
    final requested = selected.where((id) => id.isNotEmpty).toSet();
    final completed = <String>{}, failed = <String>{};
    bool current() => ready && userId == owner && _sessionEpoch == epoch;
    if (!current() || owner.isEmpty) {
      throw StateError('IM session is not ready');
    }
    for (final id in requested) {
      if (!current()) {
        failed.addAll(requested.difference(completed));
        break;
      }
      final matches = conversations.where(
        (item) => item.conversationID == id,
      );
      if (matches.isEmpty) {
        failed.add(id);
        continue;
      }
      final item = matches.first;
      try {
        if (delete) {
          // A left or dismissed group must be remembered before the messages
          // go, or the next message puts the row back.
          final remembered = await _purgeDepartedGroup(item);
          if (!current()) {
            failed.addAll(requested.difference(completed));
            break;
          }
          try {
            await sdk.conversationManager.deleteConversationAndDeleteAllMsg(
              conversationID: id,
            );
          } catch (_) {
            // The group is already remembered. The next refresh deletes again.
            if (!remembered) rethrow;
          }
        } else {
          await sdk.conversationManager.markConversationMessageAsRead(
            conversationID: id,
          );
        }
        if (!current()) {
          failed.addAll(requested.difference(completed));
          break;
        }
        completed.add(id);
        if (delete) {
          conversations = conversations
              .where((item) => item.conversationID != id)
              .toList();
        } else {
          for (final item in conversations.where(
            (item) => item.conversationID == id,
          )) {
            item.unreadCount = 0;
          }
        }
      } catch (_) {
        failed.add(id);
      }
    }
    if (current()) {
      // Mark-as-read mutates SDK objects in place instead of replacing the
      // list. Invalidate the search/row projection and badge in that path too.
      if (!delete && completed.isNotEmpty) _conversationDataChanged();
      notifyListeners();
    }
    return ConversationBatchResult(completed, failed);
  }

  bool _disposed = false;

  @override
  void dispose() {
    _disposed = true;
    _stopReconnect();
    _unreadCount.dispose();
    super.dispose();
  }

  Future<ConversationInfo> conversationFor(String id, {bool group = false}) =>
      sdk.conversationManager.getOneConversation(
        sourceID: id,
        sessionType: group ? 3 : 1,
      );
}
