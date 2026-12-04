import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:linkx_flutter/core/api_error.dart';
import 'package:linkx_flutter/core/device_media_save.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('save reports where the phone put the file', () async {
    const channel = MethodChannel('linkx/media-test');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          expect(call.method, 'saveToDevice');
          expect(call.arguments['kind'], 'video');
          return 'gallery';
        });
    expect(
      await DeviceMediaSave.save(
        path: '/tmp/a.mp4',
        name: 'video.mp4',
        kind: 'video',
        transport: channel,
      ),
      'gallery',
    );
    expect(savedMediaMessage('gallery'), '已保存到相册');
    expect(savedMediaMessage('downloads'), '已保存到下载');
    expect(savedMediaMessage('picker'), isEmpty);
  });

  test('a native refusal stays a short message', () async {
    const channel = MethodChannel('linkx/media-test-fail');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          throw PlatformException(code: 'save_failed', message: '请允许添加到相册后再保存');
        });
    expect(
      DeviceMediaSave.save(
        path: '/tmp/a.jpg',
        name: 'image.jpg',
        kind: 'image',
        transport: channel,
      ),
      throwsA(
        isA<ApiError>().having(
          (error) => error.message,
          'message',
          '请允许添加到相册后再保存',
        ),
      ),
    );
  });
}
