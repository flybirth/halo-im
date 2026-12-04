import 'dart:async';
import 'dart:convert';
import 'dart:js_interop';

import 'package:flutter/services.dart';
import 'package:flutter_openim_sdk/flutter_openim_sdk.dart';

@JS('haloOpenIMRequest')
external JSPromise<JSString> _request(JSString method, JSString args);

@JS('haloOpenIMEvent')
external set _event(JSFunction? callback);

IMManager? _manager;
IMManager platformOpenIm() => _manager ??= IMManager(const _BrowserChannel());

class _BrowserChannel extends MethodChannel {
  const _BrowserChannel() : super('flutter_openim_sdk');

  @override
  Future<T?> invokeMethod<T>(String method, [dynamic arguments]) async {
    final Map<String, dynamic> result;
    try {
      final raw = await _request(
        method.toJS,
        jsonEncode(arguments ?? const {}).toJS,
      ).toDart;
      result = jsonDecode(raw.toDart) as Map<String, dynamic>;
    } catch (_) {
      throw PlatformException(code: 'web_im_unavailable', message: '消息服务暂不可用');
    }
    if (result['ok'] != true) {
      throw PlatformException(
        code: '${result['code'] ?? 'web_im_error'}',
        message: '消息服务操作未完成',
      );
    }
    return result['value'] as T?;
  }

  @override
  void setMethodCallHandler(Future<dynamic> Function(MethodCall)? handler) {
    _event = handler == null
        ? null
        : ((JSString raw) {
            final event = jsonDecode(raw.toDart) as Map<String, dynamic>;
            unawaited(
              handler(MethodCall(event['method'] as String, event['arguments']))
                  .then<void>((_) {}, onError: (Object _) {}),
            );
          }).toJS;
  }
}
