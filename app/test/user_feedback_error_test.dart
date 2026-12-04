import 'dart:async';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:linkx_flutter/app_controller.dart';
import 'package:linkx_flutter/core/api_error.dart';

void main() {
  test('keeps Chinese business limits and native remediation', () {
    expect(friendlyError(const ApiError('仅群主和管理员可以修改群头像')), '仅群主和管理员可以修改群头像');
    expect(
      friendlyError(const ApiError('操作需要主播批准', code: 403)),
      '操作需要主播批准',
    );
    expect(
      friendlyError(
        PlatformException(code: 'call_session_failed', message: '请返回应用前台开启通话'),
      ),
      '请返回应用前台开启通话',
    );
    expect(friendlyError(Exception('仅主播可以批准投屏')), '仅主播可以批准投屏');
    expect(friendlyError(StateError('请先结束当前通话')), '请先结束当前通话');
    expect(friendlyError('会议已结束，请重新加入'), '会议已结束，请重新加入');
    expect(
      friendlyError(const ApiError('该账号已经被占用', code: 1101)),
      '该账号已经被占用',
    );
    expect(
      friendlyError(
        const ApiError('This username is already taken', code: 1101),
      ),
      '该账号已经被占用',
    );
  });

  for (final entry in {
    'camera_access_denied': '摄像头权限未开启',
    'CameraAccessDenied': '摄像头权限未开启',
    'AudioAccessDenied': '麦克风权限未开启',
    'microphone_permission_denied': '麦克风权限未开启',
    'photos_access_denied': '照片或文件访问权限未开启',
    'notification_permission_denied': '通知权限未开启',
    'screen_capture_denied': '屏幕共享未获允许',
  }.entries) {
    test('localizes native permission ${entry.key}', () {
      final text = friendlyError(PlatformException(code: entry.key));
      expect(text, startsWith(entry.value));
      expect(text, isNot(contains('错误码')));
    });
  }

  test('does not confuse business denial with operating system permission', () {
    final text = friendlyError(const ApiError('Permission denied', code: 403));
    expect(text, contains('当前账号没有执行此操作的权限'));
    expect(text, isNot(contains('系统设置')));
  });

  test('maps call and group access denials from msg_key and English copy', () {
    expect(
      friendlyError(
        const ApiError(
          'You are not a member of this group',
          code: 403,
          msgKey: 'group.not_member',
        ),
      ),
      '你已不在这个群聊中',
    );
    expect(
      friendlyError(
        const ApiError(
          'You can only call friends',
          code: 403,
          msgKey: 'call.not_friends',
        ),
      ),
      '只能与好友通话',
    );
    expect(
      friendlyError(
        const ApiError('Unable to call this user', code: 403, msgKey: 'call.blocked'),
      ),
      '无法与该用户通话',
    );
    expect(
      friendlyError(
        const ApiError(
          'Official customer service does not support voice or video calls',
          code: 403,
          msgKey: 'call.official_service_disabled',
        ),
      ),
      '官方客服不支持语音或视频通话',
    );
    expect(
      friendlyError(const ApiError('You are not a member of this group', code: 403)),
      '你已不在这个群聊中',
    );
  });

  test(
    'translates wrapped recorder failure while retaining TRTC error code',
    () {
      final text = friendlyError(
        const ApiError(
          '音视频连接异常（-1308）：AudioUnitRecorder start failed.',
          code: -1308,
        ),
      );
      expect(text, contains('麦克风启动失败'));
      expect(text, contains('结束其他录音或通话后重试'));
      expect(text, isNot(contains('-1308')));
      expect(text, isNot(contains('AudioUnit')));
    },
  );

  test('unknown media diagnostic is localized and retains support code', () {
    final text = friendlyError(
      const ApiError(
        '音视频连接异常（-100013）：Unknown internal media diagnostic userSig=secret',
        code: -100013,
      ),
    );
    expect(text, contains('音视频连接暂时异常'));
    expect(text, isNot(contains('-100013')));
    expect(text, isNot(contains('userSig')));
    expect(text, isNot(contains('secret')));
  });

  test('network timeout, TLS and response parse errors are actionable', () {
    expect(
      friendlyError(TimeoutException('private request')),
      contains('连接超时'),
    );
    expect(
      friendlyError(const SocketException('private address')),
      contains('网络连接失败'),
    );
    expect(
      friendlyError(const HandshakeException('private certificate')),
      contains('安全连接校验失败'),
    );
    expect(
      friendlyError(const FormatException('Unexpected EOF')),
      contains('服务响应不完整'),
    );
    expect(
      friendlyError(
        DioException(
          requestOptions: RequestOptions(
            path: 'https://private.test?token=secret',
          ),
          type: DioExceptionType.receiveTimeout,
        ),
      ),
      contains('连接超时'),
    );
  });

  test('login, rate limits, playback and cancellation are localized', () {
    expect(
      friendlyError(const ApiError('token has expired', code: 401)),
      '登录状态已过期，请重新登录',
    );
    expect(
      friendlyError(const ApiError('Too many requests', statusCode: 429)),
      contains('操作过于频繁'),
    );
    expect(
      friendlyError(
        PlatformException(code: 'VideoError', message: 'Source error'),
      ),
      contains('媒体暂时无法播放'),
    );
    expect(friendlyError(const ApiError('User cancelled')), '操作已取消');
  });

  test('never shows exception details, signed URLs or credentials', () {
    for (final error in <Object>[
      PlatformException(
        code: 'unknown_failure',
        message: 'Failed url=https://private.test?token=secret',
        details: {'userSig': 'secret'},
      ),
      const ApiError('请求异常 token=secret'),
      Exception('unexpected credential secret'),
      PlatformException(code: 'aabbccddeeff11223344556677889900'),
    ]) {
      final text = friendlyError(error);
      expect(text, isNot(contains('secret')));
      expect(text, isNot(contains('private.test')));
      expect(text, isNot(contains('userSig')));
      expect(text, isNot(contains('aabbccddeeff')));
    }
    expect(
      friendlyError(PlatformException(code: 'unknown_failure')),
      isNot(contains('错误码')),
    );
  });

  test(
    'existing Chinese code is not duplicated and success code is hidden',
    () {
      expect(
        friendlyError(const ApiError('服务暂时异常（HTTP 502）', statusCode: 502)),
        '服务暂时异常（HTTP 502）',
      );
      expect(
        friendlyError(const ApiError('音视频连接异常', code: 0)),
        isNot(contains('错误码：0')),
      );
    },
  );
}
