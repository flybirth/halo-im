import 'dart:convert';
import 'dart:js_interop';

import 'package:flutter/services.dart';

@JS('HaloPush')
external JSObject? get _host;

@JS('haloPushInvoke')
external JSPromise<JSString> _invoke(JSString request);

@JS('haloPushEvent')
external set _event(JSFunction? callback);

MethodChannel? shellPushChannel() =>
    _host == null ? null : const _ShellPushChannel();

class _ShellPushChannel extends MethodChannel {
  const _ShellPushChannel() : super('linkx/push');

  @override
  Future<T?> invokeMethod<T>(String method, [dynamic arguments]) async {
    try {
      final raw = await _invoke(
        jsonEncode({'method': method, 'args': arguments}).toJS,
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
    _event = handler == null
        ? null
        : ((JSString raw) {
            final event = jsonDecode(raw.toDart) as Map<String, dynamic>;
            handler(MethodCall(event['method'] as String, event['args']))
                .catchError((Object _) => null);
          }).toJS;
  }
}
