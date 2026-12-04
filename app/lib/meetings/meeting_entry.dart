import '../core/api_error.dart';
import '../core/business_api.dart';
import '../im/social_service.dart';

/// Reserves the shared media slot before permission dialogs or join requests.
/// The caller keeps the reservation until the room's native cleanup completes.
class MeetingEntryCoordinator {
  MeetingEntryCoordinator({
    required this.api,
    required this.acquire,
    required this.release,
    required this.isUsable,
  });

  final BusinessApi api;
  final bool Function() acquire;
  final void Function() release;
  final bool Function() isUsable;

  Future<void> enter({
    required Future<void> Function() requestPermissions,
    required Future<dynamic> Function() join,
    required Future<void> Function(Json session) open,
  }) async {
    if (!acquire()) throw const ApiError('请先结束当前通话或会议');
    final generation = api.vault.generation;
    Json? joined;
    var transferred = false;
    bool current() => generation == api.vault.generation && isUsable();
    try {
      if (!current()) return;
      await requestPermissions();
      if (!current()) return;
      joined = objectMap(await join());
      if ('${joined['meeting_id'] ?? joined['id'] ?? ''}'.isEmpty) {
        throw const ApiError('会议响应缺少房间信息');
      }
      if (!current()) return;
      // The room callback owns cleanup even when navigation/media setup fails.
      transferred = true;
      await open(joined);
    } finally {
      try {
        if (!transferred &&
            joined != null &&
            generation == api.vault.generation) {
          final id = '${joined['meeting_id'] ?? joined['id'] ?? ''}';
          if (id.isNotEmpty) {
            await api.post('/front/api/meeting/leave', {'meeting_id': id});
          }
        }
      } finally {
        release();
      }
    }
  }
}

/// Existing schedule records use these response keys, while update requests
/// still take duration_minutes. Do not silently reset a custom duration.
Object? meetingDuration(Json? existing) =>
    existing?['effective_duration_minutes'] ??
    existing?['scheduled_duration_minutes'] ??
    existing?['duration_minutes'];
