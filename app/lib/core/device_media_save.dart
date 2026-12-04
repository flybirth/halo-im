import 'package:flutter/services.dart';

import 'api_error.dart';

/// Puts a file that already lives inside the app onto the phone.
/// `gallery` is the photo library, `downloads` is the system download folder,
/// and `picker` means the system asked the user where to put the file.
class DeviceMediaSave {
  static const channel = MethodChannel('linkx/media');

  static Future<String> save({
    required String path,
    required String name,
    required String kind,
    MethodChannel? transport,
  }) async {
    try {
      final where = await (transport ?? channel).invokeMethod<String>(
        'saveToDevice',
        {'path': path, 'name': name, 'kind': kind},
      );
      if (where != 'gallery' && where != 'downloads' && where != 'picker') {
        throw const ApiError('无法保存到手机');
      }
      return where!;
    } on PlatformException catch (error) {
      throw ApiError(
        (error.message == null || error.message!.isEmpty)
            ? '无法保存到手机'
            : error.message!,
      );
    }
  }
}

String savedMediaMessage(String where) => switch (where) {
  'gallery' => '已保存到相册',
  'downloads' => '已保存到下载',
  _ => '',
};
