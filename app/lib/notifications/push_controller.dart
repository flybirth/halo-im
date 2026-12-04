import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:permission_handler/permission_handler.dart';

import 'package:flutter_openim_sdk/flutter_openim_sdk.dart';

import '../app_controller.dart';
import '../core/api_error.dart';
import '../core/app_version.dart';
import '../core/business_api.dart';
import '../im/social_service.dart';
import 'message_notice.dart';

Json parsePush(dynamic input, [int nesting = 0]) {
  if (nesting >= 8) return {};
  dynamic value = input;
  for (var depth = 0; depth < 4; depth++) {
    if (value is String) {
      try {
        value = jsonDecode(value);
      } catch (_) {
        return {};
      }
    } else if (value is Map && value['payload'] != null) {
      final nested = parsePush(value['payload'], nesting + depth + 1);
      if (value.keys.any((key) => key is! String)) return {};
      return {
        ...Map<String, dynamic>.from(value)..remove('payload'),
        ...nested,
      };
    } else {
      break;
    }
  }
  if (value is! Map) return {};
  if (value.keys.any((key) => key is! String)) return {};
  final result = Map<String, dynamic>.from(value);
  for (final entry in const {
    'event': 'event_type',
    'conversationID': 'conversation_id',
    'conversationType': 'conversation_type',
    'senderID': 'sender_id',
    'groupID': 'group_id',
    'messageID': 'message_id',
    'expiresAt': 'expires_at',
    'sentAt': 'sent_at',
  }.entries) {
    result[entry.key] ??= result[entry.value];
  }
  return result;
}

bool isCallPush(Json event) =>
    '${event['event'] ?? ''}'.startsWith('call') ||
    intValue(event['contentType'] ?? event['content_type']) == 1403;
bool expiredPush(Json event, DateTime now) {
  var expiry = intValue(event['expiresAt']);
  if (expiry > 0 && expiry < 10000000000) expiry *= 1000;
  return expiry > 0 && expiry <= now.millisecondsSinceEpoch;
}

/// OpenIM conversation id carried by a message notification.
/// `si_` is a single chat, `sg_` a supergroup, `g_` a normal group.
class ConversationTarget {
  const ConversationTarget({required this.sourceId, required this.sessionType});

  final String sourceId;
  final int sessionType;
}

ConversationTarget? conversationTargetFromId(String id, String self) {
  final value = id.trim();
  if (value.startsWith('sg_') && value.length > 3) {
    final source = value.substring(3);
    if (source.isEmpty) return null;
    return ConversationTarget(sourceId: source, sessionType: 3);
  }
  if (value.startsWith('g_') && value.length > 2) {
    final source = value.substring(2);
    if (source.isEmpty) return null;
    return ConversationTarget(sourceId: source, sessionType: 2);
  }
  if (!value.startsWith('si_') || self.isEmpty) return null;
  final body = value.substring(3);
  final prefix = '${self}_';
  if (body.startsWith(prefix)) {
    final peer = body.substring(prefix.length);
    if (peer.isNotEmpty) {
      return ConversationTarget(sourceId: peer, sessionType: 1);
    }
  }
  final suffix = '_$self';
  if (body.endsWith(suffix) && body.length > suffix.length) {
    final peer = body.substring(0, body.length - suffix.length);
    if (peer.isNotEmpty) {
      return ConversationTarget(sourceId: peer, sessionType: 1);
    }
  }
  return null;
}

class PushController extends ChangeNotifier {
  PushController(
    this.app, {
    MethodChannel? channel,
    bool? android,
    bool? ios,
    this.nativeTimeout = const Duration(seconds: 6),
  }) : channel = channel ?? const MethodChannel('linkx/push'),
       android = android ?? (!kIsWeb && Platform.isAndroid),
       ios = ios ?? (!kIsWeb && Platform.isIOS);
  final AppController app;
  final MethodChannel channel;
  final bool android;
  final bool ios;
  final Duration nativeTimeout;
  Json native = {};
  String error = '';
  bool _started = false, _foreground = true, _stopped = false;
  int? _bindingGeneration;
  int _generation = 0;
  int _statusRequest = 0;
  String _bound = '';
  String _voipBound = '';
  Timer? _retry, _lease;
  bool _leaseDesired = false;
  Future<void>? _leaseWork;
  VoidCallback? _inboxWatch;
  StreamSubscription<Message>? _liveMessages;
  final List<String> _openChats = [];
  Map<String, int> _unreadByConversation = {};
  int? _badgeSent;
  int _watchingSinceMs = 0;
  bool _inboxSyncScheduled = false;
  bool _badgeForce = false;
  bool get supported => android || ios;
  String get openConversation => _openChats.isEmpty ? '' : _openChats.last;
  String get pendingRaw => '${native['pending'] ?? ''}';
  Json get pending => parsePush(pendingRaw);
  String get pendingAction => '${native['pending_action'] ?? ''}';

  Future<T?> _invoke<T>(String method, [dynamic arguments]) => channel
      .invokeMethod<T>(method, arguments)
      .timeout(
        nativeTimeout,
        onTimeout: () {
          throw const ApiError('通知服务响应超时，请稍后重试');
        },
      );

  Future<void> start({
    bool requestPermission = true,
    bool force = false,
  }) async {
    if (!supported || !app.authenticated) return;
    _stopped = false;
    _watchInbox();
    if (!_started) {
      _started = true;
      channel.setMethodCallHandler((call) async {
        if (!app.authenticated || _stopped) return;
        if (call.method == 'pending') await readStatus();
        if (call.method == 'token') await sync(force: true);
        if (call.method == 'call_event') await app.calls.synchronize();
      });
      _retry = Timer.periodic(const Duration(seconds: 30), (_) {
        if (_foreground) sync(requestPermission: false);
      });
    }
    await sync(requestPermission: requestPermission, force: force);
  }

  Future<void> readStatus() async {
    if (!supported || _stopped) return;
    final generation = _generation;
    final session = app.vault.generation;
    final request = ++_statusRequest;
    final value = await _invoke<dynamic>('status');
    if (_stopped ||
        generation != _generation ||
        session != app.vault.generation ||
        request != _statusRequest) {
      return;
    }
    if (value is! Map ||
        value.keys.any((key) => key is! String) ||
        value['notification_permission'] is! bool) {
      throw const ApiError('暂时无法获取通知状态，请稍后重试');
    }
    native = Map<String, dynamic>.from(value);
    notifyListeners();
  }

  Future<void> sync({
    bool requestPermission = false,
    bool force = false,
  }) async {
    if (!supported ||
        _bindingGeneration == _generation ||
        _stopped ||
        !app.authenticated) {
      return;
    }
    final generation = _generation, session = app.vault.generation;
    _bindingGeneration = generation;
    bool current() =>
        generation == _generation &&
        session == app.vault.generation &&
        app.authenticated &&
        !_stopped;
    try {
      if (requestPermission) {
        if (kIsWeb) {
          await _invoke<void>('requestNotificationPermission');
        } else {
          await Permission.notification.request();
        }
      }
      if (!current()) return;
      if (ios) {
        await _invoke<void>('register', {'user_id': app.im.userId});
        if (!current()) return;
      }
      await readStatus();
      if (!current()) return;
      if (ios) {
        if (native['bundle_id'] != 'top.haloim.app') {
          throw const ApiError('当前应用暂不支持消息通知，请更新应用或联系客服');
        }
        if (native['environment'] != 'production') {
          throw const ApiError('当前版本暂不支持消息通知，请安装正式版本后重试');
        }
        final token = '${native['token'] ?? ''}';
        final voipToken = '${native['voip_token'] ?? ''}';
        bool valid(String value) =>
            RegExp(r'^[a-fA-F0-9]{32,200}$').hasMatch(value);
        final notificationsAllowed = native['notification_permission'] == true;
        if (!notificationsAllowed && !valid(voipToken)) {
          throw const ApiError('请在系统设置中允许通知');
        }
        if (!valid(token) && !valid(voipToken)) {
          error = '消息通知正在准备中，请稍后重试';
          notifyListeners();
          return;
        }
        final common = <String, dynamic>{
          'platform': 'ios',
          'bundle_id': 'top.haloim.app',
          'environment': 'production',
          'device_id': app.vault.deviceId,
          'app_version': AppVersion.reporting,
        };
        final key = '${app.im.userId}:$token';
        if (notificationsAllowed && valid(token) && (force || key != _bound)) {
          await app.api.post('/front/api/push/bind', {
            ...common,
            'provider': 'apns',
            'device_token': token,
          });
          if (!current()) return;
          _bound = key;
        }
        final voipKey = '${app.im.userId}:$voipToken';
        if (valid(voipToken) && (force || voipKey != _voipBound)) {
          await app.api.post('/front/api/push/bind', {
            ...common,
            'provider': 'apns_voip',
            'device_token': voipToken,
          });
          if (!current()) return;
          _voipBound = voipKey;
        }
        if (valid(voipToken) && _foreground) {
          _lease ??= Timer.periodic(
            const Duration(seconds: 3),
            (_) => updatePresence(true),
          );
          unawaited(updatePresence(true));
        }
        error = notificationsAllowed ? '' : '请在系统设置中允许新消息通知';
        notifyListeners();
        return;
      }
      final owner = kIsWeb ? app.vault.session?.userId ?? '' : app.im.userId;
      if (owner.isEmpty) return;
      final key = '$owner:${app.vault.deviceId}';
      if (!force &&
          key == _bound &&
          ![
            'unauthorized',
            'disabled',
            'background_restricted',
          ].contains(native['state'])) {
        return;
      }
      final binding = objectMap(
        await app.api.post('/front/api/push/bind', {
          'platform': 'android',
          'provider': 'linkx',
          'device_id': app.vault.deviceId,
          'app_version': AppVersion.reporting,
          'os_version': kIsWeb
              ? 'Android WebView'
              : Platform.operatingSystemVersion,
          'brand': '',
          'model': '',
          'notification_permission': native['notification_permission'] == true,
          'current_token': '${native['token'] ?? ''}',
        }),
      );
      if (!current()) return;
      final uri = Uri.tryParse('${binding['ws_url'] ?? ''}');
      if (uri?.scheme != 'wss' ||
          uri!.host.isEmpty ||
          uri.userInfo.isNotEmpty ||
          !app.api.origins.environment.allowsPushGateway(uri) ||
          '${binding['token'] ?? ''}'.isEmpty) {
        throw const ApiError('消息提醒暂不可用，请稍后重试');
      }
      await _invoke<void>('configure', {
        'gateway': '$uri',
        'token': binding['token'],
        'user_id': owner,
        'device_id': app.vault.deviceId,
      });
      // Native configure/stop apply synchronously in MethodChannel order. A
      // delayed reply from the previous login must not stop the new owner.
      if (!current()) return;
      _bound = key;
      error = '';
      await readStatus();
    } catch (e) {
      if (current()) {
        error = friendlyError(e);
        notifyListeners();
      }
    } finally {
      if (_bindingGeneration == generation) _bindingGeneration = null;
    }
  }

  void foreground(bool active) {
    _foreground = active;
    if (ios && !active) {
      _lease?.cancel();
      _lease = null;
      unawaited(updatePresence(false));
    }
    if (active && supported && !_stopped) {
      _scheduleInboxSync(forceBadge: true);
      unawaited(sync());
    }
  }

  /// The icon badge follows the in-app unread total, including zero.
  void _watchInbox() {
    if (_inboxWatch != null) return;
    _watchingSinceMs = DateTime.now().millisecondsSinceEpoch;
    _inboxWatch = () => _scheduleInboxSync();
    app.im.addListener(_inboxWatch!);
    app.im.unreadCount.addListener(_inboxWatch!);
    _liveMessages = app.im.messages.stream.listen(
      _onLiveMessage,
      onError: (Object _, StackTrace _) {},
    );
    _scheduleInboxSync();
  }

  void _scheduleInboxSync({bool forceBadge = false}) {
    if (_stopped || !supported) return;
    if (forceBadge) _badgeForce = true;
    if (_inboxSyncScheduled) return;
    _inboxSyncScheduled = true;
    scheduleMicrotask(() {
      _inboxSyncScheduled = false;
      if (_stopped) {
        _badgeForce = false;
        return;
      }
      final force = _badgeForce;
      _badgeForce = false;
      _syncInbox(forceBadge: force);
    });
  }

  void _syncInbox({bool forceBadge = false}) {
    if (_stopped || !supported || app.im.conversationRevision == 0) return;
    final next = <String, int>{};
    for (final item in app.im.conversations) {
      if (item.unreadCount <= 0 || (item.recvMsgOpt ?? 0) != 0) continue;
      if (item.conversationID.isEmpty) continue;
      next[item.conversationID] = item.unreadCount;
    }
    if (android) {
      for (final id in _unreadByConversation.keys) {
        if (!next.containsKey(id))
          unawaited(_clearConversationNotification(id));
      }
    }
    final changed =
        next.length != _unreadByConversation.length ||
        next.entries.any(
          (entry) => _unreadByConversation[entry.key] != entry.value,
        );
    _unreadByConversation = next;
    final total = app.im.unreadCount.value;
    if (changed || forceBadge || _badgeSent != total) {
      unawaited(_publishBadge(total, force: forceBadge));
    }
  }

  Future<void> _publishBadge(int count, {bool force = false}) async {
    if (!supported || _stopped) return;
    if (!force && _badgeSent == count) return;
    final generation = _generation;
    _badgeSent = count;
    try {
      await _invoke<void>('setBadge', count);
    } catch (_) {
      if (!_stopped && generation == _generation && _badgeSent == count) {
        _badgeSent = null;
      }
    }
  }

  Future<void> _clearConversationNotification(String id) async {
    if (!android || _stopped || id.isEmpty) return;
    try {
      await _invoke<void>('clearConversationNotification', id);
    } catch (_) {}
  }

  void _onLiveMessage(Message message) {
    // The Android shell shows foreground messages in Flutter H5. Keep
    // system message notifications on the native background delivery path.
    if (_stopped || kIsWeb) return;
    final notice = incomingMessageNotice(
      android: android,
      foreground: _foreground,
      self: app.im.userId,
      message: message,
      conversations: app.im.conversations,
      openConversation: openConversation,
      watchingSinceMs: _watchingSinceMs,
    );
    if (notice == null) return;
    unawaited(_showMessageNotice(notice));
  }

  Future<void> _showMessageNotice(IncomingNotice notice) async {
    if (!android || _stopped) return;
    try {
      await _invoke<void>('notifyMessage', {
        'conversation_id': notice.conversationId,
        'title': notice.title,
        'body': notice.body,
        'user_id': app.im.userId,
      });
    } catch (_) {}
  }

  Future<void> enterConversation(String id) async {
    if (!android || id.isEmpty || _stopped) return;
    _openChats.remove(id);
    _openChats.add(id);
    await _sendOpenConversation();
  }

  Future<void> closeConversation(String id) async {
    if (!android || id.isEmpty) return;
    _openChats.remove(id);
    if (_stopped) return;
    await _sendOpenConversation();
  }

  Future<void> _sendOpenConversation() async {
    if (!android || _stopped) return;
    try {
      await _invoke<void>('setOpenConversation', openConversation);
    } catch (_) {}
  }

  void _stopInboxWatch() {
    final watch = _inboxWatch;
    _inboxWatch = null;
    if (watch != null) {
      app.im.removeListener(watch);
      app.im.unreadCount.removeListener(watch);
    }
    _liveMessages?.cancel();
    _liveMessages = null;
    _openChats.clear();
    _unreadByConversation = {};
    _badgeSent = null;
    _badgeForce = false;
    _inboxSyncScheduled = false;
  }

  /// Existing backend lease lasts 8 seconds. Never trust Flutter's resume on a
  /// PushKit cold launch: UIApplication may still be in the background.
  Future<void> updatePresence(bool active) {
    if (!ios || _stopped || !app.authenticated || _voipBound.isEmpty) {
      return Future<void>.value();
    }
    _leaseDesired = active;
    if (_leaseWork != null) return _leaseWork!;
    late final Future<void> work;
    work = _performPresence().whenComplete(() {
      if (identical(_leaseWork, work)) _leaseWork = null;
    });
    _leaseWork = work;
    return work;
  }

  Future<void> _performPresence() async {
    final generation = _generation, session = app.vault.generation;
    var requested = _leaseDesired;
    bool current() =>
        generation == _generation &&
        session == app.vault.generation &&
        !_stopped &&
        app.authenticated;
    try {
      do {
        requested = _leaseDesired;
        final status = objectMap(await _invoke<dynamic>('status'));
        if (!current()) return;
        final token = '${status['voip_token'] ?? ''}';
        if (status['environment'] != 'production' ||
            !RegExp(r'^[a-fA-F0-9]{32,200}$').hasMatch(token)) {
          return;
        }
        await app.api.post('/front/api/push/presence', {
          'platform': 'ios',
          'provider': 'apns_voip',
          'device_token': token,
          'active': requested && _foreground && status['foreground'] == true,
        });
      } while (current() && requested != _leaseDesired);
    } catch (_) {
      // The short backend lease expires naturally. A transient network failure
      // must not disable incoming notifications or start an aggressive retry.
    }
  }

  Future<void> acknowledge(String expected) async {
    if (!supported) return;
    await _invoke<void>('ackPending', expected);
    await readStatus();
  }

  Future<void> clearCall() async {
    if (!supported || _stopped) return;
    try {
      await _invoke<void>('clearCall');
    } catch (_) {}
  }

  Future<void> unbind() async {
    if (!supported) return;
    // Capture before stop clears native state. Local delivery must stop before
    // any remote request: an offline/expired session may never confirm unbind.
    final alertToken = '${native['token'] ?? ''}';
    final voipToken = '${native['voip_token'] ?? ''}';
    await stop();
    if (android) {
      await app.api.request('POST', '/front/api/push/unbind', {
        'platform': 'android',
        'device_id': app.vault.deviceId,
      }, retryAuth: false);
    } else if (ios) {
      // Attempt both independent slots, even if VoIP unbinding fails. Neither
      // operation may renew credentials merely to log the user out.
      try {
        if (RegExp(r'^[a-fA-F0-9]{32,200}$').hasMatch(voipToken)) {
          await app.api.request('POST', '/front/api/push/unbind', {
            'platform': 'ios',
            'provider': 'apns_voip',
            'device_token': voipToken,
          }, retryAuth: false);
        }
      } finally {
        // APNs uses this historical OpenIM cache slot too. Clear only during
        // explicit logout, never on kickout (another phone may own the slot).
        // An empty token is rejected by the SDK, so expire the real device
        // token. The next login binds the same token to the new account.
        if (app.im.ready &&
            RegExp(r'^[a-fA-F0-9]{32,200}$').hasMatch(alertToken)) {
          try {
            await app.im.sdk
                .updateFcmToken(fcmToken: alertToken, expireTime: 1)
                .timeout(nativeTimeout);
          } catch (_) {
            // Local sign-out is already done, so this must not be shown.
          }
        }
      }
    }
  }

  Future<void> stop() async {
    _stopped = true;
    ++_generation;
    ++_statusRequest;
    _bindingGeneration = null;
    _stopInboxWatch();
    _retry?.cancel();
    _retry = null;
    _lease?.cancel();
    _lease = null;
    _leaseDesired = false;
    _leaseWork = null;
    _voipBound = '';
    _bound = '';
    native = {};
    _started = false;
    if (supported) {
      channel.setMethodCallHandler(null);
      // Do not pretend native cleanup succeeded. AppController must keep a
      // failed cleanup barrier before permitting another account to log in.
      await _invoke<void>('stop');
    }
  }
}
