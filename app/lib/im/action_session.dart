import '../app_controller.dart';
import '../core/api_error.dart';

/// Capture when an interaction starts, before showing its confirmation dialog.
/// A new login of the same user is a different authority, not a continuation.
class ImActionSession {
  ImActionSession(this.app)
    : owner = app.im.userId,
      _generation = app.vault.generation,
      _epoch = app.im.sessionEpoch;

  final AppController app;
  final String owner;
  final int _generation, _epoch;

  void check({bool requireReady = true}) {
    if (owner.isEmpty ||
        owner != app.im.userId ||
        owner != app.vault.session?.userId ||
        _generation != app.vault.generation ||
        _epoch != app.im.sessionEpoch) {
      throw const ApiError('登录会话已改变，请重新打开页面后操作');
    }
    if (requireReady && !app.im.ready) {
      throw const ApiError('消息连接尚未就绪，请稍后重试');
    }
  }
}
