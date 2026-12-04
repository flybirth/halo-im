import 'dart:async';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/services.dart';

import 'api_error.dart';

/// Presentation only: never use these translations to decide authorization,
/// reconnects, or media fallback. Those continue to use the original error.
String userFeedbackError(Object error) {
  final String message;
  final String? code;
  if (error is ApiError) {
    message = error.message.trim();
    code = ((error.code == 0 ? null : error.code) ?? error.statusCode)
        ?.toString();
  } else if (error is PlatformException) {
    message = error.message?.trim() ?? '';
    code = _safeCode(error.code);
  } else {
    message = error.toString();
    code = null;
  }

  String result(String text) => text;

  if (error is ApiError) {
    final keyed = _keyedMessages[error.msgKey];
    if (keyed != null) return result(keyed);
  }

  // Keep useful Chinese business restrictions and native remediation intact.
  // SDK wrappers containing English diagnostics must go through translation.
  final plainMessage = message.replaceFirst(
    RegExp(r'^(?:Exception:|Bad state:)\s*'),
    '',
  );
  final sdkWrapper = plainMessage.startsWith('音视频连接异常');
  final plainBusinessMessage =
      error is ApiError ||
      error is PlatformException ||
      error is String ||
      error is StateError ||
      message.startsWith('Exception:');
  if (_chinese.hasMatch(plainMessage) &&
      !sdkWrapper &&
      plainBusinessMessage &&
      !_sensitive.hasMatch(plainMessage) &&
      !plainMessage.contains('\n') &&
      plainMessage.length <= 300) {
    return result(plainMessage);
  }
  final known = _serverMessages[plainMessage.toLowerCase()];
  if (known != null && !_sensitive.hasMatch(plainMessage)) {
    return known;
  }

  final detail = '${code ?? ''} $message'.toLowerCase();
  bool has(String value) => detail.contains(value);
  final denied =
      has('denied') ||
      has('restricted') ||
      has('not authorized') ||
      has('notallowed') ||
      has('not allowed');
  if (denied) {
    if (has('camera')) return result('摄像头权限未开启，请在系统设置中允许后重试');
    if (has('microphone') ||
        has('audio_access') ||
        has('audioaccess') ||
        has('record_audio')) {
      return result('麦克风权限未开启，请在系统设置中允许后重试');
    }
    if (has('photo') || has('gallery') || has('storage')) {
      return result('照片或文件访问权限未开启，请在系统设置中允许后重试');
    }
    if (has('notification')) return result('通知权限未开启，请在系统设置中允许通知');
    if (has('screen') || has('capture')) {
      return result('屏幕共享未获允许，请重新发起并在系统弹窗中确认');
    }
    if (error is PlatformException &&
        (has('permission') || has('notallowed'))) {
      return result('所需权限未获允许，请检查系统设置后重试');
    }
  }
  if (has('audiounitrecorder') ||
      has('audiorecord') ||
      has('microphone start') ||
      has('audio capture failed')) {
    return result('麦克风启动失败，请检查麦克风权限，结束其他录音或通话后重试');
  }
  if (has('camera') && (has('failed') || has('busy') || has('unavailable'))) {
    return result('摄像头暂时无法启动，请关闭其他占用摄像头的应用后重试');
  }
  if (has('notreadable') || has('device in use')) {
    return result('音视频设备暂不可用，请结束其他录音或通话后重试');
  }
  if (has('push_failed') || has('notification service unavailable')) {
    return result('通知服务暂不可用，请稍后重试');
  }
  if (has('thumbnail_failed')) return result('无法读取视频预览，请重新选择视频');
  if (has('invalid_path')) return result('无法读取本地文件，请重新选择');
  if (has('videoerror') ||
      has('playback') ||
      has('source error') ||
      has('decoder') ||
      has('exoplayer')) {
    return result('媒体暂时无法播放，请检查网络或重新打开');
  }
  if (has('token expired') ||
      has('token has expired') ||
      has('login is required') ||
      has('not logged in') ||
      has('no_session') ||
      has('unauthorized') ||
      (error is ApiError && error.unauthorized)) {
    return result('登录状态已过期，请重新登录');
  }
  if (has('invalid password') || has('incorrect password')) {
    return result('账号或密码不正确，请检查后重试');
  }
  if (has('too many requests') ||
      has('rate limit') ||
      (error is ApiError && error.statusCode == 429)) {
    return result('操作过于频繁，请稍后重试');
  }
  if (has('forbidden') || has('permission denied')) {
    return result('当前账号没有执行此操作的权限');
  }
  if (error is TimeoutException ||
      has('timed out') ||
      has('timeout') ||
      (error is DioException &&
          const {
            DioExceptionType.connectionTimeout,
            DioExceptionType.sendTimeout,
            DioExceptionType.receiveTimeout,
          }.contains(error.type))) {
    return result('连接超时，请检查网络后重试');
  }
  if (error is HandshakeException ||
      has('certificate') ||
      has('ssl handshake') ||
      (error is DioException &&
          error.type == DioExceptionType.badCertificate)) {
    return result('安全连接校验失败，请稍后重试或联系管理员');
  }
  if (error is SocketException ||
      has('network') ||
      has('offline') ||
      has('connection refused') ||
      has('connection reset') ||
      (error is DioException &&
          error.type == DioExceptionType.connectionError)) {
    return result('网络连接失败，请检查网络后重试');
  }
  if (error is FormatException ||
      has('unexpected eof') ||
      has('json parse') ||
      has('jsondecode')) {
    return result('服务响应不完整，请稍后重试');
  }
  if (has('cancelled') ||
      has('canceled') ||
      (error is DioException && error.type == DioExceptionType.cancel)) {
    return result('操作已取消');
  }
  if (sdkWrapper ||
      has('trtc') ||
      has('enterroom') ||
      has('livekit') ||
      has('media connection')) {
    return result('音视频连接暂时异常，请重新连接；若仍失败，请联系管理员');
  }
  if (error is ApiError ||
      (error is DioException && error.type == DioExceptionType.badResponse)) {
    return result('服务暂时无法完成此操作，请稍后重试');
  }
  // Do not put raw plugin exceptions, signed URLs, tokens or native stack
  // traces on screen. The stable error code remains available for support.
  return result('操作未完成，请重试；若仍失败，请联系管理员');
}

const _keyedMessages = {
  'group.not_member': '你已不在这个群聊中',
  'group.not_found': '群聊不存在或已解散',
  'call.not_friends': '只能与好友通话',
  'call.blocked': '无法与该用户通话',
  'call.official_service_disabled': '官方客服不支持语音或视频通话',
};

const _serverMessages = {
  'you are not a member of this group': '你已不在这个群聊中',
  'group not found': '群聊不存在或已解散',
  'you can only call friends': '只能与好友通话',
  'unable to call this user': '无法与该用户通话',
  'official customer service does not support voice or video calls':
      '官方客服不支持语音或视频通话',
  'this username is already taken': '该账号已经被占用',
  '请输入6位数字邀请码': '请输入6位数字邀请码',
  '邀请码无效': '邀请码无效',
  'this email is already registered': '该邮箱已注册',
  'user already exists': '用户已存在',
  'user not found': '用户不存在',
  'incorrect password': '密码错误',
  'account has been disabled': '账号已被禁用',
  'username and password are required': '用户名和密码必填',
  'account and password are required': '账号和密码必填',
  'email or phone is required': '邮箱或手机号必填',
  'invalid parameters': '参数无效',
  'missing parameters': '参数不完整',
  'server error': '服务器错误',
  'request failed': '请求失败',
};

final _chinese = RegExp(r'[\u3400-\u9fff]');
final _sensitive = RegExp(
  r'https?://|bearer\s|(?:token|usersig|secret|password|authorization)\s*[:=]',
  caseSensitive: false,
);

String? _safeCode(String value) {
  if (RegExp(r'^-?\d{1,9}$').hasMatch(value)) return value;
  if (value.length > 48 ||
      !RegExp(r'^[a-zA-Z][a-zA-Z0-9_-]*$').hasMatch(value) ||
      RegExp(r'^[a-fA-F0-9]{16,}$').hasMatch(value)) {
    return null;
  }
  return value;
}
