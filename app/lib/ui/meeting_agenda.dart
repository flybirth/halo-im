import 'package:flutter/material.dart';

import '../meetings/meeting_invitation.dart';
import '../theme.dart';

class MeetingQuickActions extends StatelessWidget {
  const MeetingQuickActions({
    super.key,
    this.onJoin,
    this.onCreate,
    this.onSchedule,
  });
  final VoidCallback? onJoin, onCreate, onSchedule;

  @override
  Widget build(BuildContext context) => Row(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      _action('加入会议', Icons.add_rounded, onJoin, primary: true),
      const SizedBox(width: 12),
      _action('快速开会', Icons.videocam_outlined, onCreate),
      const SizedBox(width: 12),
      _action('预约会议', Icons.calendar_today_outlined, onSchedule),
    ],
  );

  Widget _action(
    String label,
    IconData icon,
    VoidCallback? onTap, {
    bool primary = false,
  }) => Expanded(
    child: Semantics(
      button: true,
      enabled: onTap != null,
      child: Material(
        color: primary && onTap != null ? LinkxTheme.blue : Colors.white,
        borderRadius: BorderRadius.circular(14),
        child: InkWell(
          borderRadius: BorderRadius.circular(14),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 18),
            child: Column(
              children: [
                Icon(
                  icon,
                  size: 27,
                  color: onTap == null
                      ? LinkxTheme.muted
                      : primary
                      ? Colors.white
                      : LinkxTheme.ink,
                ),
                const SizedBox(height: 11),
                Text(
                  label,
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: onTap == null
                        ? LinkxTheme.muted
                        : primary
                        ? Colors.white
                        : LinkxTheme.ink,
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

/// Presentation only: mutations, permissions and confirmations stay with the page.
class MeetingAgendaCard extends StatelessWidget {
  const MeetingAgendaCard({
    super.key,
    required this.invitation,
    this.host = false,
    this.onCopyCode,
    this.onInvite,
    this.onEnter,
    this.onEdit,
    this.onCancel,
  });
  final MeetingInvitation invitation;
  final bool host;
  final VoidCallback? onCopyCode, onInvite, onEnter, onEdit, onCancel;

  @override
  Widget build(BuildContext context) {
    final active = invitation.status == 'active';
    final time = invitation.timeLabel
        .replaceFirst('预约时间：', '')
        .replaceFirst('开始时间：', '')
        .replaceFirst('（北京时间 UTC+8）', ' · 北京时间');
    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.fromLTRB(16, 10, 16, 16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: LinkxTheme.line),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 6,
                height: 6,
                decoration: BoxDecoration(
                  color: active ? const Color(0xff14835b) : LinkxTheme.muted,
                  shape: BoxShape.circle,
                ),
              ),
              const SizedBox(width: 7),
              Expanded(
                child: Text(
                  invitation.statusLabel,
                  style: TextStyle(
                    fontSize: 12,
                    color: active ? const Color(0xff14835b) : LinkxTheme.muted,
                  ),
                ),
              ),
              if (onEdit != null || onCancel != null)
                PopupMenuButton<String>(
                  tooltip: '会议更多操作',
                  icon: const Icon(Icons.more_horiz_rounded, size: 22),
                  onSelected: (value) {
                    if (value == 'edit') onEdit?.call();
                    if (value == 'cancel') onCancel?.call();
                  },
                  itemBuilder: (_) => [
                    if (onEdit != null)
                      const PopupMenuItem(value: 'edit', child: Text('修改预约')),
                    if (onCancel != null)
                      const PopupMenuItem(
                        value: 'cancel',
                        child: Text(
                          '取消预约',
                          style: TextStyle(color: Color(0xffc73838)),
                        ),
                      ),
                  ],
                )
              else
                const SizedBox(height: 40),
            ],
          ),
          Text(
            invitation.title,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              fontSize: 18,
              fontWeight: FontWeight.w600,
              color: LinkxTheme.ink,
            ),
          ),
          if (time.isNotEmpty) ...[
            const SizedBox(height: 10),
            Text(
              time,
              style: const TextStyle(fontSize: 13, color: LinkxTheme.muted),
            ),
          ],
          Row(
            children: [
              Expanded(
                child: Text(
                  '会议号 ${invitation.valid ? invitation.code : '待更新'}',
                  style: const TextStyle(fontSize: 13, color: LinkxTheme.muted),
                ),
              ),
              if (onCopyCode != null)
                IconButton(
                  tooltip: '复制会议号',
                  onPressed: onCopyCode,
                  icon: const Icon(
                    Icons.copy_outlined,
                    size: 16,
                    color: LinkxTheme.muted,
                  ),
                ),
            ],
          ),
          if (invitation.canEnter) ...[
            const SizedBox(height: 4),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton(
                    onPressed: onInvite,
                    child: const Text('邀请'),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: FilledButton(
                    onPressed: onEnter,
                    child: Text(host ? '开始会议' : '进入会议'),
                  ),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}
