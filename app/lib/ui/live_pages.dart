import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:tencent_rtc_sdk/trtc_cloud_video_view.dart';

import '../app_controller.dart';
import '../core/api_error.dart';
import '../core/screen_awake.dart';
import '../core/business_api.dart';
import '../core/system_realtime.dart';
import '../live/live_cohost.dart';
import '../live/live_controller.dart';
import '../live/live_float.dart';
import '../live/live_watch_playback.dart';
import '../live/webrtc_live_playback.dart';
import '../meetings/meeting_invitation.dart' show parseMeetingDate;
import '../theme.dart';
import 'session_invite_page.dart';
import 'session_share_sheet.dart';
import 'social_pages.dart';
import 'shared.dart';

class LiveCenterPage extends StatefulWidget {
  const LiveCenterPage({super.key, required this.app});
  final AppController app;
  @override
  State<LiveCenterPage> createState() => _LiveCenterPageState();
}

class _LiveCenterData {
  const _LiveCenterData({
    required this.lives,
    required this.upcoming,
    required this.started,
  });
  final List<Json> lives;
  final List<Json> upcoming;
  final List<Json> started;
}

class _LiveCenterPageState extends State<LiveCenterPage> {
  final _seenNotices = <String>{};

  List<Json> _rows(dynamic value) {
    if (value is! List) return const [];
    return value
        .whereType<Map>()
        .map((row) => Map<String, dynamic>.from(row))
        .toList();
  }

  Future<void> enter(String id, DataPageState<_LiveCenterData> state) async {
    if (!RegExp(r'^[A-Za-z0-9_.:-]{1,160}$').hasMatch(id.trim())) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('请输入有效直播 ID')));
      return;
    }
    await openPage(
      context,
      LiveWatchPage(app: widget.app, streamId: id.trim()),
    );
    if (mounted && state.mounted) await state.reload();
  }

  Future<void> _enterById(DataPageState<_LiveCenterData> state) async {
    final id = await promptText(context, '通过直播 ID 观看', maxLength: 160);
    if (id != null && mounted) await enter(id, state);
  }

  void _guidance() => showDialog<void>(
    context: context,
    builder: (context) => AlertDialog(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      title: const Text('观看说明'),
      content: const Text('在这里观看直播、参与聊天和连麦。如需开播或共享屏幕，请使用电脑版。'),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('知道了'),
        ),
      ],
    ),
  );

  String _started(Json item) {
    final date = parseMeetingDate(item['started_at']);
    if (date == null) return '观看直播 · 参与聊天';
    final local = date.toLocal();
    return '${local.hour.toString().padLeft(2, '0')}:${local.minute.toString().padLeft(2, '0')} 开始';
  }

  String _hostLabel(Json item) {
    final name = '${item['creator_name'] ?? ''}'.trim();
    return name.isEmpty ? '主播' : name;
  }

  String _when(Json item) {
    final date = parseMeetingDate(item['starts_at']);
    if (date == null) return '即将开播';
    final local = date.toLocal();
    final month = local.month.toString().padLeft(2, '0');
    final day = local.day.toString().padLeft(2, '0');
    final hour = local.hour.toString().padLeft(2, '0');
    final minute = local.minute.toString().padLeft(2, '0');
    return '$month-$day $hour:$minute 开播';
  }

  void _surface(_LiveCenterData data) {
    if (!mounted) return;
    for (final item in data.upcoming) {
      if (item['reserved'] != true || item['soon'] != true) continue;
      final key = 'soon:${item['id']}';
      if (!_seenNotices.add(key)) continue;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('${item['title'] ?? '直播'} 即将开播')),
      );
    }
    for (final item in data.started) {
      final key = 'live:${item['id']}';
      if (!_seenNotices.add(key)) continue;
      final streamId = '${item['stream_id'] ?? ''}';
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('${item['title'] ?? '直播'} 已开播'),
          action: streamId.isEmpty
              ? null
              : SnackBarAction(
                  label: '观看',
                  onPressed: () => openPage(
                    context,
                    LiveWatchPage(app: widget.app, streamId: streamId),
                  ),
                ),
        ),
      );
    }
  }

  Future<void> _toggle(
    Json item,
    DataPageState<_LiveCenterData> state,
  ) async {
    final reserved = item['reserved'] == true;
    try {
      await widget.app.api.post(
        reserved
            ? '/front/api/live/reservations/unsubscribe'
            : '/front/api/live/reservations/subscribe',
        {'reservation_id': item['id']},
      );
      if (mounted && state.mounted) await state.reload();
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('预约失败，请稍后重试')),
      );
    }
  }

  @override
  Widget build(BuildContext context) => DataPage<_LiveCenterData>(
    title: '直播中心',
    load: () async {
      final value = await widget.app.api.get('/front/api/live/list');
      if (value is! List) throw const ApiError('直播列表响应不完整');
      var upcoming = <Json>[];
      var started = <Json>[];
      try {
        final extra = await widget.app.api.get('/front/api/live/reservations');
        if (extra is Map) {
          upcoming = _rows(extra['upcoming']);
          started = _rows(extra['started']);
        }
      } catch (_) {}
      final data = _LiveCenterData(
        lives: _rows(value),
        upcoming: upcoming,
        started: started,
      );
      WidgetsBinding.instance.addPostFrameCallback((_) => _surface(data));
      return data;
    },
    content: (context, data, state) {
      final rows = data.lives;
      return RefreshIndicator(
      onRefresh: state.reload,
      child: ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
        children: [
          if (data.upcoming.isNotEmpty) ...[
            const Text(
              '即将开播',
              style: TextStyle(
                color: LinkxTheme.muted,
                fontWeight: FontWeight.w500,
              ),
            ),
            const SizedBox(height: 8),
            for (final item in data.upcoming)
              Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: Material(
                  color: Colors.white,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(14),
                    side: const BorderSide(color: LinkxTheme.line),
                  ),
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '${item['title'] ?? 'Halo 直播'}',
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 18,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          '${_hostLabel(item)} · ${_when(item)}',
                          style: const TextStyle(
                            fontSize: 13,
                            color: LinkxTheme.muted,
                          ),
                        ),
                        const SizedBox(height: 12),
                        if (item['mine'] == true)
                          const Text(
                            '你的预告。到点后请用电脑开播。',
                            style: TextStyle(
                              fontSize: 13,
                              color: LinkxTheme.muted,
                            ),
                          )
                        else
                          Align(
                            alignment: Alignment.centerLeft,
                            child: OutlinedButton(
                              onPressed: () => _toggle(item, state),
                              child: Text(
                                item['reserved'] == true ? '已预约' : '预约',
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
              ),
            const SizedBox(height: 8),
          ],
          Row(
            children: [
              Expanded(
                child: Text(
                  rows.isEmpty ? '直播动态' : '正在进行',
                  style: const TextStyle(
                    color: LinkxTheme.muted,
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ),
              PopupMenuButton<String>(
                tooltip: '更多直播操作',
                onSelected: (value) {
                  if (value == 'enter') {
                    _enterById(state);
                  } else {
                    _guidance();
                  }
                },
                itemBuilder: (_) => const [
                  PopupMenuItem(value: 'enter', child: Text('通过直播 ID 观看')),
                  PopupMenuItem(value: 'help', child: Text('观看说明')),
                ],
                icon: const Icon(
                  Icons.more_horiz_rounded,
                  color: LinkxTheme.ink,
                ),
              ),
            ],
          ),
          for (final item in rows)
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: Material(
                color: Colors.white,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(14),
                  side: const BorderSide(color: LinkxTheme.line),
                ),
                clipBehavior: Clip.antiAlias,
                child: InkWell(
                  onTap: () => enter('${item['stream_id'] ?? ''}', state),
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Row(
                          children: [
                            Icon(
                              Icons.sensors_rounded,
                              size: 16,
                              color: LinkxTheme.muted,
                            ),
                            SizedBox(width: 6),
                            Text(
                              '直播中',
                              style: TextStyle(
                                fontSize: 12,
                                color: LinkxTheme.muted,
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 12),
                        Text(
                          '${item['title'] ?? 'Halo 直播'}',
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 18,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          _hostLabel(item),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 13,
                            color: LinkxTheme.muted,
                          ),
                        ),
                        const SizedBox(height: 16),
                        Row(
                          children: [
                            Expanded(
                              child: Text(
                                _started(item),
                                style: const TextStyle(
                                  fontSize: 13,
                                  color: LinkxTheme.muted,
                                ),
                              ),
                            ),
                            const Text(
                              '进入观看',
                              style: TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.w500,
                              ),
                            ),
                            const SizedBox(width: 4),
                            const Icon(Icons.arrow_forward_rounded, size: 16),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          if (rows.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 64),
              child: Column(
                children: [
                  const Icon(
                    Icons.live_tv_rounded,
                    size: 40,
                    color: LinkxTheme.muted,
                  ),
                  const SizedBox(height: 16),
                  const Text(
                    '当前暂无直播',
                    style: TextStyle(fontSize: 17, fontWeight: FontWeight.w500),
                  ),
                  const SizedBox(height: 8),
                  const Text(
                    '有直播 ID？可以直接进入观看',
                    style: TextStyle(color: LinkxTheme.muted),
                  ),
                  const SizedBox(height: 20),
                  OutlinedButton(
                    onPressed: () => _enterById(state),
                    style: OutlinedButton.styleFrom(
                      minimumSize: const Size(0, 44),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                    ),
                    child: const Text('通过 ID 观看'),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
    },
  );
}

Future<void> presentLive(AppController app) async {
  final held = app.liveFloat;
  final nav = app.navigatorKey.currentState;
  if (held == null || held.closed || held.opening || nav == null) return;
  held.opening = true;
  final generation = ++held.generation;
  final shrink = held.shrinkDone;
  if (shrink != null && !shrink.isCompleted) {
    // The minimized page is still leaving. Pushing now lets that pop remove
    // the restored page, and dispose then ends the live.
    await shrink.future;
  }
  if (held.closed || held.generation != generation || !nav.mounted) {
    if (!held.closed && held.generation == generation) held.opening = false;
    return;
  }
  held.restore();
  await nav
      .push<void>(
        MaterialPageRoute<void>(
          builder: (_) => LiveWatchPage(app: app, streamId: held.streamId),
        ),
      )
      .whenComplete(() {
        if (!held.closed && held.generation == generation) {
          held.opening = false;
        }
      });
}

class LiveWatchPage extends StatefulWidget {
  const LiveWatchPage({
    super.key,
    required this.app,
    required this.streamId,
    this.realtimeFactory,
    this.playbackFactory,
  });
  final AppController app;
  final String streamId;
  final SystemRealtimeClient Function(BusinessApi api)? realtimeFactory;
  final LiveWatchPlayback Function()? playbackFactory;
  @override
  State<LiveWatchPage> createState() => _LiveWatchPageState();
}

class _LiveWatchPageState extends State<LiveWatchPage>
    with WidgetsBindingObserver {
  late final LiveWatchPlayback playback;
  final draft = TextEditingController();
  final _stageKey = GlobalKey(debugLabel: 'live-stage');
  final _discussionScroll = ScrollController();
  final _draftFocus = FocusNode();
  late final SystemRealtimeClient realtime;
  late final LiveController live;
  late final LiveCohostSession cohost;
  bool _adopted = false;
  bool _retaining = false;
  bool _screenHeld = false;
  bool _collapsing = false;
  bool landscape = false;
  bool _showLandscapeChrome = false;
  int _orientationTicket = 0;
  static const _portrait = [DeviceOrientation.portraitUp];
  bool _foreground = true, _visible = true;
  bool _discussionOpen = false,
      _dockedChat = false,
      _followingDiscussion = true,
      _sharing = false,
      _inviteSheetOpen = false;
  int _readThrough = 0;

  String get _title => '${live.snapshot['title'] ?? 'Halo 直播'}';

  String _clock(Object? value) {
    final date = parseMeetingDate(value)?.toUtc().add(const Duration(hours: 8));
    if (date == null) return '';
    final hour = date.hour.toString().padLeft(2, '0');
    final minute = date.minute.toString().padLeft(2, '0');
    return '$hour:$minute';
  }

  String get _presenceLabel {
    final name = '${live.snapshot['creator_name'] ?? ''}'.trim();
    final host = name.isEmpty ? '主播' : name;
    final raw = live.snapshot['viewer_count'];
    final count = raw is int ? raw : int.tryParse('$raw');
    if (count == null) return host;
    return '$host · 在线 $count';
  }

  int get _latestMessage => live.messages.keys.fold(0, (a, b) => a > b ? a : b);
  int get _unreadCount =>
      live.messages.keys.where((id) => id > _readThrough).length;

  bool get _canPlay =>
      mounted &&
      _foreground &&
      _visible &&
      !widget.app.calls.active &&
      !widget.app.meetingActive &&
      live.playbackAllowed;
  bool get _hostingThisLive {
    final creator = '${live.snapshot['creator_id'] ?? ''}';
    return creator.isNotEmpty && creator == widget.app.vault.session?.userId;
  }

  String get _playbackProblem {
    if (live.reconnecting) return '';
    if (live.live && live.playbackError.isNotEmpty) return live.playbackError;
    // A prepared source remains ready after pause. A failed fresh-address
    // request must still be visible when returning from a call/background,
    // while a transient status refresh must not cover healthy playback.
    if (!playback.playing &&
        (live.live || live.snapshot.isEmpty) &&
        live.error.isNotEmpty) {
      return live.error;
    }
    return '';
  }

  bool get _showPlaybackProblem =>
      _playbackProblem.isNotEmpty && live.wantsPlayback && _canPlay;

  @override
  void initState() {
    super.initState();
    final held = widget.app.liveFloat;
    if (held != null && !held.closed && held.streamId == widget.streamId) {
      playback = held.playback;
      realtime = held.realtime;
      live = held.live;
      cohost = held.cohost;
      _adopted = true;
      // restore() notifies the chip. Doing that here runs during the route's
      // first build and marks the chip dirty mid-frame.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!held.closed) held.restore();
      });
    } else {
      if (held != null && !held.closed) {
        widget.app.clearLive(held);
        unawaited(held.disposeSession());
      }
      playback = widget.playbackFactory?.call() ?? WebRtcLivePlayback();
      realtime =
          widget.realtimeFactory?.call(widget.app.api) ??
          SystemRealtimeClient(api: widget.app.api);
      live = LiveController(
        api: widget.app.api,
        streamId: widget.streamId,
        playback: playback,
        realtime: realtime,
      );
      cohost = LiveCohostSession(
        api: widget.app.api,
        live: live,
        streamId: widget.streamId,
        mediaBusy: () => widget.app.calls.active || widget.app.meetingActive,
      );
    }
    WidgetsBinding.instance.addObserver(this);
    _foreground =
        WidgetsBinding.instance.lifecycleState == null ||
        WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed;
    playback.onError = (message) =>
        live.failedPlayback(message, recoverable: playback.recoverableError);
    // After the page is popped into the float, this closure still runs.
    // mounted is then false, but the controller is what decides playback.
    playback.canPlay = () =>
        (_retaining || _canPlay) &&
        live.wantsPlayback &&
        live.live &&
        !live.holdingPlayback;
    cohost.bind();
    cohost.addListener(_cohostChanged);
    widget.app.calls.addListener(_mediaActivityChanged);
    widget.app.addListener(_mediaActivityChanged);
    live.addListener(_discussionChanged);
    _discussionScroll.addListener(_discussionScrolled);
    unawaited(live.foreground(_foreground));
    unawaited(live.visible(true));
    unawaited(
      live.interrupted(widget.app.calls.active || widget.app.meetingActive),
    );
    if (!_adopted) live.start();
    _screenHeld = true;
    unawaited(ScreenAwake.acquire());
  }

  Future<void> _shrink() async {
    if (_collapsing || _retaining) return;
    // Own the player before turning the phone upright. A back press during
    // that turn used to dispose the page and drop this phone's playback.
    _retaining = true;
    final existing = widget.app.liveFloat;
    final LiveFloat float;
    if (existing != null && identical(existing.live, live)) {
      float = existing;
    } else {
      if (existing != null && !existing.closed) {
        widget.app.clearLive(existing);
        unawaited(existing.disposeSession());
      }
      float = LiveFloat(
        streamId: widget.streamId,
        live: live,
        cohost: cohost,
        playback: playback,
        realtime: realtime,
      );
      widget.app.holdLive(float);
    }
    float.present = () => presentLive(widget.app);
    float.beginShrink();
    float.minimize();
    if (landscape) {
      await _setLandscape(false);
      if (!mounted) {
        float.finishShrink();
        return;
      }
    }
    setState(() => _collapsing = true);
    final route = ModalRoute.of(context);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) {
        float.finishShrink();
        return;
      }
      // Pop this page only. Navigator.pop would remove whatever is now on
      // top, including a live room the user just restored from the float.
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

  void _discussionChanged() {
    _syncRemotePicture();
    if (!mounted) return;
    // Docked chat is already on screen. _dockedChat is filled in build,
    // after initState, so this listener never reads MediaQuery early.
    if ((_discussionOpen || _dockedChat) && _followingDiscussion) {
      _readThrough = _latestMessage;
    }
  }

  void _discussionScrolled() {
    final following =
        !_discussionScroll.hasClients || _discussionScroll.offset < 64;
    if (following == _followingDiscussion || !mounted) return;
    setState(() {
      _followingDiscussion = following;
      if (following) _readThrough = _latestMessage;
    });
  }

  void _showDiscussion(bool value) {
    if (!value) _draftFocus.unfocus();
    setState(() {
      _discussionOpen = value;
      if (value) {
        _followingDiscussion = true;
        _readThrough = _latestMessage;
      }
    });
    if (value) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _discussionScroll.hasClients) {
          _discussionScroll.jumpTo(0);
        }
      });
    }
  }

  Future<void> _latestDiscussion() async {
    if (!_discussionScroll.hasClients) return;
    await _discussionScroll.animateTo(
      0,
      duration: const Duration(milliseconds: 180),
      curve: Curves.easeOutCubic,
    );
  }

  List<String> get _speakerNames {
    final seats = liveSeats(live.snapshot['speakers']);
    if (seats.isNotEmpty) {
      return [for (final seat in seats) seat.name];
    }
    return cohost.joined ? const ['连麦中'] : const [];
  }

  /// The joined phone watches the host (or the person sharing) in the same
  /// frame the audience sees. It does not replace that frame with a raw view.
  void _syncRemotePicture() {
    if (!cohost.joined) return;
    final presenter = '${live.snapshot['screen_presenter_id'] ?? ''}';
    final creator = '${live.snapshot['creator_id'] ?? ''}';
    if (presenter.isNotEmpty &&
        presenter == creator &&
        cohost.hostRtcUserId.isNotEmpty) {
      cohost.showRemote(userId: cohost.hostRtcUserId, screen: true);
      return;
    }
    final guest = cohost.rtcFor(presenter);
    if (presenter.isNotEmpty && guest.isNotEmpty) {
      cohost.showRemote(userId: guest, screen: true);
      return;
    }
    if (cohost.hostRtcUserId.isNotEmpty) {
      cohost.showRemote(userId: cohost.hostRtcUserId, screen: false);
    }
  }

  void _cohostChanged() {
    if (!mounted) return;
    _syncRemotePicture();
    final message = cohost.consumeNotice();
    setState(() {});
    if (message.isEmpty) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));
  }

  void _mediaActivityChanged() {
    if (!mounted) return;
    final busy = widget.app.calls.active || widget.app.meetingActive;
    if (busy) unawaited(cohost.yieldToCall());
    unawaited(live.interrupted(busy));
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // Shrinking into the float pops this route. That must not pause playback.
    if (_retaining) return;
    // A details dialog or invite sheet covers this route but does not leave
    // it. Only a route that is actually gone should drop playback. Background
    // and calls pause through their own signals.
    final route = ModalRoute.of(context);
    _visible = route?.isActive ?? true;
    unawaited(live.visible(_visible));
    _mediaActivityChanged();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _foreground = state == AppLifecycleState.resumed;
    unawaited(live.foreground(_foreground));
    _mediaActivityChanged();
  }

  Future<void> _orient(List<DeviceOrientation> orientations) async {
    final ticket = ++_orientationTicket;
    try {
      await SystemChrome.setPreferredOrientations(orientations);
    } catch (_) {
      // The same page stays usable if the system refuses the rotation.
    }
    // Leaving during this call must force portrait. Allowing every
    // orientation here keeps the window sideways, so the rest of the app
    // stays landscape. A newer call owns the channel when the ticket mismatches.
    if (mounted || ticket != _orientationTicket) return;
    try {
      await SystemChrome.setPreferredOrientations(_portrait);
    } catch (_) {}
  }

  Future<void> _setLandscape(bool value) async {
    if (!mounted || landscape == value) return;
    if (value && _discussionOpen) _showDiscussion(false);
    setState(() {
      landscape = value;
      _showLandscapeChrome = false;
    });
    try {
      await SystemChrome.setEnabledSystemUIMode(
        value ? SystemUiMode.immersiveSticky : SystemUiMode.edgeToEdge,
      );
    } catch (_) {}
    await _orient(
      value
          ? const [
              DeviceOrientation.landscapeLeft,
              DeviceOrientation.landscapeRight,
            ]
          : _portrait,
    );
  }

  @override
  void dispose() {
    if (_screenHeld) unawaited(ScreenAwake.release());
    WidgetsBinding.instance.removeObserver(this);
    cohost.removeListener(_cohostChanged);
    widget.app.calls.removeListener(_mediaActivityChanged);
    widget.app.removeListener(_mediaActivityChanged);
    live.removeListener(_discussionChanged);
    _discussionScroll.dispose();
    _draftFocus.dispose();
    draft.dispose();
    final held = widget.app.liveFloat;
    if (held != null && identical(held.live, live)) {
      held.finishShrink();
      if (!_retaining) {
        widget.app.clearLive(held);
        held.close();
      }
    }
    if (!_retaining) {
      unawaited(cohost.close());
      live.dispose();
      realtime.dispose();
    }
    if (landscape) {
      _orientationTicket++;
      unawaited(
        SystemChrome.setPreferredOrientations(_portrait)
            .catchError((Object _) {}),
      );
      unawaited(
        SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge)
            .catchError((Object _) {}),
      );
    }
    super.dispose();
  }

  bool get _fillPicture {
    final size = MediaQuery.sizeOf(context);
    return landscape && size.width >= size.height;
  }

  static const _dockMinHeight = 112.0;

  bool _roomForDockedChat(double width, double height) {
    if (landscape || width <= 0 || height <= 0) return false;
    final fitted = width * 9 / 16;
    if (fitted > height) return false;
    return height - fitted >= _dockMinHeight;
  }

  /// True when the portrait body can keep a 16:9 picture and still leave a
  /// strip for the room chat. The app bar, bottom bar, and keyboard match
  /// the space the body [LayoutBuilder] actually receives.
  bool _estimateDock() {
    final media = MediaQuery.of(context);
    final keyboard = media.viewInsets.bottom > 0;
    final wide = media.size.width > media.size.height || media.size.width >= 760;
    // A wide window hides the app bar while the keyboard is open, and the
    // body safe area then keeps only the status-bar inset.
    final hideAppBar = wide && keyboard;
    final top = hideAppBar
        ? media.padding.top
        : kToolbarHeight + media.padding.top;
    final bottomBar = keyboard ? 0.0 : 70.0 + media.padding.bottom;
    final body =
        media.size.height - top - bottomBar - media.viewInsets.bottom - 8;
    return _roomForDockedChat(media.size.width, body);
  }

  Widget stage() => ColoredBox(
    key: _stageKey,
    color: Colors.black,
    child: ListenableBuilder(
      listenable: playback,
      builder: (context, _) => Stack(
        fit: StackFit.expand,
        children: [
          // Mount the renderer before its first-frame callback. Gating the
          // surface on hasVideo can otherwise prevent that callback forever.
          // A tall phone keeps the whole 16:9 frame. Once the phone is
          // actually sideways, the picture fills the screen.
          _fillPicture
              ? SizedBox.expand(
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      if (cohost.joined && cohost.hostRtcUserId.isNotEmpty)
                        TRTCCloudVideoView(onViewCreated: cohost.bindRemote)
                      else if (playback.ready &&
                          live.live &&
                          live.wantsPlayback &&
                          !live.holdingPlayback &&
                          _canPlay &&
                          !live.reconnecting &&
                          _playbackProblem.isEmpty)
                        playback.buildView(fill: true),
                      if (_speakerNames.isNotEmpty)
                        Positioned(
                          left: 8,
                          right: 8,
                          bottom: _showLandscapeChrome ? 76 : 8,
                          child: _seatRow(_speakerNames),
                        ),
                    ],
                  ),
                )
              : _letterbox(
            child: Stack(
              fit: StackFit.expand,
              children: [
                if (cohost.joined && cohost.hostRtcUserId.isNotEmpty)
                  TRTCCloudVideoView(onViewCreated: cohost.bindRemote)
                else if (playback.ready &&
                    live.live &&
                    live.wantsPlayback &&
                    !live.holdingPlayback &&
                    _canPlay &&
                    !live.reconnecting &&
                    _playbackProblem.isEmpty)
                  playback.buildView(),
                if (_speakerNames.isNotEmpty)
                  Positioned(
                    left: 8,
                    right: 8,
                    bottom: landscape
                        ? (_showLandscapeChrome ? 76 : 8)
                        : (!_discussionOpen ? 60 : 8),
                    child: _seatRow(_speakerNames),
                  ),
              ],
            ),
          ),
          if (landscape)
            Positioned.fill(
              child: GestureDetector(
                key: const ValueKey('live-landscape-toggle'),
                behavior: HitTestBehavior.translucent,
                onTap: () => setState(
                  () => _showLandscapeChrome = !_showLandscapeChrome,
                ),
              ),
            ),
          if (!live.holdingPlayback &&
              _playbackProblem.isEmpty &&
              live.wantsPlayback &&
              _canPlay &&
              (live.reconnecting ||
                  (live.busy && !playback.ready) ||
                  (live.live &&
                      (!playback.ready ||
                          playback.buffering ||
                          !playback.playing))))
            Center(
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const CircularProgressIndicator(color: Colors.white),
                    const SizedBox(height: 16),
                    Text(
                      live.reconnecting
                          ? '正在重新连接…'
                          : playback.hasVideo
                          ? '正在恢复直播…'
                          : '正在连接快直播…',
                      style: const TextStyle(color: Colors.white),
                    ),
                  ],
                ),
              ),
            ),
          if (!cohost.joined &&
              !live.holdingPlayback &&
              live.live &&
              _playbackProblem.isEmpty &&
              !live.reconnecting &&
              live.wantsPlayback &&
              _canPlay &&
              playback.ready &&
              playback.playing &&
              !playback.buffering &&
              !playback.hasVideo)
            const Center(
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      Icons.graphic_eq_rounded,
                      color: Colors.white,
                      size: 36,
                    ),
                    SizedBox(height: 12),
                    Text('正在收听直播', style: TextStyle(color: Colors.white)),
                  ],
                ),
              ),
            ),
          if (!live.sessionValid)
            const Center(
              child: Padding(
                padding: EdgeInsets.all(16),
                child: Text(
                  '登录状态已改变，请重新进入直播',
                  textAlign: TextAlign.center,
                  style: TextStyle(color: Colors.white),
                ),
              ),
            ),
          if (live.sessionValid && !live.live && live.snapshot.isNotEmpty)
            const Center(
              child: Text('直播尚未开始或已结束', style: TextStyle(color: Colors.white)),
            ),
          if (live.sessionValid &&
              live.live &&
              (!live.wantsPlayback || !_canPlay))
            Center(
              child: Text(
                widget.app.calls.active || widget.app.meetingActive
                    ? '通话或会议期间已暂停直播'
                    : '已暂停直播',
                style: const TextStyle(color: Colors.white),
              ),
            ),
          if (_showPlaybackProblem)
            Center(
              child: Padding(
                padding: const EdgeInsets.only(bottom: 64),
                child: SingleChildScrollView(
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Text(
                      _playbackProblem,
                      style: const TextStyle(color: Colors.white),
                      textAlign: TextAlign.center,
                    ),
                  ),
                ),
              ),
            ),
          if (live.snapshot.isNotEmpty && (!landscape || _showLandscapeChrome))
            Positioned(
              left: 12,
              top: 12,
              right: 12,
              child: Align(
                alignment: Alignment.centerLeft,
                child: IgnorePointer(
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      color: const Color(0xB3000000),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 4,
                      ),
                      child: Text(
                        _presenceLabel,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 12,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          if (!landscape || _showLandscapeChrome)
            Positioned(
            bottom: 8,
            left: 8,
            right: 8,
            child: Row(
                children: [
                  if (_showPlaybackProblem)
                    Flexible(
                      child: FilledButton(
                        style: FilledButton.styleFrom(
                          minimumSize: const Size(0, 48),
                          padding: const EdgeInsets.symmetric(horizontal: 16),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(12),
                          ),
                        ),
                        onPressed: live.busy
                            ? null
                            : () => live.refresh(retryPlayback: true),
                        child: const Text(
                          '重试播放',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    )
                  else
                    IconButton(
                      style: IconButton.styleFrom(
                        backgroundColor: const Color(0xB3000000),
                        disabledBackgroundColor: const Color(0xB3000000),
                        foregroundColor: Colors.white,
                        disabledForegroundColor: Colors.white54,
                        minimumSize: const Size(48, 48),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                      ),
                      tooltip: '播放/暂停',
                      onPressed: !playback.ready || !live.live || !_canPlay
                          ? null
                          : () =>
                                live.setPlaybackRequested(!live.wantsPlayback),
                      icon: Icon(
                        live.wantsPlayback ? Icons.pause : Icons.play_arrow,
                      ),
                    ),
                  if (cohost.joined)
                    IconButton(
                      style: IconButton.styleFrom(
                        backgroundColor: const Color(0xB3000000),
                        foregroundColor: Colors.white,
                        minimumSize: const Size(48, 48),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                      ),
                      tooltip: cohost.muted ? '打开麦克风' : '关闭麦克风',
                      onPressed: cohost.toggleMute,
                      icon: Icon(cohost.muted ? Icons.mic_off : Icons.mic),
                    ),
                  const Spacer(),
                  if (!landscape)
                    IconButton(
                      style: IconButton.styleFrom(
                        backgroundColor: const Color(0xB3000000),
                        foregroundColor: Colors.white,
                        minimumSize: const Size(48, 48),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                      ),
                      tooltip: '横屏观看',
                      onPressed: () => unawaited(_setLandscape(true)),
                      icon: const Icon(Icons.screen_rotation),
                    ),
                ],
              ),
            ),
        ],
      ),
    ),
  );
  Widget interaction({bool embedded = false}) => Material(
    key: const ValueKey('live-discussion-panel'),
    color: embedded ? Colors.transparent : const Color(0xD9101820),
    surfaceTintColor: Colors.transparent,
    elevation: 0,
    borderRadius: embedded ? BorderRadius.zero : BorderRadius.circular(14),
    clipBehavior: embedded ? Clip.none : Clip.antiAlias,
    child: LayoutBuilder(
      builder: (context, box) {
        final compact = box.maxHeight < 160;
        final rows = live.chat.reversed.toList(growable: false);
        final meta = embedded ? LinkxTheme.muted : const Color(0xFFC5D0DE);
        final otherBubble = embedded ? Colors.white : const Color(0xFF2A3648);
        final otherText = embedded ? LinkxTheme.ink : Colors.white;
        return IconTheme(
          data: IconThemeData(color: embedded ? LinkxTheme.ink : Colors.white),
          child: DefaultTextStyle(
            style: TextStyle(
              color: embedded ? LinkxTheme.ink : Colors.white,
              fontSize: 14,
            ),
            child: Column(
              children: [
                if (!embedded && !compact)
                  Padding(
                    padding: const EdgeInsets.only(left: 16, right: 4),
                    child: Row(
                      children: [
                        const Expanded(
                          child: Text(
                            '聊天',
                            style: TextStyle(fontWeight: FontWeight.w600),
                          ),
                        ),
                        IconButton(
                          tooltip: '收起聊天',
                          onPressed: () => _showDiscussion(false),
                          icon: const Icon(Icons.keyboard_arrow_down_rounded),
                        ),
                      ],
                    ),
                  ),
                if (live.chatError.isNotEmpty && (embedded || !compact))
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    child: Text(
                      live.chatError,
                      style: TextStyle(
                        fontSize: 12,
                        color: embedded ? LinkxTheme.muted : Colors.blueGrey,
                      ),
                    ),
                  ),
                Expanded(
                  child: Stack(
                    children: [
                      if (rows.isEmpty)
                        Center(
                          child: Padding(
                            padding: const EdgeInsets.all(8),
                            child: Text(
                              '暂无聊天，来聊两句',
                              textAlign: TextAlign.center,
                              style: TextStyle(color: meta),
                            ),
                          ),
                        )
                      else
                        ListView.builder(
                          controller: _discussionScroll,
                          reverse: true,
                          keyboardDismissBehavior:
                              ScrollViewKeyboardDismissBehavior.onDrag,
                          padding: const EdgeInsets.symmetric(
                            horizontal: 16,
                            vertical: 8,
                          ),
                          itemCount: rows.length,
                          itemBuilder: (context, index) {
                            final row = rows[index];
                            final self =
                                row['user_id'] ==
                                widget.app.vault.session?.userId;
                            return Padding(
                              key: ValueKey(row['id']),
                              padding: const EdgeInsets.only(bottom: 14),
                              child: Align(
                                alignment: self
                                    ? Alignment.centerRight
                                    : Alignment.centerLeft,
                                child: ConstrainedBox(
                                  constraints: BoxConstraints(
                                    maxWidth: box.maxWidth * .88,
                                  ),
                                  child: Column(
                                    crossAxisAlignment: self
                                        ? CrossAxisAlignment.end
                                        : CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        [
                                              self
                                                  ? '我'
                                                  : '${row['user_name'] ?? '观众'}',
                                              _clock(row['created_at']),
                                            ]
                                            .where((part) => part.isNotEmpty)
                                            .join(' · '),
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(
                                          fontSize: 12,
                                          color: self && !embedded
                                              ? const Color(0xFFD6E4FF)
                                              : meta,
                                        ),
                                      ),
                                      const SizedBox(height: 4),
                                      Container(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 12,
                                          vertical: 9,
                                        ),
                                        decoration: BoxDecoration(
                                          color: self
                                              ? LinkxTheme.blue
                                              : otherBubble,
                                          border: !self && embedded
                                              ? Border.all(
                                                  color: LinkxTheme.line,
                                                )
                                              : null,
                                          borderRadius: BorderRadius.circular(
                                            12,
                                          ),
                                        ),
                                        child: Text(
                                          '${row['content'] ?? ''}',
                                          style: TextStyle(
                                            color: self
                                                ? Colors.white
                                                : otherText,
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            );
                          },
                        ),
                      if (!_followingDiscussion && _unreadCount > 0)
                        Positioned(
                          bottom: 6,
                          right: 12,
                          child: FilledButton.tonalIcon(
                            onPressed: _latestDiscussion,
                            icon: const Icon(Icons.arrow_downward, size: 16),
                            label: Text('$_unreadCount 条新消息'),
                          ),
                        ),
                    ],
                  ),
                ),
                Padding(
                  padding: EdgeInsets.fromLTRB(
                    10,
                    compact ? 4 : 6,
                    8,
                    compact ? 6 : 10,
                  ),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      if (!embedded && compact)
                        IconButton(
                          tooltip: '收起聊天',
                          onPressed: () => _showDiscussion(false),
                          icon: const Icon(Icons.keyboard_arrow_down_rounded),
                        ),
                      Expanded(
                        child: TextField(
                          key: const ValueKey('live-discussion-input'),
                          controller: draft,
                          focusNode: _draftFocus,
                          style: const TextStyle(color: LinkxTheme.ink),
                          readOnly: !live.live || !live.sessionValid,
                          maxLength: 500,
                          minLines: 1,
                          maxLines: box.maxHeight < 240 ? 1 : 3,
                          decoration: InputDecoration(
                            hintText: !live.sessionValid
                                ? '请重新进入直播'
                                : live.live
                                ? '说点什么…'
                                : '直播未开始或已结束',
                            hintStyle: const TextStyle(color: LinkxTheme.muted),
                            filled: true,
                            fillColor: Colors.white,
                            counterText: '',
                            contentPadding: EdgeInsets.symmetric(
                              horizontal: 12,
                              vertical: compact ? 8 : 12,
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 6),
                      ValueListenableBuilder(
                        valueListenable: draft,
                        builder: (context, value, _) => IconButton.filled(
                          tooltip: '发送消息',
                          style: IconButton.styleFrom(
                            minimumSize: const Size(44, 44),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(12),
                            ),
                          ),
                          onPressed:
                              !live.live ||
                                  !live.sessionValid ||
                                  live.sending ||
                                  value.text.trim().isEmpty
                              ? null
                              : () => runAction(context, () async {
                                  final content = draft.text;
                                  final sent = await live.send(content);
                                  if (sent &&
                                      mounted &&
                                      draft.text == content) {
                                    draft.clear();
                                    unawaited(_latestDiscussion());
                                  }
                                }),
                          icon: live.sending
                              ? const SizedBox.square(
                                  dimension: 18,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                  ),
                                )
                              : const Icon(Icons.arrow_upward_rounded),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        );
      },
    ),
  );

  Future<void> share() async {
    if (_sharing) return;
    _draftFocus.unfocus();
    setState(() => _sharing = true);
    final generation = widget.app.vault.generation;
    final epoch = widget.app.im.sessionEpoch;
    final owner = widget.app.vault.session?.userId;
    try {
      await runAction(context, () async {
        final payload = {
          'protocol': 'linkx.live.invite.v1',
          'customType': 230,
          'stream_id': widget.streamId,
          'title': _title,
        };
        final message = await widget.app.im.sdk.messageManager.createCustomMessage(
          data: jsonEncode(payload),
          extension: payload['protocol']!.toString(),
          description:
              'Halo 直播：${payload['title']}\n直播 ID：${widget.streamId}\n在 Halo 内打开直播',
        );
        if (generation != widget.app.vault.generation ||
            epoch != widget.app.im.sessionEpoch ||
            owner != widget.app.vault.session?.userId) {
          throw const ApiError('登录状态已改变，请重新打开邀请');
        }
        if (mounted) {
          await openPage(
            context,
            SessionInvitePage(
              app: widget.app,
              message: message,
              invitationTitle: _title,
            ),
          );
        }
      });
    } finally {
      if (mounted) setState(() => _sharing = false);
    }
  }

  Future<void> _invite() async {
    if (_inviteSheetOpen || _sharing) return;
    _draftFocus.unfocus();
    final generation = widget.app.vault.generation;
    final epoch = widget.app.im.sessionEpoch;
    final owner = widget.app.vault.session?.userId;
    void checkSession() {
      if (!widget.app.authenticated ||
          generation != widget.app.vault.generation ||
          epoch != widget.app.im.sessionEpoch ||
          owner != widget.app.vault.session?.userId) {
        throw const ApiError('登录状态已改变，请重新打开邀请');
      }
    }

    setState(() => _inviteSheetOpen = true);
    try {
      await showSessionShareSheet(
        context: context,
        title: _title,
        detail: '直播 ID：${widget.streamId}',
        onCopy: () async {
          checkSession();
          await copyWithFeedback(
            context,
            '直播：$_title\n直播 ID：${widget.streamId}\n在 Halo 直播中心输入 ID 即可观看',
            successMessage: '直播邀请已复制',
          );
        },
        onInvite: () async {
          checkSession();
          await share();
        },
      );
    } finally {
      if (mounted) setState(() => _inviteSheetOpen = false);
    }
  }

  void _details() => showDialog<void>(
    context: context,
    builder: (dialogContext) => AlertDialog(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      title: const Text('直播详情'),
      content: SingleChildScrollView(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(_title, style: const TextStyle(fontWeight: FontWeight.w600)),
            const SizedBox(height: 16),
            Text('直播 ID：${widget.streamId}'),
            const SizedBox(height: 8),
            Text(
              live.live ? '正在直播' : '直播尚未开始或已结束',
              style: const TextStyle(color: LinkxTheme.muted),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () async {
            Navigator.pop(dialogContext);
            await copyWithFeedback(
              context,
              widget.streamId,
              successMessage: '直播 ID 已复制',
            );
          },
          child: const Text('复制直播 ID'),
        ),
        TextButton(
          onPressed: () => Navigator.pop(dialogContext),
          child: const Text('关闭'),
        ),
      ],
    ),
  );

  Widget _letterbox({required Widget child}) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final maxWidth = constraints.maxWidth;
        final maxHeight = constraints.maxHeight;
        final aspect = playback.aspectRatio <= 0 ? 16 / 9 : playback.aspectRatio;
        var width = maxWidth;
        var height = width / aspect;
        if (height > maxHeight) {
          height = maxHeight;
          width = height * aspect;
        }
        return Center(
          child: SizedBox(width: width, height: height, child: child),
        );
      },
    );
  }

  Widget _seatRow(List<String> names) {
    return Wrap(
      spacing: 6,
      runSpacing: 6,
      alignment: WrapAlignment.end,
      children: [
        for (final name in names)
          DecoratedBox(
            decoration: const BoxDecoration(
              color: Color(0xCC111827),
              borderRadius: BorderRadius.all(Radius.circular(14)),
            ),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(Icons.mic, size: 14, color: Colors.white),
                  const SizedBox(width: 4),
                  ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 96),
                    child: Text(
                      name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(color: Colors.white, fontSize: 12),
                    ),
                  ),
                ],
              ),
            ),
          ),
      ],
    );
  }

  Widget _toolbar() {
    final width = MediaQuery.sizeOf(context).width;
    final iconOnly = MediaQuery.textScalerOf(context).scale(1) >= 1.35;
    final gap = width < 400 ? 8.0 : 12.0;
    final cohostLabel = width >= 720 ? cohost.actionLabel : cohost.compactLabel;
    final shape = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(12),
    );
    final padding = EdgeInsets.symmetric(horizontal: iconOnly ? 0 : 8);
    Widget oneLine(String text) => Text(
      text,
      maxLines: 1,
      softWrap: false,
      overflow: TextOverflow.ellipsis,
    );

    final docked = _estimateDock();
    return Material(
      color: Colors.white,
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
          child: Row(
            children: [
              if (landscape) ...[
                Expanded(
                  child: Tooltip(
                    message: '回到竖屏',
                    child: FilledButton.icon(
                      key: const ValueKey('live-exit-landscape'),
                      onPressed: () => unawaited(_setLandscape(false)),
                      style: FilledButton.styleFrom(
                        minimumSize: const Size(0, 46),
                        padding: padding,
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        shape: shape,
                      ),
                      icon: const Icon(Icons.stay_current_portrait, size: 20),
                      label: oneLine('回到竖屏'),
                    ),
                  ),
                ),
                SizedBox(width: gap),
              ],
              Expanded(
                child: Semantics(
                  toggled: _discussionOpen || docked,
                  child: Tooltip(
                    message: docked
                        ? '聊天'
                        : _discussionOpen
                        ? '聊天已展开，点击收起'
                        : '打开聊天',
                    child: TextButton.icon(
                      key: const ValueKey('live-discussion-toggle'),
                      onPressed: () {
                        if (docked) {
                          if (!_followingDiscussion) {
                            unawaited(_latestDiscussion());
                          }
                          return;
                        }
                        _showDiscussion(!_discussionOpen);
                      },
                      icon: Badge(
                        isLabelVisible:
                            !docked && !_discussionOpen && _unreadCount > 0,
                        label: Text(
                          _unreadCount > 99 ? '99+' : '$_unreadCount',
                        ),
                        child: const Icon(Icons.forum_outlined, size: 20),
                      ),
                      style: TextButton.styleFrom(
                        foregroundColor: LinkxTheme.ink,
                        minimumSize: const Size(0, 46),
                        padding: padding,
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        backgroundColor: _discussionOpen || docked
                            ? const Color(0xffe8ecf2)
                            : LinkxTheme.canvas,
                        shape: shape,
                      ),
                      label: iconOnly ? const SizedBox.shrink() : oneLine('聊天'),
                    ),
                  ),
                ),
              ),
              if (live.live && live.sessionValid && !_hostingThisLive) ...[
                SizedBox(width: gap),
                Expanded(
                  child: Tooltip(
                    message: cohost.actionLabel,
                    child: FilledButton.icon(
                      key: const ValueKey('live-cohost'),
                      onPressed: cohost.busy
                          ? null
                          : () => runAction(context, cohost.primaryAction),
                      style: FilledButton.styleFrom(
                        minimumSize: const Size(0, 46),
                        padding: padding,
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        backgroundColor: cohost.joined
                            ? const Color(0xffb45309)
                            : cohost.status == 'pending'
                            ? const Color(0xff1d4ed8)
                            : null,
                        shape: shape,
                      ),
                      icon: const Icon(
                        Icons.record_voice_over_outlined,
                        size: 20,
                      ),
                      label: iconOnly
                          ? const SizedBox.shrink()
                          : oneLine(cohostLabel),
                    ),
                  ),
                ),
              ],
              SizedBox(width: gap),
              Expanded(
                child: Tooltip(
                  message: '邀请好友或群',
                  child: FilledButton.icon(
                    key: const ValueKey('live-invite'),
                    onPressed: _sharing || _inviteSheetOpen ? null : _invite,
                    style: FilledButton.styleFrom(
                      minimumSize: const Size(0, 46),
                      padding: padding,
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      shape: shape,
                    ),
                    icon: const Icon(Icons.person_add_alt_rounded, size: 20),
                    label: iconOnly ? const SizedBox.shrink() : oneLine('邀请'),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    final wide = size.width > size.height || size.width >= 760;
    final keyboard = MediaQuery.viewInsetsOf(context).bottom > 0;
    return ListenableBuilder(
      listenable: live,
      builder: (context, _) => PopScope(
        canPop: _collapsing,
        onPopInvokedWithResult: (didPop, _) {
          if (didPop) return;
          if (_discussionOpen) {
            _showDiscussion(false);
          } else if (landscape) {
            unawaited(_setLandscape(false));
          } else {
            unawaited(_shrink());
          }
        },
        child: Scaffold(
          backgroundColor: landscape ? Colors.black : LinkxTheme.canvas,
          appBar: landscape || (wide && keyboard)
              ? null
              : AppBar(
                  title: Text(
                    _title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  actions: [
                    IconButton(
                      tooltip: '收起直播',
                      onPressed: _shrink,
                      icon: const Icon(Icons.picture_in_picture_alt),
                    ),
                    IconButton(
                      tooltip: '直播详情',
                      onPressed: _details,
                      icon: const Icon(Icons.more_horiz_rounded),
                    ),
                  ],
                ),
          bottomNavigationBar: landscape || keyboard ? null : _toolbar(),
          body: SafeArea(
            top: !landscape && wide && keyboard,
            bottom: !landscape && keyboard,
            child: Padding(
              padding: landscape
                  ? EdgeInsets.zero
                  : const EdgeInsets.only(bottom: 8),
              child: LayoutBuilder(
                builder: (context, box) {
                  final side = !landscape && wide && box.maxWidth >= 560;
                  final reserve = landscape
                      ? (_showLandscapeChrome ? 76.0 : 8.0)
                      : (side ? 0.0 : 76.0);
                  final room = (box.maxHeight - reserve).clamp(
                    0.0,
                    box.maxHeight,
                  );
                  final wanted = box.maxHeight < 240
                      ? box.maxHeight * .68
                      : (box.maxHeight * .55).clamp(160.0, 420.0);
                  final panelHeight = wanted.clamp(0.0, room);
                  final panelWidth = (box.maxWidth * .42).clamp(220.0, 360.0);
                  // Portrait with room under a 16:9 picture keeps that picture
                  // and shows the room chat in the leftover space. A short
                  // wide window still opens chat as a sheet over the picture.
                  final dock = _roomForDockedChat(box.maxWidth, box.maxHeight);
                  _dockedChat = dock;
                  if (dock && _followingDiscussion) _readThrough = _latestMessage;
                  final pictureOnly = !landscape && !_discussionOpen && !dock;
                  final fittedHeight = box.maxWidth * 9 / 16;
                  final pictureHeight = fittedHeight > box.maxHeight
                      ? box.maxHeight
                      : fittedHeight;
                  final pictureWidth = pictureHeight * 16 / 9;
                  final picture = ClipRRect(
                    borderRadius: BorderRadius.circular(landscape ? 0 : 14),
                    child: stage(),
                  );
                  if (dock) {
                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        SizedBox(height: fittedHeight, child: picture),
                        const SizedBox(height: 8),
                        Expanded(child: interaction(embedded: true)),
                      ],
                    );
                  }
                  return Stack(
                    fit: StackFit.expand,
                    children: [
                      if (pictureOnly)
                        Align(
                          alignment: Alignment.topCenter,
                          child: SizedBox(
                            width: pictureWidth,
                            height: pictureHeight,
                            child: picture,
                          ),
                        )
                      else
                        picture,
                      if (_discussionOpen && side)
                        Positioned(
                          top: 8,
                          right: 8,
                          bottom: 8,
                          width: panelWidth,
                          child: interaction(),
                        )
                      else if (_discussionOpen)
                        Positioned(
                          left: 8,
                          right: 8,
                          bottom: reserve,
                          height: panelHeight,
                          child: interaction(),
                        ),
                      if (landscape && _showLandscapeChrome && !keyboard)
                        Positioned(
                          left: 0,
                          right: 0,
                          bottom: 0,
                          child: _toolbar(),
                        ),
                    ],
                  );
                },
              ),
            ),
          ),
        ),
      ),
    );
  }
}
