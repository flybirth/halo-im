import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

import 'core/api_error.dart';
import 'core/business_api.dart';
import 'core/saved_login.dart';
import 'core/screen_awake.dart';
import 'core/session_vault.dart';
import 'core/user_feedback_error.dart';
import 'im/openim_service.dart';
import 'calls/call_controller.dart';
import 'calls/tencent_call_media.dart';
import 'calls/hybrid_call_media.dart';
import 'calls/native_call_coordinator.dart';
import 'calls/android_call_audio.dart';
import 'live/live_float.dart';
import 'meetings/meeting_float.dart';
import 'contacts/device_contacts.dart';
import 'notifications/push_controller.dart';
import 'notifications/shell_push_channel.dart';

class AppController extends ChangeNotifier {
  AppController({
    required this.api,
    required this.vault,
    required this.im,
    this.pushFactory,
    this.presentCallUi = false,
    DeviceContactsBook? deviceContacts,
  }) : deviceContacts = deviceContacts ?? DeviceContactsBook() {
    api.onSessionExpired = () {
      // BusinessApi clears the expired generation before notifying us. Its
      // storage operation may finish after a different account has logged in.
      if (authenticated && vault.session == null) unawaited(_expire());
    };
    im.onKickedOffline = () {
      // Ignored while this attempt is still replacing the previous connection.
      // The SDK also drops a kick until the new sdk.login has succeeded.
      // Once that login is accepted, a kick is this account leaving.
      if (authenticated && !_replacingIm) {
        unawaited(_expire(message: _otherDeviceMessage()));
      }
    };
    im.onTokenExpired = () {
      unawaited(_repairIm());
    };
    // A lock-screen answer is stored natively. This listener is what
    // accepts it once the message socket is up, and what ends the system
    // call when the in-app call ends.
    im.addListener(_armNativeCalls);
  }
  final BusinessApi api;
  final SessionVault vault;
  final OpenImService im;
  final PushController Function(AppController)? pushFactory;
  final bool presentCallUi;
  final DeviceContactsBook deviceContacts;
  late final push = pushFactory?.call(this) ?? PushController(this);
  late final calls = CallController(
    api: api,
    im: im,
    media: HybridCallMedia(),
    requestPermissions: requestCallPermissions,
    isMediaBusy: () => meetingActive,
    presentUi: presentCallUi,
  );
  late final nativeCalls = NativeCallCoordinator(
    calls: calls,
    ready: () => authenticated && im.ready,
    userId: () => im.userId,
    isMediaBusy: () => meetingActive,
    channel: shellCallKitChannel(),
    ios: kIsWeb ? isIosShell : null,
  );
  late final callAudio = AndroidCallAudio(calls);
  bool initializing = true;
  bool busy = false;
  bool authenticated = false;
  bool meetingActive = false;
  final navigatorKey = GlobalKey<NavigatorState>();
  MeetingFloat? meetingFloat;
  LiveFloat? liveFloat;

  void holdMeeting(MeetingFloat value) {
    final first = meetingFloat == null;
    meetingFloat = value;
    // Replacing an open meeting keeps the hold taken for the first one.
    // The replaced meeting's clear does not run, so a second acquire would
    // leave the screen on after the last meeting ends.
    if (first) unawaited(ScreenAwake.acquire());
    notifyListeners();
  }

  void clearMeeting(MeetingFloat value) {
    if (!identical(meetingFloat, value)) return;
    meetingFloat = null;
    unawaited(ScreenAwake.release());
    notifyListeners();
  }

  void holdLive(LiveFloat value) {
    liveFloat = value;
    unawaited(ScreenAwake.acquire());
    notifyListeners();
  }

  void clearLive(LiveFloat value) {
    if (!identical(liveFloat, value)) return;
    liveFloat = null;
    unawaited(ScreenAwake.release());
    notifyListeners();
  }

  String? error;
  // What this attempt is doing, so the login page can say which account was
  // sent. Never includes the password.
  String? activity;
  Json appConfig = {};
  int _accountEpoch = 0;
  bool _replacingIm = false;
  int _imReplaceTicket = 0;
  int? _repairingEpoch;
  Future<void> _imOperations = Future<void>.value();
  Future<void>? _expiring;
  Future<void>? _loggingOut;
  bool _cleanupFailed = false;

  bool _ownsSession(int epoch, int generation, String userId) =>
      epoch == _accountEpoch &&
      generation == vault.generation &&
      vault.session?.userId == userId;

  // A check before disconnect is not enough: a native logout already in flight
  // can finish after the next login. Serialize native mutations across accounts.
  Future<void> _withIm(Future<void> Function() action) {
    final result = _imOperations.then((_) => action());
    _imOperations = result.then<void>(
      (_) {},
      onError: (Object _, StackTrace _) {},
    );
    return result;
  }

  int _beginImReplace() {
    _replacingIm = true;
    return ++_imReplaceTicket;
  }

  void _endImReplace(int ticket) {
    if (ticket == _imReplaceTicket) _replacingIm = false;
  }

  /// CallKit must attach only after the message socket is ready. Starting
  /// earlier returns at once and never retries, so a lock-screen answer is
  /// ignored and hangup leaves the system call on screen.
  void _armNativeCalls() {
    if (!calls.presentUi ||
        !authenticated ||
        !im.ready ||
        !nativeCalls.ios ||
        nativeCalls.listening) {
      return;
    }
    unawaited(nativeCalls.start());
  }

  Future<void> _connectSession(
    AuthSession session,
    int epoch,
    int generation, {
    int? replaceTicket,
  }) {
    // Take the flag before the first await. A kick queued for the previous
    // connection can otherwise land after authenticated is already true.
    final ticket = replaceTicket ?? _beginImReplace();
    return _withIm(() async {
      final previousAccepted = im.onSessionAccepted;
      void accepted() => _endImReplace(ticket);
      im.onSessionAccepted = accepted;
      void check() {
        if (!_ownsSession(epoch, generation, session.userId)) {
          throw const ApiError('登录会话已改变');
        }
      }

      try {
        check();
        // Also retry a previous failed native cleanup before allowing a new login.
        // A native logout that is already finished throws; the new login still runs.
        try {
          await im.disconnect();
        } catch (_) {
          // The SDK reports 10101 once logout has already finished.
        }
        check();
        await im.connect(session);
        check();
      } finally {
        _endImReplace(ticket);
        if (identical(im.onSessionAccepted, accepted)) {
          im.onSessionAccepted = previousAccepted;
        }
      }
    });
  }

  Future<void> initialize({
    bool reselect = false,
    bool launchScreen = true,
  }) async {
    final epoch = ++_accountEpoch;
    var pushCleared = false;
    // The cold start may cover the window. A tap on the login screen must
    // stay there: the splash has no way back if a line probe does not return.
    if (launchScreen) {
      initializing = true;
    } else {
      busy = true;
      activity = '正在重新连接…';
    }
    error = null;
    notifyListeners();
    try {
      await vault.load();
      if (epoch != _accountEpoch) return;
      if (reselect) api.origins.forgetSelection();
      if (vault.session == null) {
        // Native push ownership survives process death. A login screen must
        // not retain it, even if the subsequent public config request fails.
        await push.stop();
        pushCleared = true;
      }
      var attempts = 0;
      for (;;) {
        try {
          final config = await api.loadAppConfig();
          if (epoch != _accountEpoch) return;
          if (config is Map) appConfig = Map<String, dynamic>.from(config);
          if (vault.session != null) {
            final generation = vault.generation;
            final AuthSession session;
            try {
              final pending = api.refresh(forceImToken: true);
              // Other lines are available, so this one does not get to sit.
              // A single line keeps the normal request timeout.
              session = api.origins.origins.length > 1
                  ? await pending.timeout(
                      const Duration(seconds: 8),
                      onTimeout: () {
                        api.abandonRefresh();
                        throw const ApiError(
                          '网络连接失败，请检查网络后重试',
                          retryable: true,
                        );
                      },
                    )
                  : await pending;
            } on ApiError catch (e) {
              if (e.retryable) api.abandonRefresh();
              if (e.unauthorized && epoch == _accountEpoch) await _expire();
              rethrow;
            }
            if (epoch != _accountEpoch) return;
            unawaited(api.origins.rememberCurrent());
            // The launch screen only waits for the account session. Message
            // login continues after the home page is shown. Own the IM
            // connection before the home page is built, so a late kick of the
            // previous connection cannot sign this session out.
            final ticket = _beginImReplace();
            // Drop the launch gate before any side effect can notify. The
            // navigator keeps its first route, so a notify while this is still
            // true leaves 正在连接 on screen after the session is ready.
            initializing = false;
            if (!launchScreen) {
              busy = false;
              activity = null;
            }
            authenticated = true;
            callAudio.start();
            notifyListeners();
            try {
              await _connectSession(
                session,
                epoch,
                generation,
                replaceTicket: ticket,
              );
            } catch (e) {
              if (epoch == _accountEpoch &&
                  vault.session?.userId == session.userId) {
                error = friendlyError(e);
              }
            } finally {
              _endImReplace(ticket);
            }
            if (epoch == _accountEpoch) _armNativeCalls();
          }
          break;
        } on ApiError catch (e) {
          if (epoch != _accountEpoch) return;
          if (!e.retryable || e.unauthorized) rethrow;
          attempts++;
          api.abandonRefresh();
          if (api.origins.current == null) {
            // No line answered. Reload the document once, then stop.
            if (attempts >= 2) rethrow;
            api.origins.forgetSelection();
            continue;
          }
          final moreLines = api.origins.origins.length > 1;
          // Leave the host that failed before giving up, including on the
          // last attempt, so the next login does not start there again.
          // A single published line is probed once more, then reported.
          if (moreLines) {
            api.origins.dropCurrent();
          } else {
            api.origins.forgetSelection();
          }
          if (attempts >= 8 ||
              (!moreLines && attempts >= 2) ||
              api.origins.origins.isEmpty) {
            rethrow;
          }
          continue;
        }
      }
    } catch (_) {
      // The person has not typed anything. A failed automatic restore
      // leaves the empty login form, with no error and no restore button.
      if (epoch == _accountEpoch) error = null;
    } finally {
      if (epoch == _accountEpoch && !authenticated && !pushCleared) {
        // Preserve renewable credentials on a temporary startup failure, but
        // stop delivery while this process can only display the login screen.
        try {
          await push.stop();
        } catch (e) {
          _cleanupFailed = true;
          error = '本机通知尚未关闭，请重试：${friendlyError(e)}';
        }
      }
      if (launchScreen) initializing = false;
      if (epoch == _accountEpoch && !launchScreen) {
        busy = false;
        activity = null;
      }
      notifyListeners();
    }
  }

  Future<void> authenticate(
    Json fields, {
    bool register = false,
    bool remember = true,
  }) async {
    if (busy) return;
    final label = _submittedAccount(fields, register: register);
    busy = true;
    final cleanup = authenticated ? _expire() : _expiring;
    var epoch = ++_accountEpoch;
    authenticated = false;
    error = null;
    activity = cleanup != null
        ? '正在结束上一次登录…'
        : _submittingActivity(label, register: register);
    notifyListeners();
    try {
      // Do not let an older calls/push/IM cleanup stop the newly logged-in user.
      // A native call that never returns must not leave this button spinning.
      if (cleanup != null) {
        try {
          await cleanup.timeout(_nativeDeadline);
        } on TimeoutException {
          if (epoch == _accountEpoch) {
            _cleanupFailed = true;
            throw const ApiError('旧账号的本机连接尚未清理完成，请重试');
          }
        }
      }
      if (epoch != _accountEpoch) return;
      if (_cleanupFailed) {
        // A failed call/audio/push cleanup is not safe to leave running under a
        // new account. Retry the full barrier, not only the IM SDK logout.
        final retry = _expire();
        epoch = _accountEpoch;
        await retry;
        if (epoch != _accountEpoch) return;
        if (_cleanupFailed) {
          throw const ApiError('旧账号的本机连接尚未清理完成，请重试');
        }
      }
      error = null;
      activity = _submittingActivity(label, register: register);
      notifyListeners();
      // Registration creates an account, so a transport failure must not be
      // sent again. Login can move to the next published line.
      final data = register
          ? await api.request(
              'POST',
              '/front/api/register/email',
              {
                ...fields,
                'platform_id': api.platformId,
                'device_id': vault.deviceId,
              },
              authenticated: false,
              retryAuth: false,
            )
          : await _submitLogin(fields, epoch);
      if (epoch != _accountEpoch) return;
      if (data == null) return;
      if (data is! Map) throw const ApiError('登录响应不完整');
      final session = AuthSession(Map<String, dynamic>.from(data));
      if (!session.complete) throw const ApiError('登录凭据不完整，请重试');
      await vault.clear();
      if (epoch != _accountEpoch) return;
      final generation = vault.generation;
      // Preserve renewable credentials if the IM transport is temporarily unavailable.
      await vault.save(session);
      if (epoch != _accountEpoch) return;
      try {
        final saved = SavedLogin(vault.store);
        final password = (fields['password'] ?? '').toString();
        if (remember) {
          await saved.write(label, password);
        } else {
          await saved.clear();
        }
      } catch (_) {
        // Remembering the form is optional. The account session is already stored.
      }
      if (epoch != _accountEpoch) return;
      // Account login has succeeded. The message SDK callback does not
      // return when its socket closes, which left this button spinning.
      // Own the IM connection before the page switches, so a kick of the
      // previous connection cannot clear this session.
      final ticket = _beginImReplace();
      authenticated = true;
      busy = false;
      callAudio.start();
      notifyListeners();
      try {
        await _connectSession(
          session,
          epoch,
          generation,
          replaceTicket: ticket,
        );
      } catch (e) {
        if (epoch == _accountEpoch && vault.session?.userId == session.userId) {
          error = friendlyError(e);
        }
      } finally {
        _endImReplace(ticket);
      }
      if (epoch == _accountEpoch) _armNativeCalls();
    } catch (e) {
      if (epoch == _accountEpoch) {
        error = _attemptFailure(e, label, register: register);
      }
    } finally {
      if (epoch == _accountEpoch) {
        busy = false;
        activity = null;
        notifyListeners();
      }
    }
  }

  /// Login only. A dead host used to be saved as the current line, and every
  /// later tap kept using it. Startup restore already drops that host.
  Future<dynamic> _submitLogin(Json fields, int epoch) async {
    var switches = 0;
    var reprobed = false;
    var originsReloaded = false;
    for (;;) {
      if (epoch != _accountEpoch) return null;
      try {
        // Probe before the login deadline. A line check can take the whole
        // probe window, and that must not count as the login itself hanging.
        await api.origins.initialize();
        if (epoch != _accountEpoch) return null;
        final pending = api.request(
          'POST',
          '/front/api/login',
          {
            ...fields,
            'platform_id': api.platformId,
            'device_id': vault.deviceId,
          },
          authenticated: false,
          retryAuth: false,
        );
        // The timeout ends the wait. The underlying request may still finish.
        unawaited(pending.then((_) {}, onError: (Object _, StackTrace _) {}));
        final data = await pending.timeout(
          const Duration(seconds: 15),
          onTimeout: () =>
              throw const ApiError('网络连接失败，请检查网络后重试', retryable: true),
        );
        if (data == null) throw const ApiError('登录响应不完整');
        unawaited(api.origins.rememberCurrent());
        return data;
      } on ApiError catch (error) {
        if (epoch != _accountEpoch) return null;
        if (!error.retryable || error.unauthorized) rethrow;
        if (api.origins.current == null) {
          // No line answered. One fresh document, then surface the error.
          // This does not consume the single-line login retry below.
          if (originsReloaded) rethrow;
          originsReloaded = true;
          api.origins.forgetSelection();
        } else if (api.origins.origins.length > 1) {
          // Leave the host that just failed, including on the last attempt,
          // so the next tap does not start there again.
          api.origins.dropCurrent();
          if (switches >= 4 || api.origins.origins.isEmpty) rethrow;
          switches++;
        } else if (reprobed) {
          rethrow;
        } else {
          reprobed = true;
          api.origins.forgetSelection();
        }
        if (epoch != _accountEpoch) return null;
        activity = '正在切换线路…';
        notifyListeners();
      }
    }
  }

  static String _submittedAccount(Json fields, {required bool register}) {
    final raw = register ? fields['username'] : fields['account'];
    return (raw ?? '').toString().trim();
  }

  static String _submittingActivity(String label, {required bool register}) {
    final verb = register ? '正在注册' : '正在登录';
    return label.isEmpty ? '$verb…' : '$verb「$label」…';
  }

  String _otherDeviceMessage() {
    final name = (vault.session?.data['username'] ?? '').toString().trim();
    if (name.isEmpty) return '账号已在其他设备登录';
    return '「$name」已在其他设备登录，请重新登录';
  }

  static String _attemptFailure(
    Object error,
    String label, {
    required bool register,
  }) {
    final reason = friendlyError(error);
    final verb = register ? '注册' : '登录';
    if (label.isEmpty) return '$verb失败：$reason';
    return '「$label」$verb失败：$reason';
  }

  /// Pull-to-refresh reloads rows once the SDK is in, and starts the message
  /// login again when that callback never arrived.
  Future<void> reloadMessages() async {
    final session = vault.session;
    if (!authenticated || session == null) return;
    if (im.ready) {
      _armNativeCalls();
      await im.refreshConversations();
      return;
    }
    // A login is already in flight. Starting another one logs out of it.
    if (im.connectInFlight) return;
    try {
      await _connectSession(session, _accountEpoch, vault.generation);
      _armNativeCalls();
    } catch (e) {
      if (authenticated && vault.session?.userId == session.userId) {
        error = friendlyError(e);
        notifyListeners();
      }
    }
  }

  Future<void> logout() {
    final pending = _loggingOut;
    if (pending != null) return pending;
    if (busy) return Future<void>.value();
    busy = true;
    authenticated = false;
    ++_accountEpoch;
    _repairingEpoch = null;
    notifyListeners();
    final result = _finishLogout();
    _loggingOut = result;
    return result;
  }

  static const _nativeDeadline = Duration(seconds: 8);

  Future<void> _finishLogout() async {
    Future<void> attempt(Future<void> Function() action) async {
      try {
        await action().timeout(_nativeDeadline);
      } catch (_) {
        // Remote confirmation is best-effort. This device is already signed out.
      }
    }

    try {
      await attempt(push.unbind);
      if (calls.active) await attempt(calls.end);
      if (vault.session != null) {
        await attempt(() async {
          // Never renew a session merely to log it out.
          await api.request('POST', '/front/api/logout', {}, retryAuth: false);
        });
      }
    } finally {
      await _expire();
      busy = false;
      _loggingOut = null;
      notifyListeners();
    }
  }

  Future<void> _expire({String? message}) {
    final pending = _expiring;
    if (pending != null) return pending;
    final epoch = ++_accountEpoch;
    _repairingEpoch = null;
    _replacingIm = false;
    authenticated = false;
    meetingActive = false;
    unawaited(ScreenAwake.reset());
    meetingFloat?.close();
    final floatingLive = liveFloat;
    if (floatingLive != null && floatingLive.minimized) {
      liveFloat = null;
      unawaited(floatingLive.disposeSession());
    }
    calls.stopMonitoring();
    activity = null;
    // Show the reason before native cleanup. The login page used to come
    // back with a plain button because this assignment waited on those calls.
    if (message != null) error = message;
    notifyListeners();
    final result = _finishExpire(message, epoch);
    _expiring = result;
    return result;
  }

  Future<void> _finishExpire(String? message, int epoch) async {
    Object? cleanupFailure;
    Future<void> cleanup(Future<void> Function() action) async {
      try {
        await action().timeout(_nativeDeadline);
      } catch (e) {
        cleanupFailure ??= e;
      }
    }

    // Invalidate the vault generation before the first native await. Even a
    // refresh that is already on the network can no longer restore credentials.
    // Issue native push stop immediately. A blocked secure-store/call cleanup
    // must not keep the expired user's notification channel running.
    final pushCleanup = cleanup(push.stop);
    await cleanup(vault.clear);
    await pushCleanup;
    await cleanup(nativeCalls.stop);
    await cleanup(callAudio.stop);
    await cleanup(calls.reset);
    await cleanup(() => _withIm(im.disconnect));
    // A leftover native session still blocks the next login. It is not a
    // failure to show after the account on this device is already gone.
    _cleanupFailed = cleanupFailure != null;
    // A newer login already replaced this attempt. Do not clear its message.
    if (epoch == _accountEpoch) {
      error = message;
      notifyListeners();
    }
    _expiring = null;
  }

  Future<void> _repairIm() async {
    final epoch = _accountEpoch;
    final generation = vault.generation;
    final userId = vault.session?.userId;
    if (_repairingEpoch == epoch || !authenticated || userId == null) return;
    _repairingEpoch = epoch;
    bool current() => authenticated && _ownsSession(epoch, generation, userId);
    try {
      final next = await api.refresh(forceImToken: true);
      if (!current() || next.userId != userId) return;
      await _withIm(() async {
        if (!current()) return;
        await im.disconnect(preserveSession: true);
        if (!current()) return;
        await im.connect(next);
      });
      if (current()) {
        _armNativeCalls();
        if (nativeCalls.listening) unawaited(nativeCalls.flush());
      }
    } on ApiError catch (e) {
      if (!current()) return;
      if (e.unauthorized) {
        await _expire(message: '登录已过期，请重新登录');
      } else {
        error = friendlyError(e);
        notifyListeners();
      }
    } catch (_) {
      if (!current()) return;
      error = '消息连接恢复失败，请检查网络';
      notifyListeners();
    } finally {
      if (_repairingEpoch == epoch) _repairingEpoch = null;
    }
  }

  bool enabled(String key, {bool fallback = true}) {
    final value = appConfig[key];
    if (value == null) return fallback;
    return value.toString() == '1';
  }
}

String friendlyError(Object error) => userFeedbackError(error);
