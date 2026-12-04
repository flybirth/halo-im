import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../app_controller.dart' show friendlyError;
import '../core/business_api.dart';
import '../im/social_service.dart' show intValue;
import '../theme.dart';

/// Layout only: never owns, starts, pauses or replaces a meeting media session.
/// The stage remains at one stable element position while the discussion opens,
/// the keyboard changes size, or the device rotates.
class MeetingInCallWorkspace extends StatefulWidget {
  const MeetingInCallWorkspace({
    super.key,
    required this.stage,
    required this.messages,
    required this.userId,
    required this.onSend,
    required this.controls,
    this.ended = false,
    this.syncError = '',
  });
  final Widget stage;
  final List<Json> messages;
  final String userId, syncError;
  final bool ended;
  final Future<void> Function(String text) onSend;
  final Widget Function(bool discussionOpen, int unread, VoidCallback toggle)
  controls;

  @override
  State<MeetingInCallWorkspace> createState() => MeetingInCallWorkspaceState();
}

class MeetingInCallWorkspaceState extends State<MeetingInCallWorkspace> {
  final _draft = TextEditingController();
  final _focus = FocusNode();
  final _scroll = ScrollController();
  bool _open = false, _sending = false;
  bool _dragging = false;
  double _portraitFraction = .5, _keyboardFraction = .66;
  double _dragHeight = 0;
  int _cursor = 0, _unread = 0;
  String _sendError = '';
  bool get discussionOpen => _open;
  bool get _nearLatest => !_scroll.hasClients || _scroll.offset <= 40;

  @override
  void initState() {
    super.initState();
    _cursor = widget.messages.fold(
      0,
      (value, row) => math.max(value, intValue(row['id'])),
    );
    _scroll.addListener(_readAtLatest);
  }

  @override
  void didUpdateWidget(covariant MeetingInCallWorkspace oldWidget) {
    super.didUpdateWidget(oldWidget);
    for (final row in widget.messages) {
      if (intValue(row['id']) > _cursor &&
          '${row['user_id'] ?? ''}' != widget.userId) {
        _unread++;
      }
    }
    _cursor = widget.messages.fold(
      _cursor,
      (value, row) => math.max(value, intValue(row['id'])),
    );
    if (_open && _nearLatest) {
      _unread = 0;
      _showLatest();
    }
    if (widget.ended) _focus.unfocus();
  }

  @override
  void dispose() {
    _draft.dispose();
    _focus.dispose();
    _scroll.dispose();
    super.dispose();
  }

  void _readAtLatest() {
    if (_open && _unread > 0 && _nearLatest) setState(() => _unread = 0);
  }

  bool closeDiscussion() {
    if (!_open) return false;
    _focus.unfocus();
    setState(() {
      _open = false;
      _dragging = false;
    });
    return true;
  }

  void _toggle() {
    if (closeDiscussion()) return;
    setState(() {
      _open = true;
      _unread = 0;
    });
    _showLatest();
  }

  void _showLatest() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _open && _scroll.hasClients) _scroll.jumpTo(0);
    });
  }

  Future<void> _send() async {
    final text = _draft.text;
    if (_sending || widget.ended || text.trim().isEmpty) return;
    setState(() {
      _sending = true;
      _sendError = '';
    });
    try {
      await widget.onSend(text);
      if (!mounted) return;
      if (widget.ended) return;
      if (_draft.text == text) _draft.clear();
      _unread = 0;
      _showLatest();
    } catch (error) {
      if (mounted) setState(() => _sendError = friendlyError(error));
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  @override
  Widget build(BuildContext context) => Column(
    children: [
      Expanded(
        child: LayoutBuilder(
          builder: (context, constraints) {
            final wide = constraints.maxWidth >= 600;
            final keyboard = MediaQuery.viewInsetsOf(context).bottom > 0;
            final panelWidth = math.min(360.0, constraints.maxWidth * .43);
            // Always reserve a visible slice of the stage, including with the
            // keyboard up. Dragging changes geometry only, never media state.
            final maxHeight =
                constraints.maxHeight -
                math.min(96.0, constraints.maxHeight * .28);
            final minHeight = math.min(176.0, maxHeight);
            final panelHeight =
                (constraints.maxHeight *
                        (keyboard ? _keyboardFraction : _portraitFraction))
                    .clamp(minHeight, maxHeight);
            void resize(double height) {
              final fraction =
                  height.clamp(minHeight, maxHeight) /
                  math.max(1, constraints.maxHeight);
              setState(() {
                if (keyboard) {
                  _keyboardFraction = fraction;
                } else {
                  _portraitFraction = fraction;
                }
              });
            }

            final reducedMotion =
                MediaQuery.disableAnimationsOf(context) ||
                MediaQuery.accessibleNavigationOf(context);
            return TweenAnimationBuilder<double>(
              key: const ValueKey('meeting-discussion-transition'),
              duration: reducedMotion || _dragging
                  ? Duration.zero
                  : const Duration(milliseconds: 180),
              curve: Curves.easeOutCubic,
              tween: Tween(end: _open ? 1.0 : 0.0),
              builder: (context, reveal, _) => Stack(
                fit: StackFit.expand,
                clipBehavior: Clip.hardEdge,
                children: [
                  Positioned(
                    key: const ValueKey('meeting-stage-position'),
                    left: 0,
                    top: 0,
                    right: wide ? panelWidth * reveal : 0,
                    bottom: wide ? 0 : panelHeight * reveal,
                    child: widget.stage,
                  ),
                  if (_open || reveal > 0)
                    Positioned(
                      key: const ValueKey('meeting-discussion-position'),
                      right: wide ? -panelWidth * (1 - reveal) : 0,
                      bottom: wide ? 0 : -panelHeight * (1 - reveal),
                      top: wide ? 0 : null,
                      left: wide ? null : 0,
                      width: wide ? panelWidth : null,
                      height: wide ? null : panelHeight,
                      child: IgnorePointer(
                        ignoring: !_open,
                        child: ExcludeSemantics(
                          excluding: !_open,
                          child: _discussion(
                            context,
                            wide: wide,
                            resizeHandle: wide
                                ? null
                                : Semantics(
                                    label: '调整讨论高度',
                                    value:
                                        '${(panelHeight / math.max(1, constraints.maxHeight) * 100).round()}%',
                                    increasedValue: '展开更多讨论',
                                    decreasedValue: '查看更多视频',
                                    onIncrease: () => resize(panelHeight + 72),
                                    onDecrease: () => resize(panelHeight - 72),
                                    child: GestureDetector(
                                      key: const ValueKey(
                                        'meeting-discussion-resize',
                                      ),
                                      behavior: HitTestBehavior.opaque,
                                      onVerticalDragStart: (_) => setState(() {
                                        _dragging = true;
                                        _dragHeight = panelHeight;
                                      }),
                                      onVerticalDragUpdate: (details) {
                                        _dragHeight -= details.delta.dy;
                                        resize(_dragHeight);
                                      },
                                      onVerticalDragEnd: (_) {
                                        if (_dragHeight < minHeight - 44) {
                                          closeDiscussion();
                                        } else {
                                          setState(() => _dragging = false);
                                        }
                                      },
                                      onVerticalDragCancel: () =>
                                          setState(() => _dragging = false),
                                      child: SizedBox(
                                        height: math.max(
                                          44,
                                          MediaQuery.textScalerOf(context)
                                                      .scale(14) *
                                                  1.5 +
                                              8,
                                        ),
                                        child: Column(
                                          mainAxisAlignment:
                                              MainAxisAlignment.center,
                                          crossAxisAlignment:
                                              CrossAxisAlignment.start,
                                          children: const [
                                            SizedBox(
                                              width: 28,
                                              height: 3,
                                              child: ColoredBox(
                                                color: Color(0xFFBDC3CC),
                                              ),
                                            ),
                                            SizedBox(height: 5),
                                            Text(
                                              '会中讨论',
                                              style: TextStyle(
                                                fontWeight: FontWeight.w600,
                                                fontSize: 14,
                                              ),
                                            ),
                                          ],
                                        ),
                                      ),
                                    ),
                                  ),
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            );
          },
        ),
      ),
      widget.controls(_open, _unread, _toggle),
    ],
  );

  Widget _discussion(
    BuildContext context, {
    required bool wide,
    Widget? resizeHandle,
  }) => DecoratedBox(
    decoration: const BoxDecoration(
      color: Colors.white,
      border: Border(
        top: BorderSide(color: LinkxTheme.line),
        left: BorderSide(color: LinkxTheme.line),
      ),
    ),
    child: LayoutBuilder(
      builder: (context, constraints) {
        final compact = constraints.maxHeight < 190;
        final headingHeight = math.max(
          48.0,
          MediaQuery.textScalerOf(context).scale(14) * 1.5 + 12,
        );
        final showHeading = constraints.maxHeight >= headingHeight + 90;
        final error = _sendError.isNotEmpty ? _sendError : widget.syncError;
        final rows = widget.messages.toList()
          ..sort((a, b) => intValue(b['id']).compareTo(intValue(a['id'])));
        return Column(
          children: [
            if (showHeading)
              SizedBox(
                height: headingHeight,
                child: Padding(
                  padding: const EdgeInsets.only(left: 16, right: 4),
                  child: Row(
                    children: [
                      Expanded(
                        child:
                            resizeHandle ??
                            const Text(
                              '会中讨论',
                              style: TextStyle(
                                fontWeight: FontWeight.w600,
                                fontSize: 14,
                              ),
                            ),
                      ),
                      IconButton(
                        tooltip: '收起讨论',
                        onPressed: closeDiscussion,
                        icon: Icon(
                          wide
                              ? Icons.chevron_right
                              : Icons.keyboard_arrow_down,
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
            if (error.isNotEmpty && !compact)
              Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 4,
                ),
                child: Text(
                  error,
                  style: const TextStyle(
                    fontSize: 12,
                    color: Color(0xFFB42318),
                  ),
                ),
              ),
            Expanded(
              child: Stack(
                children: [
                  if (rows.isEmpty)
                    Center(
                      child: Text(
                        widget.ended ? '会议已结束' : '说点什么，一起交流',
                        style: const TextStyle(
                          color: LinkxTheme.muted,
                          fontSize: 13,
                        ),
                      ),
                    )
                  else
                    ListView.builder(
                      key: const ValueKey('meeting-discussion-list'),
                      controller: _scroll,
                      reverse: true,
                      padding: const EdgeInsets.fromLTRB(14, 4, 14, 8),
                      itemCount: rows.length,
                      itemBuilder: (context, index) => _message(rows[index]),
                    ),
                  if (_unread > 0)
                    Positioned(
                      bottom: 4,
                      right: 12,
                      child: TextButton.icon(
                        onPressed: () {
                          setState(() => _unread = 0);
                          _showLatest();
                        },
                        icon: const Icon(Icons.arrow_downward, size: 16),
                        label: Text('$_unread 条新讨论'),
                        style: TextButton.styleFrom(
                          backgroundColor: Colors.white,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(6),
                          ),
                          minimumSize: const Size(48, 44),
                          padding: const EdgeInsets.symmetric(horizontal: 12),
                        ),
                      ),
                    ),
                ],
              ),
            ),
            if (error.isNotEmpty && compact)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12),
                child: Text(
                  error,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 11,
                    color: Color(0xFFB42318),
                  ),
                ),
              ),
            Padding(
              padding: EdgeInsets.fromLTRB(
                12,
                compact ? 2 : 8,
                8,
                compact ? 4 : 10,
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Expanded(
                    child: TextField(
                      key: const ValueKey('meeting-discussion-input'),
                      controller: _draft,
                      focusNode: _focus,
                      enabled: !widget.ended,
                      minLines: 1,
                      maxLines: compact ? 1 : 3,
                      maxLength: 500,
                      maxLengthEnforcement:
                          MaxLengthEnforcement.truncateAfterCompositionEnds,
                      textInputAction: TextInputAction.newline,
                      decoration: InputDecoration(
                        hintText: widget.ended ? '会议已结束' : '发送给所有人',
                        counterText: '',
                        filled: true,
                        fillColor: const Color(0xFFF3F4F6),
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(6),
                          borderSide: BorderSide.none,
                        ),
                        enabledBorder: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(6),
                          borderSide: BorderSide.none,
                        ),
                        focusedBorder: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(6),
                          borderSide: BorderSide.none,
                        ),
                        constraints: const BoxConstraints(minHeight: 44),
                        contentPadding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 10,
                        ),
                      ),
                      style: const TextStyle(fontSize: 14),
                    ),
                  ),
                  const SizedBox(width: 6),
                  ValueListenableBuilder<TextEditingValue>(
                    valueListenable: _draft,
                    builder: (context, value, _) => IconButton.filled(
                      tooltip: _sending ? '正在发送' : '发送讨论',
                      style: IconButton.styleFrom(
                        minimumSize: const Size(44, 44),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(6),
                        ),
                      ),
                      onPressed:
                          _sending || widget.ended || value.text.trim().isEmpty
                          ? null
                          : _send,
                      icon: _sending
                          ? const SizedBox(
                              width: 18,
                              height: 18,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Icon(Icons.arrow_upward, size: 22),
                    ),
                  ),
                ],
              ),
            ),
          ],
        );
      },
    ),
  );

  Widget _message(Json row) {
    final own = '${row['user_id'] ?? ''}' == widget.userId;
    return Padding(
      key: ValueKey('discussion:${row['id']}'),
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            own ? '我' : '${row['user_name'] ?? '参会人'}',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(color: LinkxTheme.muted, fontSize: 11),
          ),
          const SizedBox(height: 4),
          Text(
            '${row['content'] ?? ''}',
            style: const TextStyle(
              fontSize: 14,
              height: 1.45,
              color: Color(0xFF303641),
            ),
          ),
        ],
      ),
    );
  }
}

class MeetingControlButton extends StatelessWidget {
  const MeetingControlButton({
    super.key,
    required this.label,
    required this.icon,
    this.onPressed,
    this.selected = false,
    this.destructive = false,
    this.unread = 0,
  });
  final String label;
  final IconData icon;
  final VoidCallback? onPressed;
  final bool selected, destructive;
  final int unread;
  @override
  Widget build(BuildContext context) {
    final color = onPressed == null
        ? const Color(0xFF69717C)
        : destructive
        ? const Color(0xFFFF807B)
        : const Color(0xFFF2F4F7);
    return Expanded(
      child: Semantics(
        button: true,
        enabled: onPressed != null,
        onTap: onPressed,
        selected: selected,
        label: unread > 0 ? '$label，$unread 条未读' : label,
        excludeSemantics: true,
        child: Tooltip(
          message: label,
          child: InkWell(
            onTap: onPressed,
            borderRadius: BorderRadius.circular(6),
            child: SizedBox(
              height: math.max(
                64,
                MediaQuery.textScalerOf(context).scale(11) * 1.5 + 40,
              ),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Badge(
                    isLabelVisible: unread > 0,
                    label: Text(unread > 99 ? '99+' : '$unread'),
                    child: Container(
                      width: 36,
                      height: 28,
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        color: selected
                            ? const Color(0xFF343B46)
                            : Colors.transparent,
                        borderRadius: BorderRadius.circular(4),
                      ),
                      child: Icon(icon, color: color, size: 23),
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 11, color: color),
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
