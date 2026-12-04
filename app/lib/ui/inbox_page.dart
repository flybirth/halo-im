import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_openim_sdk/flutter_openim_sdk.dart';

import '../app_controller.dart';
import '../core/business_api.dart';
import '../core/system_realtime.dart';
import '../im/chat_controller.dart';
import '../theme.dart';
import 'chat_page.dart';
import 'shared.dart';
import 'conversation_tools.dart';
import 'social_pages.dart';
import 'system_notice_page.dart';

String conversationTime(int? timestamp, {DateTime? now}) {
  if (timestamp == null || timestamp <= 0) return '';
  final date = DateTime.fromMillisecondsSinceEpoch(timestamp);
  final today = now ?? DateTime.now();
  bool sameDay(DateTime a, DateTime b) =>
      a.year == b.year && a.month == b.month && a.day == b.day;
  if (sameDay(date, today)) {
    return '${date.hour.toString().padLeft(2, '0')}:${date.minute.toString().padLeft(2, '0')}';
  }
  if (sameDay(date, DateTime(today.year, today.month, today.day - 1))) {
    return '昨天';
  }
  return '${date.year == today.year ? '' : '${date.year}/'}${date.month}/${date.day}';
}

class InboxPage extends StatefulWidget {
  const InboxPage({super.key, required this.app});
  final AppController app;
  @override
  State<InboxPage> createState() => _InboxPageState();
}

class _InboxPageState extends State<InboxPage> {
  String query = '';
  bool editing = false, processing = false;
  final selected = <String>{};
  final search = TextEditingController();
  List<ConversationInfo> rows = [];
  List<String>? searchNames;
  Map<String, int> rowIndices = {};
  int revision = -1, ownerEpoch = -1;
  String? owner;
  bool listening = false;
  Object? inboxStatus;
  Json? notice;
  SystemRealtimeClient? _noticeRealtime;
  SystemRealtimeSubscription? _noticeSub;
  bool _noticeStarting = false;

  bool get _showNotice {
    final data = notice;
    if (data == null || editing || query.isNotEmpty) return false;
    return '${data['title'] ?? ''}'.trim().isNotEmpty;
  }

  Future<void> _loadNotice() async {
    try {
      final value = await widget.app.api.get('/front/api/system/notices');
      if (!mounted) return;
      setState(() {
        notice = value is Map ? Map<String, dynamic>.from(value) : null;
      });
    } catch (_) {
      if (mounted) setState(() => notice = null);
    }
  }

  void _watchNotice() {
    final session = widget.app.api.vault.session;
    if (_noticeSub != null ||
        _noticeStarting ||
        session == null ||
        session.token.isEmpty) {
      return;
    }
    _noticeStarting = true;
    final client = _noticeRealtime ??= SystemRealtimeClient(
      api: widget.app.api,
    );
    unawaited(() async {
      try {
        final subscription = await client.subscribeSystem(
          onEvent: (event) {
            if ('${event['type'] ?? ''}' != 'live.notice' || !mounted) return;
            unawaited(_loadNotice());
          },
          onResync: () {
            if (mounted) unawaited(_loadNotice());
          },
        );
        if (!mounted) {
          subscription.dispose();
          return;
        }
        _noticeSub = subscription;
      } catch (_) {
        _noticeSub = null;
      } finally {
        _noticeStarting = false;
      }
    }());
  }

  int get _noticeBadge {
    final data = notice;
    if (data == null) return 0;
    final unread = int.tryParse('${data['unread_count'] ?? 0}') ?? 0;
    final active = int.tryParse('${data['active_count'] ?? 0}') ?? 0;
    return unread + active;
  }

  void _openNotice() {
    if (notice == null) return;
    unawaited(
      openPage(context, SystemNoticeListPage(app: widget.app)).whenComplete(() {
        if (mounted) unawaited(_loadNotice());
      }),
    );
  }

  void _filterRows() {
    final source = widget.app.im.conversations;
    if (query.isEmpty) {
      rows = source;
    } else {
      final names = searchNames ??= [
        for (final item in source) (item.showName ?? '').toLowerCase(),
      ];
      rows = [
        for (var index = 0; index < source.length; index++)
          if (names[index].contains(query)) source[index],
      ];
    }
    rowIndices = {
      for (var index = 0; index < rows.length; index++)
        rows[index].conversationID: index,
    };
  }

  void _syncRows() {
    final im = widget.app.im;
    if (owner != im.userId || ownerEpoch != im.sessionEpoch) {
      owner = im.userId;
      ownerEpoch = im.sessionEpoch;
      revision = -1;
      query = '';
      search.clear();
      selected.clear();
      editing = processing = false;
    }
    if (revision == im.conversationRevision) return;
    revision = im.conversationRevision;
    searchNames = null;
    _filterRows();
    if (selected.isNotEmpty) {
      final available = im.conversations
          .map((item) => item.conversationID)
          .toSet();
      selected.removeWhere((id) => !available.contains(id));
    }
  }

  Object _status() {
    final im = widget.app.im;
    return (
      im.conversationRevision,
      im.userId,
      im.sessionEpoch,
      im.connection,
      im.syncing,
      im.lastError,
      im.hasMore,
    );
  }

  void _imChanged() {
    final next = _status();
    if (!mounted || next == inboxStatus) return;
    setState(() {
      inboxStatus = next;
      _syncRows();
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final visible = TickerMode.valuesOf(context).enabled;
    if (visible == listening) return;
    listening = visible;
    if (visible) {
      widget.app.im.addListener(_imChanged);
      inboxStatus = _status();
      _syncRows();
      unawaited(_loadNotice());
      _watchNotice();
    } else {
      widget.app.im.removeListener(_imChanged);
    }
  }

  @override
  void didUpdateWidget(covariant InboxPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.app == widget.app) return;
    if (listening) {
      oldWidget.app.im.removeListener(_imChanged);
      widget.app.im.addListener(_imChanged);
    }
    revision = -1;
    owner = null;
    _syncRows();
    inboxStatus = _status();
  }

  @override
  void dispose() {
    if (listening) widget.app.im.removeListener(_imChanged);
    _noticeSub?.dispose();
    _noticeRealtime?.dispose();
    search.dispose();
    super.dispose();
  }

  Future<void> _process({required bool delete}) async {
    if (processing || selected.isEmpty) return;
    final im = widget.app.im;
    final owner = im.userId, epoch = im.sessionEpoch;
    final ids = selected.toSet();
    if (delete &&
        !await confirmAction(
          context,
          '删除会话',
          '删除选中的 ${ids.length} 个会话的聊天记录。已经退出或解散的群不会再出现。还在里面的会话，有新消息时会重新出现。',
        )) {
      return;
    }
    if (!mounted ||
        processing ||
        im.userId != owner ||
        im.sessionEpoch != epoch) {
      return;
    }
    setState(() => processing = true);
    await runAction(context, () async {
      final result = await im.processConversations(ids, delete: delete);
      if (!mounted || im.userId != owner || im.sessionEpoch != epoch) return;
      setState(() {
        selected
          ..clear()
          ..addAll(result.failed);
        editing = selected.isNotEmpty;
      });
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            result.failed.isEmpty
                ? (delete ? '会话已删除' : '已标记为已读')
                : '已处理 ${result.completed.length}/${ids.length} 项，未完成项已保留',
          ),
        ),
      );
    });
    if (mounted) setState(() => processing = false);
  }

  void _select(String id) {
    if (processing) return;
    setState(
      () => selected.contains(id) ? selected.remove(id) : selected.add(id),
    );
  }

  Widget _heading(
    BuildContext context,
    String name,
    String time,
  ) => LayoutBuilder(
    builder: (context, constraints) {
      final title = Text(
        name,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: const TextStyle(
          fontWeight: FontWeight.w600,
          fontSize: 16,
          color: LinkxTheme.ink,
        ),
      );
      final timestamp = Text(
        time,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: const TextStyle(fontSize: 11, color: LinkxTheme.muted),
      );
      // Selection controls and larger type reduce the available text column.
      // Keep a readable title instead of squeezing it behind a full-year date.
      if (constraints.maxWidth < 220 &&
          MediaQuery.textScalerOf(context).scale(16) > 20) {
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            title,
            if (time.isNotEmpty) ...[const SizedBox(height: 3), timestamp],
          ],
        );
      }
      return Row(
        children: [
          Expanded(child: title),
          if (time.isNotEmpty) ...[
            const SizedBox(width: 10),
            ConstrainedBox(
              constraints: BoxConstraints(maxWidth: constraints.maxWidth * .45),
              child: timestamp,
            ),
          ],
        ],
      );
    },
  );

  @override
  Widget build(BuildContext context) {
    final im = widget.app.im;
    return ColoredBox(
      color: Colors.white,
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 6, 12, 14),
            child: Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: search,
                    onChanged: (value) {
                      final term = value.trim().toLowerCase();
                      if (term == query) return;
                      setState(() {
                        query = term;
                        _filterRows();
                      });
                    },
                    decoration: InputDecoration(
                      hintText: '搜索会话',
                      prefixIcon: const Icon(Icons.search_rounded, size: 21),
                      fillColor: LinkxTheme.canvas,
                      hintStyle: const TextStyle(
                        color: LinkxTheme.muted,
                        fontSize: 14,
                      ),
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 13,
                      ),
                      enabledBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(12),
                        borderSide: BorderSide.none,
                      ),
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(12),
                        borderSide: BorderSide.none,
                      ),
                    ),
                  ),
                ),
                TextButton(
                  style: TextButton.styleFrom(minimumSize: const Size(56, 48)),
                  onPressed: processing
                      ? null
                      : () => setState(() {
                          editing = !editing;
                          if (!editing) selected.clear();
                        }),
                  child: Text(editing ? '完成' : '编辑'),
                ),
              ],
            ),
          ),
          if (editing)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12),
              child: Wrap(
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: 8,
                children: [
                  TextButton(
                    onPressed: processing
                        ? null
                        : () => setState(() {
                            final ids = rows
                                .map((item) => item.conversationID)
                                .toSet();
                            if (ids.isNotEmpty && selected.containsAll(ids)) {
                              selected.removeAll(ids);
                            } else {
                              selected.addAll(ids);
                            }
                          }),
                    child: Text(
                      rows.isNotEmpty &&
                              rows.every(
                                (item) =>
                                    selected.contains(item.conversationID),
                              )
                          ? '取消全选'
                          : '全选',
                    ),
                  ),
                  Text('已选 ${selected.length}'),
                  TextButton(
                    onPressed: processing || selected.isEmpty
                        ? null
                        : () => _process(delete: false),
                    child: const Text('标记已读'),
                  ),
                  TextButton(
                    onPressed: processing || selected.isEmpty
                        ? null
                        : () => _process(delete: true),
                    child: const Text(
                      '删除',
                      style: TextStyle(color: Colors.red),
                    ),
                  ),
                ],
              ),
            ),
          if (processing) const LinearProgressIndicator(),
          if (im.syncing || im.connection != '已连接')
            Container(
              width: double.infinity,
              margin: const EdgeInsets.fromLTRB(20, 0, 20, 12),
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              decoration: BoxDecoration(
                color: LinkxTheme.canvas,
                borderRadius: BorderRadius.circular(10),
              ),
              child: Row(
                children: [
                  Icon(
                    im.syncing ? Icons.sync_rounded : Icons.wifi_off_rounded,
                    size: 16,
                    color: LinkxTheme.muted,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      im.syncing ? '正在同步消息…' : im.connection,
                      style: const TextStyle(
                        color: LinkxTheme.muted,
                        fontSize: 13,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          if (_showNotice)
            Material(
              color: const Color(0xFFF7F9FC),
              child: InkWell(
                onTap: _openNotice,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(20, 12, 20, 12),
                  child: Row(
                    children: [
                      Container(
                        width: 52,
                        height: 52,
                        alignment: Alignment.center,
                        decoration: BoxDecoration(
                          color: const Color(0xFFE8F0FF),
                          borderRadius: BorderRadius.circular(16),
                        ),
                        child: const Icon(
                          Icons.campaign_outlined,
                          color: LinkxTheme.blue,
                        ),
                      ),
                      const SizedBox(width: 14),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Text(
                              '系统通知',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 16,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            const SizedBox(height: 4),
                            Text(
                              '${notice?['body'] ?? '暂无新通知'}',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontSize: 13,
                                color: LinkxTheme.muted,
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 8),
                      const Icon(
                        Icons.push_pin_rounded,
                        size: 13,
                        color: LinkxTheme.muted,
                        semanticLabel: '置顶',
                      ),
                      if (_noticeBadge > 0) ...[
                        const SizedBox(width: 8),
                        Container(
                          constraints: const BoxConstraints(
                            minWidth: 20,
                            minHeight: 20,
                          ),
                          padding: const EdgeInsets.symmetric(
                            horizontal: 6,
                            vertical: 2,
                          ),
                          decoration: BoxDecoration(
                            color: LinkxTheme.blue,
                            borderRadius: BorderRadius.circular(20),
                          ),
                          child: Text(
                            _noticeBadge > 99 ? '99+' : '$_noticeBadge',
                            textAlign: TextAlign.center,
                            style: const TextStyle(
                              fontSize: 10,
                              fontWeight: FontWeight.w600,
                              color: Colors.white,
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            ),
          Expanded(
            child: RefreshIndicator(
              onRefresh: () async {
                await widget.app.reloadMessages();
                await _loadNotice();
              },
              child: ListView.separated(
                key: const PageStorageKey('conversation-list'),
                keyboardDismissBehavior:
                    ScrollViewKeyboardDismissBehavior.onDrag,
                physics: const AlwaysScrollableScrollPhysics(),
                itemCount: rows.length + 1,
                findItemIndexCallback: (key) =>
                    key is ValueKey<String> ? rowIndices[key.value] : null,
                separatorBuilder: (_, _) => const Divider(
                  height: 1,
                  indent: 88,
                  endIndent: 20,
                  color: LinkxTheme.line,
                ),
                itemBuilder: (context, index) {
                  if (index == rows.length) {
                    if (im.lastError != null) {
                      return SizedBox(
                        height: 220,
                        child: StateMessage(
                          im.lastError!,
                          retry: () {
                            widget.app.reloadMessages();
                          },
                        ),
                      );
                    }
                    if (rows.isEmpty) {
                      return Padding(
                        padding: const EdgeInsets.fromLTRB(32, 66, 32, 40),
                        child: Column(
                          children: [
                            Container(
                              width: 68,
                              height: 68,
                              decoration: BoxDecoration(
                                color: LinkxTheme.canvas,
                                borderRadius: BorderRadius.circular(22),
                              ),
                              child: const Icon(
                                Icons.forum_outlined,
                                size: 30,
                                color: LinkxTheme.muted,
                              ),
                            ),
                            const SizedBox(height: 18),
                            Text(
                              query.isEmpty ? '还没有会话' : '未找到相关会话',
                              style: const TextStyle(
                                fontSize: 18,
                                fontWeight: FontWeight.w600,
                                color: LinkxTheme.ink,
                              ),
                            ),
                            const SizedBox(height: 8),
                            Text(
                              query.isEmpty
                                  ? '从通讯录选择好友，开启第一段对话'
                                  : '试试好友或群聊的其他名称',
                              textAlign: TextAlign.center,
                              style: const TextStyle(
                                color: LinkxTheme.muted,
                                height: 1.6,
                                fontSize: 13,
                              ),
                            ),
                          ],
                        ),
                      );
                    }
                    return im.hasMore && query.isEmpty
                        ? TextButton(
                            onPressed: () =>
                                im.refreshConversations(more: true),
                            child: const Text('加载更多'),
                          )
                        : const SizedBox(height: 24);
                  }
                  final item = rows[index];
                  return Material(
                    key: ValueKey(item.conversationID),
                    color: item.isPinned == true
                        ? const Color(0xFFF7F9FC)
                        : Colors.white,
                    child: InkWell(
                      onTap: processing
                          ? null
                          : editing
                          ? () => _select(item.conversationID)
                          : () => Navigator.push(
                              context,
                              MaterialPageRoute<void>(
                                builder: (_) => ChatPage(
                                  app: widget.app,
                                  conversation: item,
                                ),
                              ),
                            ),
                      onLongPress: processing
                          ? null
                          : editing
                          ? () => _select(item.conversationID)
                          : () => openPage(
                              context,
                              ConversationSettingsPage(
                                app: widget.app,
                                conversation: item,
                              ),
                            ),
                      child: Padding(
                        padding: EdgeInsets.fromLTRB(
                          editing ? 8 : 20,
                          15,
                          20,
                          15,
                        ),
                        child: Row(
                          children: [
                            if (editing)
                              Checkbox(
                                value: selected.contains(item.conversationID),
                                onChanged: processing
                                    ? null
                                    : (_) => _select(item.conversationID),
                              ),
                            UserAvatar(
                              name: item.showName ?? '',
                              url: widget.app.api.origins.mediaUrl(
                                item.faceURL ?? '',
                              ),
                              radius: 26,
                            ),
                            const SizedBox(width: 14),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  _heading(
                                    context,
                                    item.showName ?? '聊天',
                                    conversationTime(item.latestMsgSendTime),
                                  ),
                                  const SizedBox(height: 6),
                                  Row(
                                    children: [
                                      Expanded(
                                        child: Text(
                                          (item.draftText ?? '').isNotEmpty
                                              ? '[草稿] ${item.draftText}'
                                              : '${item.unreadCount > 0 && [1, 2, 3].contains(item.groupAtType) ? '[有人@我] ' : ''}${messageSummary(item.latestMsg, selfUserId: widget.app.im.userId)}',
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: TextStyle(
                                            fontSize: 13,
                                            color:
                                                (item.draftText ?? '')
                                                    .isNotEmpty
                                                ? const Color(0xFFD66B40)
                                                : LinkxTheme.muted,
                                          ),
                                        ),
                                      ),
                                      if (item.recvMsgOpt == 2) ...[
                                        const SizedBox(width: 6),
                                        const Icon(
                                          Icons.notifications_off_outlined,
                                          size: 15,
                                          color: LinkxTheme.muted,
                                        ),
                                      ] else if (item.isPinned == true) ...[
                                        const SizedBox(width: 6),
                                        const Icon(
                                          Icons.push_pin_rounded,
                                          size: 13,
                                          color: LinkxTheme.muted,
                                          semanticLabel: '置顶',
                                        ),
                                      ],
                                      if (item.unreadCount > 0) ...[
                                        const SizedBox(width: 8),
                                        Container(
                                          constraints: const BoxConstraints(
                                            minWidth: 20,
                                            minHeight: 20,
                                          ),
                                          padding: const EdgeInsets.symmetric(
                                            horizontal: 6,
                                            vertical: 2,
                                          ),
                                          decoration: BoxDecoration(
                                            color: item.recvMsgOpt == 2
                                                ? const Color(0xFFBAC3D0)
                                                : LinkxTheme.blue,
                                            borderRadius: BorderRadius.circular(
                                              20,
                                            ),
                                          ),
                                          child: Text(
                                            item.unreadCount > 99
                                                ? '99+'
                                                : '${item.unreadCount}',
                                            textAlign: TextAlign.center,
                                            style: const TextStyle(
                                              fontSize: 10,
                                              fontWeight: FontWeight.w600,
                                              color: Colors.white,
                                            ),
                                          ),
                                        ),
                                      ],
                                    ],
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  );
                },
              ),
            ),
          ),
        ],
      ),
    );
  }
}
