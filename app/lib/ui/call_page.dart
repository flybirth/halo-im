import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../app_controller.dart';
import '../calls/call_controller.dart';
import '../core/business_api.dart';
import '../im/social_service.dart';
import 'in_app_float.dart';
import 'shared.dart';
import 'native_media_view.dart';

class CallOverlay extends StatefulWidget {
  const CallOverlay({super.key, required this.app, required this.child});
  final AppController app;
  final Widget child;
  @override
  State<CallOverlay> createState() => _CallOverlayState();
}

class _CallOverlayState extends State<CallOverlay> with WidgetsBindingObserver {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    widget.app.calls.addListener(_interruptLive);
    widget.app.addListener(_interruptLive);
    if (widget.app.calls.presentUi && !widget.app.meetingActive) {
      widget.app.calls.startMonitoring();
    }
  }

  void _interruptLive() {
    final held = widget.app.liveFloat;
    if (held == null || held.closed || !held.minimized) return;
    final busy = widget.app.calls.active || widget.app.meetingActive;
    if (busy) unawaited(held.cohost.yieldToCall());
    unawaited(held.live.interrupted(busy));
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final held = widget.app.liveFloat;
    if (held != null && !held.closed) {
      unawaited(held.live.foreground(state == AppLifecycleState.resumed));
    }
    if (state == AppLifecycleState.resumed &&
        widget.app.calls.presentUi &&
        !widget.app.meetingActive) {
      widget.app.calls.startMonitoring();
    } else if (!widget.app.calls.active) {
      widget.app.calls.stopMonitoring();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    widget.app.calls.removeListener(_interruptLive);
    widget.app.removeListener(_interruptLive);
    widget.app.calls.stopMonitoring();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.app,
    builder: (context, _) {
      final meeting = widget.app.meetingFloat;
      final live = widget.app.liveFloat;
      return ListenableBuilder(
        listenable: Listenable.merge([
          widget.app.calls,
          if (meeting != null) meeting,
          if (live != null) live,
        ]),
        builder: (context, _) {
          final call = widget.app.calls;
          final showCall = call.presentUi && call.active && call.minimized;
          final showMeeting =
              meeting != null && meeting.minimized && !meeting.closed;
          final showLive = live != null && live.minimized && !live.closed;
          return Stack(
            children: [
              widget.child,
              if (call.presentUi && call.active)
                Positioned.fill(
                  child: Offstage(
                    offstage: call.minimized,
                    // The call covers the navigator, so it sits outside that
                    // navigator's overlay. Button tips need an overlay of their own.
                    child: _CallControlOverlay(app: widget.app),
                  ),
                ),
              if (showCall || showMeeting || showLive)
                Positioned(
                  top: 0,
                  right: 12,
                  child: SafeArea(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.end,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (showCall)
                          FilledButton.icon(
                            icon: const Icon(Icons.call),
                            onPressed: () => call.minimize(false),
                            label: Text(
                              '返回通话 ${call.seconds ~/ 60}:${(call.seconds % 60).toString().padLeft(2, '0')}',
                            ),
                          ),
                        if (showCall && (showMeeting || showLive))
                          const SizedBox(height: 8),
                        InAppFloatChips(app: widget.app),
                      ],
                    ),
                  ),
                ),
            ],
          );
        },
      );
    },
  );
}

class _CallControlOverlay extends StatefulWidget {
  const _CallControlOverlay({required this.app});
  final AppController app;

  @override
  State<_CallControlOverlay> createState() => _CallControlOverlayState();
}

class _CallControlOverlayState extends State<_CallControlOverlay> {
  late final OverlayEntry _entry = OverlayEntry(
    builder: (context) => ListenableBuilder(
      listenable: widget.app.calls,
      builder: (context, _) => CallPage(app: widget.app),
    ),
  );

  @override
  Widget build(BuildContext context) => Overlay(initialEntries: [_entry]);
}

class CallPage extends StatelessWidget {
  const CallPage({super.key, required this.app});
  final AppController app;
  @override
  Widget build(BuildContext context) {
    final call = app.calls;
    final status = switch (call.phase) {
      CallPhase.preparing => '正在准备呼叫…',
      CallPhase.calling => '等待对方接听…',
      CallPhase.ringing => call.video ? '邀请你视频通话' : '邀请你语音通话',
      CallPhase.connecting => '正在连接…',
      CallPhase.reconnecting => '网络中断，正在重连…',
      CallPhase.ending => '正在挂断…',
      CallPhase.failed => '通话异常',
      _ =>
        '${call.seconds ~/ 60}:${(call.seconds % 60).toString().padLeft(2, '0')}',
    };
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (popped, _) {
        if (!popped) call.minimize(true);
      },
      child: AnnotatedRegion<SystemUiOverlayStyle>(
        value: SystemUiOverlayStyle.light,
        child: Scaffold(
          backgroundColor: const Color(0xFF06152D),
          body: SafeArea(
            child: LayoutBuilder(
              builder: (context, viewport) => Column(
                children: [
                  Align(
                    alignment: Alignment.topLeft,
                    child: TextButton.icon(
                      style: TextButton.styleFrom(
                        foregroundColor: Colors.white,
                        backgroundColor: const Color(0xB3000000),
                        minimumSize: const Size(48, 48),
                        shape: const StadiumBorder(),
                      ),
                      onPressed: () => call.minimize(true),
                      icon: const Icon(Icons.expand_more, color: Colors.white),
                      label: const Text(
                        '收起通话',
                        style: TextStyle(color: Colors.white),
                      ),
                    ),
                  ),
                  Expanded(
                    child: Stack(
                      children: [
                        // The native video view is drawn above Flutter on iOS.
                        // Keep it in this middle slot so hangup stays below it.
                        if (call.video && call.remoteId.isNotEmpty)
                          Positioned.fill(
                            child: NativeMediaView(
                              key: ValueKey('remote-${call.remoteId}'),
                              media: call.media,
                              userId: call.remoteId,
                            ),
                          ),
                        _CallStage(app: app, status: status),
                      ],
                    ),
                  ),
                  ConstrainedBox(
                    constraints: BoxConstraints(
                      maxHeight: viewport.maxHeight * .6,
                    ),
                    child: SingleChildScrollView(
                      child: DecoratedBox(
                        key: const ValueKey('call-controls-surface'),
                        decoration: BoxDecoration(
                          // Only a live picture needs a scrim. On the waiting or
                          // audio screen the controls share the page background.
                          gradient: call.remoteVideo
                              ? const LinearGradient(
                                  begin: Alignment.topCenter,
                                  end: Alignment.bottomCenter,
                                  colors: [
                                    Color(0x0006152D),
                                    Color(0xE606152D),
                                    Color(0xFF06152D),
                                  ],
                                  stops: [0, .24, 1],
                                )
                              : null,
                        ),
                        child: Padding(
                          padding: const EdgeInsets.fromLTRB(16, 24, 16, 20),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              if (call.error.isNotEmpty)
                                Card(
                                  color: const Color(0xFF591F31),
                                  child: Padding(
                                    padding: const EdgeInsets.all(12),
                                    child: Column(
                                      children: [
                                        Text(
                                          call.error,
                                          style: const TextStyle(
                                            color: Colors.white,
                                          ),
                                        ),
                                        if (call.room.isNotEmpty)
                                          TextButton(
                                            style: TextButton.styleFrom(
                                              foregroundColor: Colors.white,
                                              minimumSize: const Size(48, 48),
                                            ),
                                            onPressed: call.retry,
                                            child: Text(
                                              call.endingFailed
                                                  ? '重试挂断'
                                                  : '重新连接',
                                            ),
                                          ),
                                      ],
                                    ),
                                  ),
                                ),
                              _CallControls(
                                call: call,
                                landscape:
                                    viewport.maxWidth > viewport.maxHeight,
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
      ),
    );
  }
}

class _CallStage extends StatelessWidget {
  const _CallStage({required this.app, required this.status});
  final AppController app;
  final String status;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, size) {
      final call = app.calls;
      final compact = size.maxHeight < 320;
      final previewHeight = (size.maxHeight * .44).clamp(0.0, 160.0);
      final showPreview =
          call.video &&
          ![CallPhase.ringing, CallPhase.preparing].contains(call.phase);
      final peer = Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              UserAvatar(
                name: call.peerName,
                url: app.api.origins.mediaUrl(call.peerAvatar),
                radius: compact ? 32 : 52,
              ),
              SizedBox(height: compact ? 12 : 20),
              Text(
                call.peerName,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.center,
                style: TextStyle(
                  color: Colors.white,
                  fontSize: compact ? 20 : 24,
                ),
              ),
              const SizedBox(height: 12),
              Text(
                status,
                textAlign: TextAlign.center,
                style: const TextStyle(color: Colors.white70),
              ),
              if (call.video && call.phase == CallPhase.connected)
                const Padding(
                  padding: EdgeInsets.only(top: 12),
                  child: Text(
                    '等待对方视频画面',
                    textAlign: TextAlign.center,
                    style: TextStyle(color: Colors.white70),
                  ),
                ),
            ],
          ),
        ),
      );
      final preview = Padding(
        padding: const EdgeInsets.all(12),
        child: SizedBox(
          width: previewHeight * .7,
          height: previewHeight,
          child: ClipRRect(
            borderRadius: BorderRadius.circular(16),
            child: Stack(
              fit: StackFit.expand,
              children: [
                NativeMediaView(
                  key: const ValueKey('local'),
                  media: call.media,
                ),
                if (!call.camera)
                  const ColoredBox(
                    color: Color(0xFF132844),
                    child: Center(
                      child: Icon(Icons.videocam_off, color: Colors.white),
                    ),
                  ),
              ],
            ),
          ),
        ),
      );
      // Keep the identity and local preview separate on short displays instead
      // of letting a fixed video tile cover the name or the action controls.
      if (compact && !call.remoteVideo && showPreview) {
        return Row(
          children: [
            Expanded(child: peer),
            preview,
          ],
        );
      }
      return Stack(
        children: [
          if (!call.remoteVideo) Positioned.fill(child: peer),
          if (showPreview) Align(alignment: Alignment.topRight, child: preview),
        ],
      );
    },
  );
}

class _CallControls extends StatelessWidget {
  const _CallControls({required this.call, required this.landscape});
  final CallController call;
  final bool landscape;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, size) {
      final width = ((size.maxWidth - 24) / 4).clamp(64.0, 108.0);
      Widget control(
        IconData icon,
        String label,
        VoidCallback action, {
        Color? color,
        String? tooltip,
        bool selected = false,
      }) => SizedBox(
        width: width,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            IconButton.filled(
              tooltip: tooltip ?? label,
              isSelected: selected,
              style: IconButton.styleFrom(
                backgroundColor:
                    color ??
                    (selected
                        ? const Color(0xFFE8EEF6)
                        : const Color(0xFF1C2D46)),
                foregroundColor: selected && color == null
                    ? const Color(0xFF06152D)
                    : Colors.white,
                minimumSize: const Size(56, 56),
                side: color == null && !selected
                    ? const BorderSide(color: Color(0x26FFFFFF))
                    : BorderSide.none,
              ),
              onPressed: action,
              icon: Icon(icon),
            ),
            const SizedBox(height: 8),
            ExcludeSemantics(
              child: Text(
                label,
                textAlign: TextAlign.center,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 13,
                  height: 1.35,
                ),
              ),
            ),
          ],
        ),
      );
      if (call.phase == CallPhase.ringing) {
        return Wrap(
          alignment: WrapAlignment.center,
          spacing: 40,
          runSpacing: 16,
          children: [
            control(
              Icons.call_end,
              '拒绝',
              () => unawaited(call.end(reject: true)),
              color: const Color(0xFFEA2553),
            ),
            control(
              call.video ? Icons.videocam : Icons.call,
              '接听',
              () => unawaited(call.accept()),
              color: const Color(0xFF168554),
            ),
          ],
        );
      }
      final actions = [
        control(
          call.muted ? Icons.mic_off : Icons.mic,
          call.muted ? '取消静音' : '静音',
          call.toggleMuted,
          selected: call.muted,
        ),
        control(
          call.speaker ? Icons.volume_up : Icons.hearing,
          call.speaker ? '免提' : '听筒',
          call.toggleSpeaker,
          tooltip: call.speaker ? '切换到听筒' : '切换到免提',
          selected: call.speaker,
        ),
        if (call.video) ...[
          control(
            call.camera ? Icons.videocam : Icons.videocam_off,
            '摄像头',
            call.toggleCamera,
            tooltip: call.camera ? '关闭摄像头' : '开启摄像头',
            selected: !call.camera,
          ),
          control(Icons.cameraswitch, '切换镜头', call.media.switchCamera),
        ],
      ];
      final hangup = control(
        Icons.call_end,
        '挂断',
        () => unawaited(call.end()),
        color: const Color(0xFFEA2553),
      );
      return Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Wrap(
            alignment: WrapAlignment.center,
            spacing: 8,
            runSpacing: 16,
            children: [...actions, if (landscape) hangup],
          ),
          if (!landscape) ...[const SizedBox(height: 20), hangup],
        ],
      );
    },
  );
}

class CallRecordsPage extends StatefulWidget {
  const CallRecordsPage({super.key, required this.app});
  final AppController app;
  @override
  State<CallRecordsPage> createState() => _CallRecordsPageState();
}

class _CallRecordsPageState extends State<CallRecordsPage> {
  int page = 1;
  @override
  Widget build(BuildContext context) => DataPage<Json>(
    key: ValueKey(page),
    title: '通话记录',
    load: () async => objectMap(
      await widget.app.api.get('/front/api/call/records', {
        'page': page,
        'pageSize': 30,
      }),
    ),
    content: (context, data, state) {
      final rows =
          (data['list'] ?? data['records'] ?? data['data'] ?? []) as List;
      return ListView(
        children: [
          for (final row in rows.whereType<Map>())
            ListTile(
              leading: Icon(
                row['call_type'] == 'c100' || row['call_type'] == 100
                    ? Icons.videocam
                    : Icons.call,
              ),
              title: Text(
                '${row['peer_nickname'] ?? row['nickname'] ?? row['peer_name'] ?? '通话'}',
              ),
              subtitle: Text(
                '${row['created_at'] ?? row['create_time'] ?? ''} · ${row['duration'] ?? 0} 秒',
              ),
            ),
          if (rows.isEmpty)
            const SizedBox(height: 220, child: StateMessage('暂无通话记录')),
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              TextButton(
                onPressed: page > 1 ? () => setState(() => page--) : null,
                child: const Text('上一页'),
              ),
              Text('$page'),
              TextButton(
                onPressed: rows.length < 30
                    ? null
                    : () => setState(() => page++),
                child: const Text('下一页'),
              ),
            ],
          ),
        ],
      );
    },
  );
}
