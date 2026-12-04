import 'dart:convert';
import 'dart:js_interop';

import 'package:flutter/services.dart';

@JS('HaloPush')
external JSObject? get _host;

@JS('webkit.messageHandlers.HaloPush')
external JSObject? get _webkitHost;

@JS('haloPushInvoke')
external JSPromise<JSString> _invoke(JSString request);

@JS('haloPushEvent')
external set _event(JSFunction? callback);

MethodChannel? shellPushChannel() =>
    _host == null ? null : const _ShellPushChannel();

bool get isIosShell => _host != null && _isWebKitHost();

bool _isWebKitHost() {
  try {
    return _webkitHost != null;
  } catch (_) {
    return false;
  }
}

MethodChannel? shellCallKitChannel() =>
    isIosShell ? const _ShellPushChannel('callKit.') : null;

final _eventHandlers = <String, Future<dynamic> Function(MethodCall)>{};

class _ShellPushChannel extends MethodChannel {
  const _ShellPushChannel([this.prefix = '']) : super('linkx/push');
  final String prefix;

  @override
  Future<T?> invokeMethod<T>(String method, [dynamic arguments]) async {
    try {
      final raw = await _invoke(
        jsonEncode({'method': '$prefix$method', 'args': arguments}).toJS,
      ).toDart;
      final reply = jsonDecode(raw.toDart) as Map<String, dynamic>;
      if (reply['ok'] == true) return reply['value'] as T?;
    } catch (_) {
      throw PlatformException(code: 'shell_push_failed');
    }
    throw PlatformException(code: 'shell_push_failed');
  }

  @override
  void setMethodCallHandler(Future<dynamic> Function(MethodCall)? handler) {
    if (handler == null) {
      _eventHandlers.remove(prefix);
    } else {
      _eventHandlers[prefix] = handler;
    }
    _event = _eventHandlers.isEmpty
        ? null
        : ((JSString raw) {
            final event = jsonDecode(raw.toDart) as Map<String, dynamic>;
            final method = event['method'] as String;
            final prefix = method.startsWith('callKit.') ? 'callKit.' : '';
            _eventHandlers[prefix]
                ?.call(
                  MethodCall(method.substring(prefix.length), event['args']),
                )
                .catchError((Object _) => null);
          }).toJS;
  }
}
