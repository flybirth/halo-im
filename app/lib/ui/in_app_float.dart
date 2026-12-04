import 'dart:async';

import 'package:flutter/material.dart';

import '../app_controller.dart';
import '../live/live_float.dart';
import '../meetings/meeting_float.dart';

/// Small in-app windows for a minimized meeting or live watch.
class InAppFloatChips extends StatelessWidget {
  const InAppFloatChips({super.key, required this.app});
  final AppController app;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: app,
    builder: (context, _) {
      final meeting = app.meetingFloat;
      final live = app.liveFloat;
      final extras = <Listenable>[
        if (meeting != null) meeting,
        if (live != null) live,
        if (live != null) live.playback,
        if (live != null) live.cohost,
      ];
      return ListenableBuilder(
        listenable: extras.isEmpty ? app : Listenable.merge(extras),
        builder: (context, _) => Column(
          crossAxisAlignment: CrossAxisAlignment.end,
          mainAxisSize: MainAxisSize.min,
          children: [
            if (meeting != null && meeting.minimized && !meeting.closed) ...[
              _MeetingChip(meeting: meeting),
              const SizedBox(height: 8),
            ],
            if (live != null && live.minimized && !live.closed)
              _LiveChip(app: app, live: live),
          ],
        ),
      );
    },
  );
}

class _MeetingChip extends StatelessWidget {
  const _MeetingChip({required this.meeting});
  final MeetingFloat meeting;

  @override
  Widget build(BuildContext context) {
    return FilledButton.icon(
      onPressed: meeting.present == null
          ? null
          : () => unawaited(meeting.present!()),
      icon: const Icon(Icons.groups_rounded),
      label: const Text('返回会议'),
    );
  }
}

class _LiveChip extends StatelessWidget {
  const _LiveChip({required this.app, required this.live});
  final AppController app;
  final LiveFloat live;

  @override
  Widget build(BuildContext context) {
    final title = '${live.live.snapshot['title'] ?? ''}'.trim();
    return Material(
      elevation: 6,
      color: const Color(0xFF142033),
      borderRadius: BorderRadius.circular(12),
      clipBehavior: Clip.antiAlias,
      child: SizedBox(
        width: 168,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            GestureDetector(
              onTap: live.present == null
                  ? null
                  : () => unawaited(live.present!()),
              child: SizedBox(
                height: 96,
                width: 168,
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    if (live.cohost.joined)
                      const ColoredBox(
                        color: Colors.black,
                        child: Icon(
                          Icons.record_voice_over_outlined,
                          color: Colors.white,
                        ),
                      )
                    else
                      ClipRect(
                        child: FittedBox(
                          fit: BoxFit.cover,
                          child: SizedBox(
                            width: 160,
                            height: 90,
                            child: live.playback.buildView(),
                          ),
                        ),
                      ),
                    const Align(
                      alignment: Alignment.bottomLeft,
                      child: Padding(
                        padding: EdgeInsets.all(6),
                        child: Text(
                          '返回直播',
                          style: TextStyle(color: Colors.white, fontSize: 12),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            Row(
              children: [
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.only(left: 8),
                    child: Text(
                      title.isEmpty ? '直播' : title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(color: Colors.white, fontSize: 12),
                    ),
                  ),
                ),
                Semantics(
                  button: true,
                  label: '关闭直播',
                  child: IconButton(
                    key: const ValueKey('live-float-close'),
                    // This chip sits above the navigator, so a tooltip has no
                    // overlay to attach to and expands without a bound.
                    tooltip: null,
                    style: IconButton.styleFrom(
                      foregroundColor: Colors.white,
                      minimumSize: const Size(36, 36),
                      fixedSize: const Size(36, 36),
                      padding: EdgeInsets.zero,
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    ),
                    onPressed: () {
                      final held = app.liveFloat;
                      if (held == null || !identical(held, live)) return;
                      app.clearLive(held);
                      unawaited(held.disposeSession());
                    },
                    icon: const Icon(Icons.close, size: 18),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
