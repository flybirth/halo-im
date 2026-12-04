import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../app_controller.dart';
import '../calls/tencent_call_media.dart';
import '../calls/hybrid_call_media.dart';
import '../core/api_error.dart';
import '../core/business_api.dart';
import '../im/social_service.dart';
import '../meetings/meeting_controller.dart';
import '../meetings/meeting_entry.dart';
import '../meetings/meeting_float.dart';
import '../meetings/meeting_invitation.dart';
import '../theme.dart';
import 'meeting_agenda.dart';
import 'session_share_sheet.dart';
import 'session_invite_page.dart';
import 'shared.dart';
import 'native_media_view.dart';
import 'meeting_in_call_workspace.dart';
import 'social_pages.dart';

Future<void> enterMeeting(
  BuildContext context,
  AppController app, {
  required String code,
  String password = '',
}) async {
  if (app.calls.active || app.meetingActive) {
    throw const ApiError('请先结束当前通话或会议');
  }
  final info = objectMap(
    await app.api.get('/front/api/meeting/status', {'meeting_code': code}),
  );
  if (['ended', 'expired', 'cancelled'].contains(info['status'])) {
    throw const ApiError('会议已结束');
  }
  final actor = app.im.userId.isNotEmpty
      ? app.im.userId
      : (app.vault.session?.userId ?? '');
  final waiting = scheduledMeetingJoinBlock(info, userId: actor);
  if (waiting != null) throw ApiError(waiting);
  if (!context.mounted) return;
  await openPage(
    context,
    MeetingJoinPage(app: app, code: code, password: password),
  );
}

Future<void> startMeetingEntry(
  BuildContext context,
  AppController app, {
  required bool video,
  required Future<dynamic> Function() join,
}) =>
    MeetingEntryCoordinator(
      api: app.api,
      acquire: () {
        if (app.calls.active || app.meetingActive) return false;
        app.meetingActive = true;
        app.calls.stopMonitoring();
        return true;
      },
      release: () {
        app.meetingActive = false;
        if (app.authenticated) app.calls.startMonitoring();
      },
      isUsable: () => context.mounted && app.authenticated,
    ).enter(
      requestPermissions: () async {
        // The microphone and camera stay closed unless this join asked for
        // the camera. Opening either one later asks for that permission.
        if (!video) return;
        await requestCallPermissions(true, microphone: false);
      },
      join: join,
      open: (session) async {
        final media = HybridCallMedia(allowMeetingLivekit: true);
        final room = MeetingController(
          api: app.api,
          userId: app.im.userId,
          initial: session,
          media: media,
        );
        final float = MeetingFloat(room: room, media: media, video: video);
        float.pageBuilder = (_) {
          final resume = float.opened;
          float.opened = true;
          return MeetingRoomPage(
            app: app,
            room: room,
            media: media,
            video: video,
            resume: resume,
          );
        };
        float.present = () => presentMeeting(app);
        void endedWhileHidden() {
          if (room.ended && float.minimized) unawaited(presentMeeting(app));
        }

        room.addListener(endedWhileHidden);
        app.holdMeeting(float);
        try {
          if (app.navigatorKey.currentState == null) return;
          await presentMeeting(app);
          // done is a Completer. Awaiting it directly returns at once and the
          // cleanup below would leave the meeting as soon as it is minimized.
          if (!float.closed) await float.done.future;
        } finally {
          room.removeListener(endedWhileHidden);
          // Await native teardown before releasing the shared TRTC/media slot.
          try {
            await room.leave();
          } finally {
            room.dispose();
            media.dispose();
            float.close();
            app.clearMeeting(float);
          }
        }
      },
    );

/// iOS edge-swipe pops the current route. A meeting must not use that gesture:
/// the only exit is 离开. The float tap restores this same route.
class _MeetingPageRoute extends MaterialPageRoute<void> {
  _MeetingPageRoute({required super.builder});

  @override
  bool get popGestureEnabled => false;
}

Future<void> presentMeeting(AppController app) async {
  final float = app.meetingFloat;
  final nav = app.navigatorKey.currentState;
  final builder = float?.pageBuilder;
  if (float == null ||
      float.closed ||
      float.opening ||
      nav == null ||
      builder == null) {
    return;
  }
  float.opening = true;
  final generation = ++float.generation;
  final shrink = float.shrinkDone;
  if (shrink != null && !shrink.isCompleted) {
    // The minimized page is still animating out. Pushing now lets that pop
    // take the restored page with it, and the meeting then ends.
    await shrink.future;
  }
  if (float.closed || float.generation != generation || !nav.mounted) {
    if (!float.closed && float.generation == generation) float.opening = false;
    return;
  }
  final route = _MeetingPageRoute(builder: builder);
  final popped = nav.push<void>(route);
  // Keep the chip until this page is actually current. Clearing minimized
  // earlier makes any pop, including the one still in flight, end the meeting.
  WidgetsBinding.instance.addPostFrameCallback((_) {
    if (float.closed || float.generation != generation || !route.isCurrent) {
      return;
    }
    float.restore();
  });
  await popped.whenComplete(() {
    if (float.closed || float.generation != generation) return;
    float.opening = false;
    if (float.room.ended) {
      float.close();
      return;
    }
    // A pop that is not 离开 only returns to the float.
    if (!float.minimized) {
      float.beginShrink();
      float.minimize();
    }
  });
}

class MeetingCenterPage extends StatefulWidget {
  const MeetingCenterPage({super.key, required this.app, this.section = 0});
  final AppController app;
  final int section;
  @override
  State<MeetingCenterPage> createState() => _MeetingCenterPageState();
}

class _MeetingCenterPageState extends State<MeetingCenterPage> {
  int page = 1;
  int _revision = 0;
  Json _permissions = {};
  int get tab => widget.section;

  Future<void> _open(Widget page, DataPageState<Json> state) async {
    await openPage(context, page);
    if (mounted) await state.reload();
  }

  @override
  Widget build(BuildContext context) => DataPage<Json>(
    key: ValueKey('$tab:$page:$_revision'),
    title: tab == 0
        ? '会议中心'
        : tab == 1
        ? '参与记录'
        : '申请记录',
    showRefresh: false,
    actions: tab != 0
        ? const []
        : [
            IconButton(
              tooltip: '参与记录',
              onPressed: () => openPage(
                context,
                MeetingCenterPage(app: widget.app, section: 1),
              ),
              icon: const Icon(Icons.history_rounded),
            ),
            PopupMenuButton<String>(
              tooltip: '会议设置',
              icon: const Icon(Icons.more_horiz_rounded),
              onSelected: (value) async {
                if (value == 'applications') {
                  await openPage(
                    context,
                    MeetingCenterPage(app: widget.app, section: 2),
                  );
                } else {
                  await openPage(
                    context,
                    MeetingPermissionPage(
                      app: widget.app,
                      permissions: _permissions,
                    ),
                  );
                  if (mounted) setState(() => _revision++);
                }
              },
              itemBuilder: (_) => const [
                PopupMenuItem(value: 'permissions', child: Text('会议权限')),
                PopupMenuItem(value: 'applications', child: Text('申请记录')),
              ],
            ),
          ],
    load: () async {
      // Application history is independent of meeting creation permissions.
      // A config failure must not hide otherwise readable application records.
      if (tab == 2) {
        try {
          return {
            'config': <String, dynamic>{'permissions': <String, dynamic>{}},
            'list': await widget.app.api.get(
              '/front/api/meeting/permission/applications',
              {'page': page, 'page_size': 20},
            ),
          };
        } on ApiError catch (error) {
          if (_meetingServerFailure(error)) {
            throw const ApiError('申请记录暂时无法加载，请稍后重试');
          }
          rethrow;
        }
      }
      final values = await Future.wait([
        widget.app.api.get('/front/api/meeting/config'),
        widget.app.api.get(
          tab == 0
              ? '/front/api/meeting/my-rooms'
              : tab == 1
              ? '/front/api/meeting/records'
              : '/front/api/meeting/permission/applications',
          {'page': page, 'page_size': 20},
        ),
      ]);
      _permissions = objectMap(objectMap(values[0])['permissions']);
      return {'config': objectMap(values[0]), 'list': values[1]};
    },
    content: (context, data, state) {
      final permissions = objectMap(objectMap(data['config'])['permissions']);
      final list = data['list'];
      final rows =
          (list is List ? list : objectMap(list)['data'] ?? []) as List;
      final items = rows
          .whereType<Map>()
          .map((raw) => Map<String, dynamic>.from(raw))
          .toList();
      final current =
          items.where((item) => MeetingInvitation(item).canEnter).toList()
            ..sort((a, b) {
              final aa = a['status'] == 'active' ? 0 : 1;
              final bb = b['status'] == 'active' ? 0 : 1;
              if (aa != bb) return aa.compareTo(bb);
              final ad = parseMeetingDate(a['scheduled_start_at']);
              final bd = parseMeetingDate(b['scheduled_start_at']);
              return ad == null || bd == null ? 0 : ad.compareTo(bd);
            });
      final previous = items
          .where((item) => !MeetingInvitation(item).canEnter)
          .toList();
      return RefreshIndicator(
        onRefresh: state.reload,
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.fromLTRB(20, 16, 20, 24),
          children: [
            if (tab == 0) ...[
              MeetingQuickActions(
                onJoin: enabledValue(permissions['can_join'])
                    ? () => _open(MeetingJoinPage(app: widget.app), state)
                    : null,
                onCreate: enabledValue(permissions['can_start'])
                    ? () => _open(MeetingCreatePage(app: widget.app), state)
                    : null,
                onSchedule: enabledValue(permissions['can_schedule'])
                    ? () => _open(
                        MeetingCreatePage(app: widget.app, schedule: true),
                        state,
                      )
                    : null,
              ),
              if (!enabledValue(permissions['can_join']) ||
                  !enabledValue(permissions['can_start']) ||
                  !enabledValue(permissions['can_schedule']))
                Align(
                  alignment: Alignment.centerRight,
                  child: TextButton(
                    onPressed: () => _open(
                      MeetingPermissionPage(
                        app: widget.app,
                        permissions: permissions,
                      ),
                      state,
                    ),
                    child: const Text('申请会议权限'),
                  ),
                ),
              const SizedBox(height: 28),
              const Text(
                '我的会议',
                style: TextStyle(fontSize: 18, fontWeight: FontWeight.w600),
              ),
              const SizedBox(height: 16),
              if (current.isEmpty)
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 32),
                  child: Text(
                    '暂无待参加的会议',
                    textAlign: TextAlign.center,
                    style: TextStyle(color: LinkxTheme.muted),
                  ),
                ),
              for (final item in current)
                _card(context, item, state, permissions),
              if (previous.isNotEmpty) ...[
                const SizedBox(height: 12),
                ExpansionTile(
                  tilePadding: EdgeInsets.zero,
                  childrenPadding: const EdgeInsets.only(top: 8),
                  title: const Text(
                    '往期会议',
                    style: TextStyle(fontSize: 14, color: LinkxTheme.muted),
                  ),
                  children: [
                    for (final item in previous)
                      _card(context, item, state, permissions),
                  ],
                ),
              ],
            ] else if (tab == 1) ...[
              for (final item in items)
                _card(context, item, state, permissions),
              if (items.isEmpty)
                const SizedBox(height: 200, child: StateMessage('暂无参与记录')),
            ] else ...[
              for (final item in items)
                Card(
                  child: ListTile(
                    title: Text(switch (item['status']) {
                      'pending' => '审核中',
                      'approved' => '已通过',
                      'rejected' => '未通过',
                      _ => '申请已提交',
                    }),
                    subtitle: Text(
                      [
                            item['description'],
                            item['admin_remark'] ?? item['review_note'],
                            item['created_at'],
                          ]
                          .where(
                            (value) =>
                                value != null && value.toString().isNotEmpty,
                          )
                          .join('\n'),
                    ),
                  ),
                ),
              if (items.isEmpty)
                const SizedBox(height: 200, child: StateMessage('暂无申请记录')),
            ],
            if (page > 1 || rows.length >= 20)
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  TextButton(
                    onPressed: page > 1 ? () => setState(() => page--) : null,
                    child: const Text('上一页'),
                  ),
                  Text('$page'),
                  TextButton(
                    onPressed: rows.length >= 20
                        ? () => setState(() => page++)
                        : null,
                    child: const Text('下一页'),
                  ),
                ],
              ),
          ],
        ),
      );
    },
  );

  Widget _card(
    BuildContext context,
    Json item,
    DataPageState<Json> state,
    Json permissions,
  ) {
    final invitation = MeetingInvitation(item);
    final host = tab == 0 && item['status'] == 'scheduled';
    return MeetingAgendaCard(
      invitation: invitation,
      host: host,
      onCopyCode: invitation.valid
          ? () => copyWithFeedback(
              context,
              invitation.code,
              successMessage: '会议号已复制',
            )
          : null,
      onInvite: invitation.canEnter
          ? () => showMeetingInvitation(context, widget.app, item)
          : null,
      onEnter:
          !invitation.canEnter ||
              (host && !enabledValue(permissions['can_start']))
          ? null
          : () async {
              await runAction(context, () async {
                if (host) {
                  await openPage(
                    context,
                    MeetingJoinPage(
                      app: widget.app,
                      code: invitation.code,
                      hostMeetingId: invitation.id,
                      meetingTitle: invitation.title,
                    ),
                  );
                } else {
                  await enterMeeting(
                    context,
                    widget.app,
                    code: invitation.code,
                  );
                }
              });
              if (context.mounted) await state.reload();
            },
      onEdit: !host
          ? null
          : () => _open(
              MeetingCreatePage(
                app: widget.app,
                schedule: true,
                existing: item,
              ),
              state,
            ),
      onCancel: !host
          ? null
          : () async {
              if (await confirmAction(context, '取消预约', '确认取消本场预约会议？')) {
                if (!context.mounted) return;
                await state.mutate(
                  () => widget.app.api.post(
                    '/front/api/meeting/schedule/cancel',
                    {'meeting_id': invitation.id, 'id': invitation.id},
                  ),
                );
              }
            },
    );
  }
}

bool _meetingServerFailure(ApiError error) {
  final status = error.statusCode ?? error.code ?? 0;
  return status >= 500 && status < 600;
}

class MeetingPermissionPage extends StatefulWidget {
  const MeetingPermissionPage({
    super.key,
    required this.app,
    required this.permissions,
  });
  final AppController app;
  final Json permissions;
  @override
  State<MeetingPermissionPage> createState() => _MeetingPermissionPageState();
}

class _MeetingPermissionPageState extends State<MeetingPermissionPage> {
  static const _capabilities = {
    'start': ('发起会议', '随时发起一场即时会议', Icons.video_call_outlined),
    'join': ('加入会议', '通过会议号或邀请加入会议', Icons.login_rounded),
    'schedule': ('预约会议', '提前安排会议时间并分享邀请', Icons.event_outlined),
  };
  final selected = <String>{};
  final _description = TextEditingController();
  final _form = GlobalKey<FormState>();
  Json _permissions = {};
  Json? _pending;
  bool _loading = true, _submitting = false;
  String? _error, _submitError;
  late final int _generation;
  late final String? _userId;
  int _loadRevision = 0;

  bool get _allGranted => _capabilities.keys.every(_granted);
  bool _granted(String key) => enabledValue(_permissions['can_$key']);
  bool get _ownsSession =>
      mounted &&
      _userId != null &&
      widget.app.vault.generation == _generation &&
      widget.app.vault.session?.userId == _userId;

  @override
  void initState() {
    super.initState();
    _generation = widget.app.vault.generation;
    _userId = widget.app.vault.session?.userId;
    _load();
  }

  @override
  void dispose() {
    _description.dispose();
    super.dispose();
  }

  String _failure(Object error, String action) {
    if (error is ApiError && _meetingServerFailure(error)) {
      return '$action暂时不可用，请稍后重试';
    }
    return friendlyError(error);
  }

  Future<({Json permissions, Json? pending})> _snapshot() async {
    if (!_ownsSession) throw const ApiError('登录状态已变化，请重新打开页面');
    // The caller's snapshot may be stale. Never infer authorization from the
    // old disabled-checkbox display or optimistically grant selected powers.
    final config = objectMap(
      await widget.app.api.get('/front/api/meeting/config'),
    );
    if (!_ownsSession) throw const ApiError('登录状态已变化，请重新打开页面');
    final permissions = objectMap(config['permissions']);
    if (!_capabilities.keys.every(
      (key) => permissions.containsKey('can_$key'),
    )) {
      throw const ApiError('暂时无法确认会议权限，请重试');
    }
    if (_capabilities.keys.every(
      (key) => enabledValue(permissions['can_$key']),
    )) {
      return (permissions: permissions, pending: null);
    }
    final result = await widget.app.api.get(
      '/front/api/meeting/permission/applications',
      {'page': 1, 'page_size': 20},
    );
    final rows = result is List ? result : objectMap(result)['data'];
    if (rows is! List) {
      throw const ApiError('暂时无法确认申请状态，请重试');
    }
    // The existing server permits only one pending application and refuses
    // any later application until it is reviewed, so pending is on page one.
    final pending = rows.whereType<Map>().where(
      (row) => row['status'] == 'pending',
    );
    return (
      permissions: permissions,
      pending: pending.isEmpty ? null : objectMap(pending.first),
    );
  }

  Future<void> _load() async {
    if (_submitting) return;
    final revision = ++_loadRevision;
    setState(() {
      _loading = true;
      _error = null;
      _submitError = null;
    });
    try {
      final snapshot = await _snapshot();
      if (!_ownsSession || revision != _loadRevision) return;
      setState(() {
        _permissions = snapshot.permissions;
        _pending = snapshot.pending;
        selected.removeWhere(_granted);
        if (_pending != null) selected.clear();
      });
    } catch (error) {
      if (_ownsSession && revision == _loadRevision) {
        setState(() => _error = _failure(error, '会议权限服务'));
      }
    } finally {
      if (mounted && revision == _loadRevision) {
        setState(() => _loading = false);
      }
    }
  }

  Future<void> _submit() async {
    if (_loading ||
        _submitting ||
        !_ownsSession ||
        _pending != null ||
        selected.isEmpty ||
        !(_form.currentState?.validate() ?? false)) {
      return;
    }
    setState(() {
      _submitting = true;
      _submitError = null;
    });
    FocusScope.of(context).unfocus();
    try {
      // Refresh before the mutation: permissions or review state can change
      // while the description is being typed. POST is never auto-replayed.
      final snapshot = await _snapshot();
      if (!_ownsSession) return;
      setState(() {
        _permissions = snapshot.permissions;
        _pending = snapshot.pending;
        selected.removeWhere(_granted);
      });
      if (_pending != null || selected.isEmpty) return;
      final body = <String, dynamic>{
        for (final key in _capabilities.keys)
          'want_$key': selected.contains(key) ? 1 : 0,
        'description': _description.text.trim(),
      };
      final result = await widget.app.api.post(
        '/front/api/meeting/permission/apply',
        body,
      );
      if (!mounted || !_ownsSession) return;
      setState(() {
        // Submission is not approval. Keep every can_* value unchanged.
        _pending = {...body, ...objectMap(result), 'status': 'pending'};
        selected.clear();
        _description.clear();
      });
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('申请已提交，请等待审核')));
    } catch (error) {
      if (_ownsSession) {
        setState(() => _submitError = _failure(error, '申请服务'));
      }
    } finally {
      if (mounted) setState(() => _submitting = false);
    }
  }

  Future<void> _records() async {
    await openPage(context, MeetingCenterPage(app: widget.app, section: 2));
    if (mounted) await _load();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: const Text('会议权限'),
      actions: [
        IconButton(
          tooltip: '申请记录',
          onPressed: _submitting ? null : _records,
          icon: const Icon(Icons.history_rounded),
        ),
      ],
    ),
    body: _loading
        ? const Center(child: CircularProgressIndicator())
        : _error != null
        ? StateMessage(_error!, retry: _load)
        : RefreshIndicator(
            onRefresh: _load,
            child: Form(
              key: _form,
              child: ListView(
                physics: const AlwaysScrollableScrollPhysics(),
                padding: const EdgeInsets.all(20),
                children: [
                  _summary(),
                  const SizedBox(height: 24),
                  Material(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(20),
                    clipBehavior: Clip.antiAlias,
                    child: Column(
                      children: [
                        for (final entry in _capabilities.entries)
                          _capability(entry.key, entry.value),
                      ],
                    ),
                  ),
                  const SizedBox(height: 24),
                  if (!_allGranted && _pending == null) ...[
                    TextFormField(
                      controller: _description,
                      enabled: !_submitting,
                      minLines: 3,
                      maxLines: 5,
                      maxLength: 500,
                      decoration: const InputDecoration(
                        labelText: '申请说明',
                        hintText: '简单介绍会议的使用场景',
                        alignLabelWithHint: true,
                      ),
                      validator: (value) =>
                          (value ?? '').trim().isEmpty ? '请填写申请说明' : null,
                    ),
                    if (_submitError != null)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 16),
                        child: Text(
                          _submitError!,
                          style: TextStyle(
                            color: Theme.of(context).colorScheme.error,
                          ),
                        ),
                      ),
                    FilledButton(
                      onPressed: selected.isEmpty || _submitting
                          ? null
                          : _submit,
                      child: Text(_submitting ? '提交中…' : '提交申请'),
                    ),
                  ] else if (_allGranted)
                    FilledButton(
                      onPressed: () => Navigator.maybePop(context),
                      child: const Text('返回会议中心'),
                    )
                  else ...[
                    OutlinedButton(
                      onPressed: _records,
                      child: const Text('查看申请记录'),
                    ),
                    TextButton(onPressed: _load, child: const Text('刷新审核状态')),
                  ],
                ],
              ),
            ),
          ),
  );

  Widget _summary() {
    final approved = _allGranted;
    final pending = _pending != null;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(
          approved
              ? Icons.verified_rounded
              : pending
              ? Icons.schedule_rounded
              : Icons.meeting_room_outlined,
          color: approved ? const Color(0xFF168766) : LinkxTheme.blue,
          size: 36,
        ),
        const SizedBox(height: 16),
        Text(
          approved
              ? '会议功能已开通'
              : pending
              ? '申请审核中'
              : '开通会议功能',
          style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w600),
        ),
        const SizedBox(height: 8),
        Text(
          approved
              ? '你可以直接发起、加入或预约会议，无需再次申请。'
              : pending
              ? '申请已提交，无需重复操作。审核通过后即可使用对应功能，其他功能可在本次审核结束后申请。'
              : '选择需要开通的功能，填写使用说明后提交申请。',
          style: const TextStyle(color: LinkxTheme.muted, height: 1.6),
        ),
      ],
    );
  }

  Widget _capability(String key, (String, String, IconData) capability) {
    final granted = _granted(key);
    final pending = _pending != null && enabledValue(_pending!['want_$key']);
    final selectable = !granted && _pending == null;
    final status = granted
        ? '已开通'
        : pending
        ? '审核中'
        : '未开通';
    return ListTile(
      key: ValueKey('meeting-permission-$key'),
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
      leading: Icon(capability.$3, color: LinkxTheme.ink),
      title: Text(capability.$1),
      subtitle: Text(selectable ? capability.$2 : status),
      trailing: selectable
          ? Checkbox(
              value: selected.contains(key),
              onChanged: _submitting ? null : (value) => _select(key, value),
            )
          : Icon(
              granted
                  ? Icons.check_circle_rounded
                  : pending
                  ? Icons.schedule_rounded
                  : Icons.lock_outline_rounded,
              color: granted ? const Color(0xFF168766) : LinkxTheme.muted,
            ),
      onTap: selectable && !_submitting
          ? () => _select(key, !selected.contains(key))
          : null,
    );
  }

  void _select(String key, bool? value) => setState(() {
    if (value == true) {
      selected.add(key);
    } else {
      selected.remove(key);
    }
  });
}

/// Meeting passwords must not be rewritten by the IME the way a display name
/// is. Login uses the same rule. visiblePassword keeps Android from opening
/// the secure keyboard that drops composing text, while obscure still hides it.
Widget _meetingPasswordField({
  required TextEditingController controller,
  required bool enabled,
  required bool obscure,
  required String label,
  required VoidCallback onToggle,
}) => TextField(
  controller: controller,
  enabled: enabled,
  obscureText: obscure,
  autocorrect: false,
  enableSuggestions: false,
  enableIMEPersonalizedLearning: false,
  keyboardType: TextInputType.visiblePassword,
  textInputAction: TextInputAction.done,
  autofillHints: const [],
  maxLength: 64,
  maxLengthEnforcement: MaxLengthEnforcement.truncateAfterCompositionEnds,
  decoration: InputDecoration(
    labelText: label,
    counterText: '',
    suffixIcon: IconButton(
      tooltip: '显示或隐藏密码',
      onPressed: enabled ? onToggle : null,
      icon: Icon(
        obscure ? Icons.visibility_outlined : Icons.visibility_off_outlined,
      ),
    ),
  ),
);

class MeetingJoinPage extends StatefulWidget {
  const MeetingJoinPage({
    super.key,
    required this.app,
    this.code = '',
    this.password = '',
    this.hostMeetingId,
    this.meetingTitle,
  });
  final AppController app;
  final String code, password;
  final String? hostMeetingId, meetingTitle;
  @override
  State<MeetingJoinPage> createState() => _MeetingJoinPageState();
}

class _MeetingJoinPageState extends State<MeetingJoinPage> {
  late final code = TextEditingController(text: widget.code),
      password = TextEditingController(text: widget.password);
  late final name = TextEditingController(
    text: '${widget.app.vault.session?.profile['nickname'] ?? ''}',
  );
  bool video = false, busy = false, recognizedInvitation = false;
  bool hidePassword = true;
  @override
  void dispose() {
    code.dispose();
    password.dispose();
    name.dispose();
    super.dispose();
  }

  Future<void> join() async {
    if (busy) return;
    // Commit the IME before reading. A Chinese keyboard can still be composing
    // in this field, and the server then rejects that partial text as a wrong
    // meeting password.
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() => busy = true);
    await runAction(context, () async {
      if (widget.app.calls.active || widget.app.meetingActive) {
        throw const ApiError('请先结束当前通话或会议');
      }
      final value = parseMeetingCode(code.text);
      if (value == null) {
        throw const ApiError('请输入 6–9 位会议号，或粘贴完整会议邀请');
      }
      final fields = {
        'meeting_code': value,
        'password': password.text.trim(),
        'display_name': name.text.trim(),
      };
      await startMeetingEntry(
        context,
        widget.app,
        video: video,
        join: () => widget.hostMeetingId == null
            ? widget.app.api.post('/front/api/meeting/join', fields)
            : widget.app.api.post('/front/api/meeting/start', {
                'meeting_id': widget.hostMeetingId,
              }),
      );
    });
    if (mounted) setState(() => busy = false);
  }

  void _recognize(String value) {
    final parsed = parseMeetingCode(value);
    final invitation = value.contains('会议号') && parsed != null;
    final pastedPassword = parseMeetingPassword(value);
    if (invitation) {
      code.value = TextEditingValue(
        text: parsed,
        selection: TextSelection.collapsed(offset: parsed.length),
      );
    }
    if (pastedPassword != null && password.text.isEmpty) {
      password.text = pastedPassword;
    }
    setState(() => recognizedInvitation = invitation);
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: Colors.white,
    appBar: AppBar(title: Text(widget.hostMeetingId == null ? '加入会议' : '入会准备')),
    body: SafeArea(
      top: false,
      child: Column(
        children: [
          Expanded(
            child: ListView(
              padding: const EdgeInsets.fromLTRB(24, 24, 24, 12),
              children: [
                if (widget.meetingTitle != null) ...[
                  Text(
                    widget.meetingTitle!,
                    style: const TextStyle(
                      fontSize: 24,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 24),
                ],
                TextField(
                  controller: code,
                  keyboardType: TextInputType.multiline,
                  minLines: 1,
                  maxLines: 4,
                  inputFormatters: [LengthLimitingTextInputFormatter(4096)],
                  enabled: !busy,
                  readOnly: widget.hostMeetingId != null,
                  onChanged: _recognize,
                  style: const TextStyle(
                    fontSize: 24,
                    fontWeight: FontWeight.w600,
                  ),
                  decoration: InputDecoration(
                    labelText: '会议号',
                    hintText: '输入会议号',
                    helperText: recognizedInvitation ? '已识别会议号，请确认后加入' : null,
                    suffixIcon: widget.hostMeetingId != null
                        ? null
                        : TextButton(
                            onPressed: busy
                                ? null
                                : () => runAction(context, () async {
                                    final data = await Clipboard.getData(
                                      Clipboard.kTextPlain,
                                    );
                                    if (!mounted || busy) return;
                                    final value = data?.text ?? '';
                                    if (parseMeetingCode(value) == null) {
                                      throw const ApiError('剪贴板中没有可识别的会议号或邀请');
                                    }
                                    code.text = value;
                                    _recognize(value);
                                  }),
                            child: const Text('粘贴'),
                          ),
                  ),
                ),
                const SizedBox(height: 10),
                if (widget.hostMeetingId == null) ...[
                  const Text(
                    '也可以粘贴完整会议邀请',
                    style: TextStyle(fontSize: 13, color: LinkxTheme.muted),
                  ),
                  const SizedBox(height: 28),
                  TextField(
                    controller: name,
                    enabled: !busy,
                    maxLength: 80,
                    decoration: const InputDecoration(
                      labelText: '会议中显示名称',
                      counterText: '',
                    ),
                  ),
                  const SizedBox(height: 16),
                  _meetingPasswordField(
                    controller: password,
                    enabled: !busy,
                    obscure: hidePassword,
                    label: '会议密码（如有）',
                    onToggle: () =>
                        setState(() => hidePassword = !hidePassword),
                  ),
                ],
                const SizedBox(height: 28),
                const Divider(),
                SwitchListTile.adaptive(
                  contentPadding: EdgeInsets.zero,
                  value: video,
                  onChanged: busy
                      ? null
                      : (value) => setState(() => video = value),
                  title: const Text('入会时开启摄像头'),
                  subtitle: const Text(
                    '默认关闭，进入后自己打开',
                    style: TextStyle(fontSize: 13),
                  ),
                ),
                const SizedBox(height: 8),
                const Text(
                  '麦克风也默认关闭，进入后自己打开',
                  style: TextStyle(fontSize: 13, color: LinkxTheme.muted),
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(24, 12, 24, 20),
            child: SizedBox(
              width: double.infinity,
              child: FilledButton(
                onPressed: busy ? null : join,
                child: Text(
                  busy
                      ? '正在连接…'
                      : widget.hostMeetingId != null
                      ? '开始会议'
                      : '加入会议',
                ),
              ),
            ),
          ),
        ],
      ),
    ),
  );
}

class MeetingCreatePage extends StatefulWidget {
  const MeetingCreatePage({
    super.key,
    required this.app,
    this.schedule = false,
    this.existing,
  });
  final AppController app;
  final bool schedule;
  final Json? existing;
  @override
  State<MeetingCreatePage> createState() => _MeetingCreatePageState();
}

class _MeetingCreatePageState extends State<MeetingCreatePage> {
  late final title = TextEditingController(
    text: '${widget.existing?['title'] ?? ''}',
  );
  final password = TextEditingController();
  late DateTime start =
      parseMeetingDate(widget.existing?['scheduled_start_at'])?.toLocal() ??
      DateTime.now().add(const Duration(hours: 1));
  bool busy = false, video = false, hidePassword = true;
  Json? saved;
  @override
  void dispose() {
    title.dispose();
    password.dispose();
    super.dispose();
  }

  Future<void> submit() async {
    if (busy) return;
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() => busy = true);
    await runAction(context, () async {
      if (widget.app.calls.active || widget.app.meetingActive) {
        throw const ApiError('请先结束当前通话或会议');
      }
      if (title.text.trim().isEmpty) {
        throw const ApiError('请输入会议主题');
      }
      if (widget.schedule && !start.isAfter(DateTime.now())) {
        throw const ApiError('预约时间须晚于当前时间');
      }
      final route = widget.existing != null
          ? '/front/api/meeting/schedule/update'
          : widget.schedule
          ? '/front/api/meeting/schedule'
          : '/front/api/meeting/create';
      final fields = <String, dynamic>{
        'title': title.text.trim(),
        'meeting_type': 'video',
        if (widget.existing == null) 'password': password.text.trim(),
        if (widget.schedule)
          'scheduled_start_at': start.toUtc().toIso8601String(),
        if (widget.existing?['max_participants'] != null)
          'max_participants': widget.existing!['max_participants'],
        if (meetingDuration(widget.existing) != null)
          'duration_minutes': meetingDuration(widget.existing),
        if (widget.existing != null)
          'meeting_id':
              widget.existing!['meeting_id'] ?? widget.existing!['id'],
      };
      if (widget.schedule) {
        final response = objectMap(await widget.app.api.post(route, fields));
        if (mounted) setState(() => saved = response);
      } else {
        await startMeetingEntry(
          context,
          widget.app,
          video: video,
          join: () => widget.app.api.post(route, fields),
        );
        if (mounted) Navigator.pop(context);
      }
    });
    if (mounted) setState(() => busy = false);
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: Colors.white,
    appBar: AppBar(
      title: Text(
        saved != null
            ? (widget.existing == null ? '预约成功' : '预约已更新')
            : widget.schedule
            ? '预约会议'
            : '发起会议',
      ),
    ),
    body: saved != null
        ? _savedDetails(context, saved!)
        : ListView(
            padding: const EdgeInsets.all(24),
            children: [
              const SizedBox(height: 8),
              TextField(
                controller: title,
                enabled: !busy,
                maxLength: 120,
                decoration: const InputDecoration(
                  labelText: '会议主题',
                  hintText: '这次会议聊什么？',
                  counterText: '',
                ),
              ),
              const SizedBox(height: 24),
              if (widget.existing == null) ...[
                _meetingPasswordField(
                  controller: password,
                  enabled: !busy,
                  obscure: hidePassword,
                  label: '会议密码（可选）',
                  onToggle: () => setState(() => hidePassword = !hidePassword),
                ),
                const SizedBox(height: 24),
              ],
              if (widget.schedule)
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('开始时间（本地时间）'),
                  subtitle: Text(
                    '${start.year}-${start.month.toString().padLeft(2, '0')}-'
                    '${start.day.toString().padLeft(2, '0')} '
                    '${TimeOfDay.fromDateTime(start).format(context)}',
                  ),
                  trailing: const Icon(Icons.calendar_month),
                  onTap: busy
                      ? null
                      : () async {
                          final date = await showDatePicker(
                            context: context,
                            initialDate: start.isBefore(DateTime.now())
                                ? DateTime.now()
                                : start,
                            firstDate: DateTime.now(),
                            lastDate: DateTime.now().add(
                              const Duration(days: 365),
                            ),
                          );
                          if (!context.mounted || date == null) return;
                          final time = await showTimePicker(
                            context: context,
                            initialTime: TimeOfDay.fromDateTime(start),
                          );
                          if (mounted && time != null) {
                            setState(
                              () => start = DateTime(
                                date.year,
                                date.month,
                                date.day,
                                time.hour,
                                time.minute,
                              ),
                            );
                          }
                        },
                ),
              if (!widget.schedule)
                SwitchListTile.adaptive(
                  contentPadding: EdgeInsets.zero,
                  value: video,
                  onChanged: busy
                      ? null
                      : (value) => setState(() => video = value),
                  title: const Text('入会时开启摄像头'),
                ),
              const SizedBox(height: 32),
              FilledButton(
                onPressed: busy ? null : submit,
                child: Text(
                  busy
                      ? '处理中…'
                      : widget.schedule
                      ? '保存预约'
                      : '开启会议',
                ),
              ),
            ],
          ),
  );

  Widget _savedDetails(BuildContext context, Json result) {
    final invitation = MeetingInvitation(result);
    return ListView(
      padding: const EdgeInsets.all(24),
      children: [
        const SizedBox(height: 12),
        const Row(
          children: [
            Icon(
              Icons.check_circle_outline_rounded,
              color: Color(0xff14835b),
              size: 22,
            ),
            SizedBox(width: 8),
            Text('预约已保存', style: TextStyle(color: Color(0xff14835b))),
          ],
        ),
        const SizedBox(height: 24),
        MeetingAgendaCard(
          invitation: invitation,
          host: true,
          onCopyCode: invitation.valid
              ? () => copyWithFeedback(
                  context,
                  invitation.code,
                  successMessage: '会议号已复制',
                )
              : null,
          onInvite: invitation.canEnter
              ? () => showMeetingInvitation(context, widget.app, result)
              : null,
          onEnter: !invitation.canEnter
              ? null
              : () => openPage(
                  context,
                  MeetingJoinPage(
                    app: widget.app,
                    code: invitation.code,
                    password: password.text.trim(),
                    hostMeetingId: invitation.id.isEmpty ? null : invitation.id,
                    meetingTitle: invitation.title,
                  ),
                ),
        ),
        const SizedBox(height: 8),
        Text(
          invitation.valid ? '邀请可直接发送，无需先进入会议。' : '预约已保存，请返回会议中心刷新后查看完整会议信息。',
          style: const TextStyle(fontSize: 13, color: LinkxTheme.muted),
        ),
        const SizedBox(height: 24),
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('返回会议中心'),
        ),
      ],
    );
  }
}

Future<void> showMeetingInvitation(
  BuildContext context,
  AppController app,
  Json session,
) => runAction(context, () async {
  final invitation = MeetingInvitation(session);
  if (!invitation.canEnter) throw const ApiError('该会议暂不可邀请，请刷新后重试');
  final generation = app.vault.generation;
  final userId = app.vault.session?.userId;
  void checkSession() {
    if (!app.authenticated ||
        generation != app.vault.generation ||
        userId != app.vault.session?.userId) {
      throw const ApiError('登录状态已变化，请重新打开会议邀请');
    }
  }

  checkSession();
  await showSessionShareSheet(
    context: context,
    title: invitation.title,
    detail: [
      invitation.timeLabel,
      '会议号 ${invitation.code}',
    ].where((value) => value.isNotEmpty).join('\n'),
    onCopy: () async {
      checkSession();
      await copyWithFeedback(
        context,
        invitation.text,
        successMessage: '会议信息已复制，可粘贴分享',
      );
    },
    onInvite: () async {
      checkSession();
      await shareMeeting(context, app, session);
    },
  );
});

Future<void> shareMeeting(
  BuildContext context,
  AppController app,
  Json session,
) => runAction(context, () async {
  final invitation = MeetingInvitation(session);
  if (!invitation.canEnter) throw const ApiError('该会议暂不可邀请，请返回会议中心刷新');
  if (!app.authenticated || !app.im.ready) {
    throw const ApiError('消息连接尚未就绪，请稍后重试');
  }
  final generation = app.vault.generation;
  final userId = app.vault.session?.userId;
  final message = await app.im.sdk.messageManager.createCustomMessage(
    data: jsonEncode(invitation.payload),
    extension: 'linkx.meeting.invite.v1',
    description: invitation.text,
  );
  if (context.mounted &&
      app.authenticated &&
      generation == app.vault.generation &&
      userId == app.vault.session?.userId) {
    await openPage(
      context,
      SessionInvitePage(
        app: app,
        message: message,
        invitationTitle: invitation.title,
      ),
    );
  }
});

class MeetingRoomPage extends StatefulWidget {
  const MeetingRoomPage({
    super.key,
    required this.app,
    required this.room,
    required this.media,
    required this.video,
    this.resume = false,
  });
  final AppController app;
  final MeetingController room;
  final HybridCallMedia media;
  final bool video;
  final bool resume;
  @override
  State<MeetingRoomPage> createState() => _MeetingRoomPageState();
}

class _MeetingRoomPageState extends State<MeetingRoomPage> {
  HybridCallMedia get media => widget.media;
  MeetingController get room => widget.room;
  final _workspace = GlobalKey<MeetingInCallWorkspaceState>();
  bool leaving = false, _leavePrompt = false, _hideNativeVideo = false;
  bool _collapsing = false;
  String? fullscreenScreen;
  final _screenViews = <String, GlobalKey>{};
  @override
  void initState() {
    super.initState();
    room.addListener(_screenChanged);
    // Coming back from the in-app window must not tear the room down and
    // open it again. That second start publishes silence.
    if (!widget.resume) unawaited(room.connect(video: widget.video));
  }

  void _collapse() {
    if (_collapsing || leaving || _leavePrompt) return;
    final float = widget.app.meetingFloat;
    if (float == null || float.closed || !identical(float.room, room)) {
      unawaited(leave());
      return;
    }
    final route = ModalRoute.of(context);
    setState(() => _collapsing = true);
    float.minimize();
    float.beginShrink();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) {
        float.finishShrink();
        return;
      }
      // Pop this page only. Navigator.pop would remove whatever is now on
      // top, including a meeting the user just restored from the float.
      if (route != null && route.isCurrent) {
        Navigator.of(context).pop();
        return;
      }
      if (route != null && route.isActive) {
        Navigator.of(context).removeRoute(route);
        return;
      }
      float.finishShrink();
    });
  }

  @override
  void dispose() {
    room.removeListener(_screenChanged);
    if (fullscreenScreen != null) {
      unawaited(SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge));
    }
    final float = widget.app.meetingFloat;
    if (float != null && identical(float.room, room)) {
      // The shrink tap waits until this page is gone, including a pop that
      // iOS delivered after the meeting was restored.
      float.finishShrink();
    }
    super.dispose();
  }

  void _screenChanged() {
    if (fullscreenScreen != null &&
        (room.ended || !room.screens.contains(fullscreenScreen))) {
      _setFullscreen(null);
    }
  }

  void _setFullscreen(String? userId) {
    if (!mounted) return;
    setState(() => fullscreenScreen = userId);
    unawaited(
      SystemChrome.setEnabledSystemUIMode(
        userId == null ? SystemUiMode.edgeToEdge : SystemUiMode.immersiveSticky,
      ),
    );
  }

  Widget _screen(String userId) => NativeMediaView(
    // Reparent the same native view; a second renderer would steal the SDK's
    // binding and cause a black inline screen after returning from fullscreen.
    key: _screenViews.putIfAbsent(userId, () => GlobalKey()),
    media: media,
    userId: userId,
    screen: true,
  );

  /// iOS draws the screen-share view above Flutter dialogs. Take it out of
  /// the tree before the dialog opens, and put it back when the dialog closes.
  Future<T?> _overVideo<T>(Future<T?> Function() show) async {
    final owner = !_hideNativeVideo;
    if (owner) {
      setState(() => _hideNativeVideo = true);
      await WidgetsBinding.instance.endOfFrame;
    }
    if (!mounted) return null;
    try {
      return await show();
    } finally {
      if (owner && mounted) setState(() => _hideNativeVideo = false);
    }
  }

  Widget _nativeVideo(Widget video) =>
      _hideNativeVideo ? const ColoredBox(color: Color(0xFF10151D)) : video;

  Future<void> leave() async {
    if (leaving || _leavePrompt) return;
    if (!room.ended) {
      _leavePrompt = true;
      try {
        if (await _overVideo(
              () => confirmAction(
                context,
                '离开会议',
                room.host ? '离开只退出自己。结束全员会议请使用主持人菜单。' : '确认离开本场会议？',
              ),
            ) !=
            true) {
          return;
        }
      } finally {
        _leavePrompt = false;
      }
    }
    if (!mounted) return;
    setState(() => leaving = true);
    await runAction(context, () async {
      await room.leave();
      if (mounted) Navigator.pop(context);
    });
    if (mounted) setState(() => leaving = false);
  }

  Future<void> _toggleSharing() async {
    if (room.sharing) {
      await room.stopSharing();
      return;
    }
    if (await _overVideo(
          () => confirmAction(context, '共享屏幕', '确认后将申请系统录屏授权。请关闭敏感内容，随时可停止共享。'),
        ) ==
        true) {
      await room.startSharing();
    }
  }

  void _showMembers() {
    FocusManager.instance.primaryFocus?.unfocus();
    unawaited(
      showModalBottomSheet<void>(
        context: context,
        showDragHandle: true,
        isScrollControlled: true,
        useSafeArea: true,
        builder: (context) => FractionallySizedBox(
          heightFactor: .65,
          child: ListenableBuilder(
            listenable: room,
            builder: (context, _) => Column(
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 0, 8, 8),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          '参会成员（${room.participants.length}）',
                          style: Theme.of(context).textTheme.titleMedium,
                        ),
                      ),
                      IconButton(
                        tooltip: '关闭成员列表',
                        onPressed: () => Navigator.pop(context),
                        icon: const Icon(Icons.close),
                      ),
                    ],
                  ),
                ),
                Expanded(
                  child: ListView(
                    children: [
                      for (final member in room.participants)
                        ListTile(
                          leading: UserAvatar(
                            name: '${member['nickname'] ?? '成员'}',
                            radius: 20,
                          ),
                          title: Text('${member['nickname'] ?? '成员'}'),
                          subtitle: Text(
                            member['role'] == 'host' ? '主持人' : '参会人',
                          ),
                          trailing:
                              room.host && member['user_id'] != room.userId
                              ? IconButton(
                                  tooltip: '移出会议',
                                  icon: const Icon(
                                    Icons.person_remove_outlined,
                                  ),
                                  onPressed: () => runAction(context, () async {
                                    if (await _overVideo(
                                          () => confirmAction(
                                            context,
                                            '移出会议',
                                            '确认移出这位成员？',
                                          ),
                                        ) ==
                                        true) {
                                      await room.manage('kick', {
                                        'user_id': member['user_id'],
                                      });
                                    }
                                  }),
                                )
                              : null,
                        ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _controls(bool discussionOpen, int unread, VoidCallback toggle) =>
      Material(
        color: const Color(0xFF141A22),
        child: SafeArea(
          top: false,
          child: Row(
            children: [
              MeetingControlButton(
                label: room.muted ? '取消静音' : '静音',
                icon: room.muted ? Icons.mic_off : Icons.mic,
                selected: room.muted,
                onPressed: !room.connected
                    ? null
                    : () => runAction(context, () async {
                        if (room.muted) await requestCallPermissions(false);
                        room.toggleMute();
                      }),
              ),
              MeetingControlButton(
                label: room.camera ? '关闭视频' : '开启视频',
                icon: room.camera ? Icons.videocam : Icons.videocam_off,
                onPressed: !room.connected
                    ? null
                    : () => runAction(context, () async {
                        if (!room.camera) {
                          await requestCallPermissions(true, microphone: false);
                        }
                        room.toggleCamera();
                      }),
              ),
              MeetingControlButton(
                label: '讨论',
                icon: Icons.chat_bubble_outline,
                unread: unread,
                selected: discussionOpen,
                onPressed: toggle,
              ),
              MeetingControlButton(
                label: '成员',
                icon: Icons.people_outline,
                onPressed: _showMembers,
              ),
              MeetingControlButton(
                label: '离开',
                icon: Icons.call_end,
                destructive: true,
                onPressed: leaving ? null : leave,
              ),
            ],
          ),
        ),
      );

  Widget _micMark(bool open) => Icon(
    open ? Icons.mic : Icons.mic_off,
    size: 14,
    color: open ? const Color(0xFF3DDC97) : const Color(0xFFFF8A80),
    semanticLabel: open ? '开麦' : '静音',
  );

  Widget _stage() => ColoredBox(
    key: const ValueKey('meeting-video-stage'),
    color: const Color(0xFF10151D),
    child: SingleChildScrollView(
      padding: const EdgeInsets.all(6),
      child: Column(
        children: [
          if (room.sharing)
            const ListTile(
              leading: Icon(Icons.screen_share, color: Colors.white),
              title: Text('正在共享屏幕', style: TextStyle(color: Colors.white)),
              subtitle: Text(
                '切换到其他应用展示内容，注意保护隐私',
                style: TextStyle(color: Colors.white70),
              ),
            ),
          for (final id in room.screens)
            AspectRatio(
              aspectRatio: 16 / 9,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  if (fullscreenScreen != id) _nativeVideo(_screen(id)),
                  Positioned(
                    right: 8,
                    bottom: 8,
                    child: IconButton.filledTonal(
                      tooltip: '全屏观看投屏',
                      onPressed: () => _setFullscreen(id),
                      icon: const Icon(Icons.fullscreen),
                    ),
                  ),
                ],
              ),
            ),
          LayoutBuilder(
            builder: (context, constraints) => GridView.count(
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              crossAxisCount: constraints.maxWidth > 700 ? 3 : 2,
              childAspectRatio: 1.05,
              children: [
                for (final member in room.participants)
                  Padding(
                    key: ValueKey('participant:${member['user_id']}'),
                    padding: const EdgeInsets.all(5),
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(6),
                      child: ColoredBox(
                        color: const Color(0xFF222A35),
                        child: Stack(
                          fit: StackFit.expand,
                          children: [
                            if (_hideNativeVideo)
                              const ColoredBox(color: Color(0xFF10151D))
                            else if (member['user_id'] == room.userId
                                ? room.camera
                                : room.videos.contains(member['user_id']))
                              NativeMediaView(
                                key: ValueKey('camera:${member['user_id']}'),
                                media: media,
                                userId: member['user_id'] == room.userId
                                    ? ''
                                    : '${member['user_id']}',
                              )
                            else
                              Center(
                                child: UserAvatar(
                                  name: '${member['nickname'] ?? '成员'}',
                                  url: widget.app.api.origins.mediaUrl(
                                    '${member['avatar'] ?? ''}',
                                  ),
                                  radius: 28,
                                ),
                              ),
                            Positioned(
                              left: 8,
                              right: 8,
                              bottom: 8,
                              child: Align(
                                alignment: Alignment.centerLeft,
                                child: DecoratedBox(
                                  decoration: BoxDecoration(
                                    color: const Color(0xB3000000),
                                    borderRadius: BorderRadius.circular(6),
                                  ),
                                  child: Padding(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 8,
                                      vertical: 4,
                                    ),
                                    child: Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        Flexible(
                                          fit: FlexFit.loose,
                                          child: Text(
                                            '${member['nickname'] ?? '成员'}${member['role'] == 'host' ? ' · 主持人' : ''}',
                                            style: const TextStyle(
                                              color: Colors.white,
                                              fontSize: 12,
                                            ),
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                          ),
                                        ),
                                        const SizedBox(width: 4),
                                        _micMark(
                                          room.micOpen('${member['user_id']}'),
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
          if (room.participants.isEmpty)
            const SizedBox(
              height: 180,
              child: Center(
                child: Text('正在连接会议…', style: TextStyle(color: Colors.white70)),
              ),
            ),
        ],
      ),
    ),
  );

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: room,
    builder: (context, _) => PopScope(
      canPop:
          fullscreenScreen == null && (room.ended || leaving || _collapsing),
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) {
          if (fullscreenScreen != null) {
            _setFullscreen(null);
          } else if (_workspace.currentState?.closeDiscussion() != true) {
            if (room.ended) {
              leave();
            } else {
              _collapse();
            }
          }
        }
      },
      child: Scaffold(
        backgroundColor: const Color(0xFF10151D),
        appBar: fullscreenScreen != null
            ? null
            : AppBar(
                backgroundColor: const Color(0xFF141A22),
                foregroundColor: Colors.white,
                surfaceTintColor: Colors.transparent,
                systemOverlayStyle: SystemUiOverlayStyle.light,
                elevation: 0,
                scrolledUnderElevation: 0,
                title: Text(
                  '${room.snapshot['title'] ?? 'Halo 会议'}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.titleLarge
                      ?.copyWith(color: Colors.white),
                ),
                actions: [
                  IconButton(
                    tooltip: '收起会议',
                    onPressed: room.ended ? null : _collapse,
                    icon: const Icon(Icons.picture_in_picture_alt),
                  ),
                  IconButton(
                    tooltip: '邀请',
                    onPressed: room.ended
                        ? null
                        : () => showMeetingInvitation(
                            context,
                            widget.app,
                            room.snapshot,
                          ),
                    icon: const Icon(Icons.person_add_alt),
                  ),
                  PopupMenuButton<String>(
                    onSelected: (value) {
                      if (value == 'collapse') {
                        _collapse();
                        return;
                      }
                      unawaited(
                        runAction(context, () async {
                          if (value == 'share-screen') {
                            await _toggleSharing();
                            return;
                          }
                          if (value == 'switch-camera') {
                            media.switchCamera();
                            return;
                          }
                          if (value == 'speaker') {
                            room.toggleSpeaker();
                            return;
                          }
                          if (value == 'rename') {
                            final current = room.participants
                                .where(
                                  (member) => member['user_id'] == room.userId,
                                )
                                .map(
                                  (member) =>
                                      '${member['nickname'] ?? ''}'.trim(),
                                )
                                .firstWhere(
                                  (name) => name.isNotEmpty,
                                  orElse: () => '',
                                );
                            final name = await _overVideo(
                              () => promptText(
                                context,
                                '修改会议内名称',
                                initial: current,
                                maxLength: 80,
                              ),
                            );
                            if (name != null) {
                              await room.manage('rename', {
                                'display_name': name,
                              });
                              if (context.mounted) {
                                ScaffoldMessenger.of(context).showSnackBar(
                                  const SnackBar(content: Text('会议备注已更新')),
                                );
                              }
                            }
                            return;
                          }
                          if (value == 'mute-all') {
                            if (await _overVideo(
                                  () => confirmAction(
                                    context,
                                    '全员静音',
                                    '将其他参会人的麦克风静音？',
                                  ),
                                ) ==
                                true) {
                              await room.manage('mute-all', {'muted': true});
                            }
                            return;
                          }
                          if (value == 'force-stop') {
                            if (await _overVideo(
                                  () => confirmAction(
                                    context,
                                    '停止投屏',
                                    '确认停止当前共享屏幕？',
                                  ),
                                ) ==
                                true) {
                              await room.manage('force-stop');
                            }
                            return;
                          }
                          if (value == 'end') {
                            if (await _overVideo(
                                  () => confirmAction(
                                    context,
                                    '结束会议',
                                    '所有成员都将退出，确认结束？',
                                  ),
                                ) ==
                                true) {
                              await room.manage('end');
                            }
                          }
                        }),
                      );
                    },
                    itemBuilder: (_) => [
                      const PopupMenuItem(
                        value: 'collapse',
                        child: Text('收起会议'),
                      ),
                      PopupMenuItem(
                        value: 'share-screen',
                        enabled: room.connected && !room.screenChanging,
                        child: Text(room.sharing ? '停止共享屏幕' : '共享屏幕'),
                      ),
                      PopupMenuItem(
                        value: 'switch-camera',
                        enabled: room.connected && room.camera,
                        child: const Text('切换摄像头'),
                      ),
                      PopupMenuItem(
                        value: 'speaker',
                        enabled: room.connected,
                        child: Text(room.speaker ? '切换到听筒' : '切换到扬声器'),
                      ),
                      const PopupMenuItem(value: 'rename', child: Text('会议备注')),
                      if (room.host) ...[
                        const PopupMenuItem(
                          value: 'mute-all',
                          child: Text('全员静音'),
                        ),
                        const PopupMenuItem(
                          value: 'force-stop',
                          child: Text('停止当前投屏'),
                        ),
                        const PopupMenuItem(value: 'end', child: Text('结束会议')),
                      ],
                    ],
                  ),
                ],
              ),
        body: Stack(
          children: [
            Positioned.fill(
              child: Column(
                children: [
                  if (room.error.isNotEmpty)
                    MaterialBanner(
                      content: Text(room.error),
                      actions: [
                        TextButton(
                          onPressed: room.ended
                              ? leave
                              : () => room.connect(video: room.camera),
                          child: Text(room.ended ? '返回' : '重新连接'),
                        ),
                      ],
                    ),
                  if (MediaQuery.viewInsetsOf(context).bottom == 0)
                    SizedBox(
                      height: 44,
                      child: Padding(
                        padding: const EdgeInsets.only(left: 16, right: 4),
                        child: Row(
                          children: [
                            Expanded(
                              child: Text(
                                '会议号 ${room.code} · ${room.participants.length} 人',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontSize: 12,
                                  color: Color(0xFFB8C0CC),
                                ),
                              ),
                            ),
                            IconButton(
                              tooltip: '复制会议号',
                              onPressed: () => copyWithFeedback(
                                context,
                                room.code,
                                successMessage: '会议号已复制',
                              ),
                              icon: const Icon(
                                Icons.copy,
                                size: 17,
                                color: Color(0xFFB8C0CC),
                              ),
                              constraints: const BoxConstraints(
                                minWidth: 44,
                                minHeight: 44,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  Expanded(
                    child: MeetingInCallWorkspace(
                      key: _workspace,
                      stage: _stage(),
                      messages: room.discussion.values.toList(),
                      userId: room.userId,
                      ended: room.ended,
                      syncError: room.discussionError,
                      onSend: room.send,
                      controls: _controls,
                    ),
                  ),
                ],
              ),
            ),
            if (fullscreenScreen case final String userId)
              Positioned.fill(
                child: ColoredBox(
                  color: Colors.black,
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      _screen(userId),
                      Positioned(
                        top: 12,
                        right: 12,
                        child: SafeArea(
                          child: IconButton.filledTonal(
                            tooltip: '退出全屏',
                            onPressed: () => _setFullscreen(null),
                            icon: const Icon(Icons.fullscreen_exit),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
          ],
        ),
      ),
    ),
  );
}
