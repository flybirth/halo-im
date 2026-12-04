import 'package:flutter/material.dart';
import 'package:flutter_openim_sdk/flutter_openim_sdk.dart';

import '../app_controller.dart';
import '../im/group_message_service.dart';
import 'shared.dart';

class GroupReadPage extends StatefulWidget {
  const GroupReadPage({
    super.key,
    required this.app,
    required this.message,
    required this.conversation,
    required this.onStatus,
  });
  final AppController app;
  final Message message;
  final ConversationInfo conversation;
  final void Function(GroupReadStatus) onStatus;
  @override
  State<GroupReadPage> createState() => _GroupReadPageState();
}

class _GroupReadPageState extends State<GroupReadPage> {
  GroupReadStatus? status;
  final members = <String, GroupMembersInfo>{};
  int tab = 0, page = 0, _generation = 0;
  bool loading = false;
  String error = '';
  late final _sessionGeneration = widget.app.vault.generation;
  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    ++_generation;
    super.dispose();
  }

  List<String> get ids => status == null
      ? []
      : tab == 0
      ? status!.readIds
      : status!.unreadIds;

  Future<void> _load({bool refresh = true}) async {
    final generation = ++_generation,
        sessionGeneration = widget.app.vault.generation;
    setState(() {
      loading = true;
      error = '';
    });
    try {
      if (sessionGeneration != _sessionGeneration) {
        status = null;
        members.clear();
        error = '登录状态已改变，请重新进入聊天';
        return;
      }
      if (refresh) {
        final fresh = await GroupMessageService(widget.app)
            .readStatus(widget.message, widget.conversation);
        if (!mounted ||
            generation != _generation ||
            sessionGeneration != widget.app.vault.generation) {
          return;
        }
        status = fresh;
        page = 0;
        members.clear();
        widget.onStatus(fresh);
      }
      final visible = ids.skip(page * 20).take(20).toList();
      if (visible.isNotEmpty) {
        final rows = await widget.app.im.sdk.groupManager.getGroupMembersInfo(
          groupID: widget.conversation.groupID!,
          userIDList: visible,
        );
        if (!mounted ||
            generation != _generation ||
            sessionGeneration != widget.app.vault.generation) {
          return;
        }
        for (final member in rows) {
          if (member.groupID == widget.conversation.groupID &&
              visible.contains(member.userID)) {
            members[member.userID!] = member;
          }
        }
      }
    } catch (e) {
      if (mounted && generation == _generation) error = friendlyError(e);
    } finally {
      if (mounted && generation == _generation) setState(() => loading = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: const Text('消息阅读情况'),
      actions: [
        IconButton(
          onPressed: loading ? null : _load,
          tooltip: '刷新',
          icon: const Icon(Icons.refresh),
        ),
      ],
    ),
    body: Column(
      children: [
        if (loading) const LinearProgressIndicator(),
        Padding(
          padding: const EdgeInsets.all(16),
          child: SegmentedButton<int>(
            segments: [
              ButtonSegment(
                value: 0,
                label: Text('已读 ${status?.readCount ?? 0}'),
              ),
              ButtonSegment(
                value: 1,
                label: Text('未读 ${status?.unreadCount ?? 0}'),
              ),
            ],
            selected: {tab},
            onSelectionChanged: loading
                ? null
                : (value) {
                    setState(() {
                      tab = value.first;
                      page = 0;
                    });
                    _load(refresh: false);
                  },
          ),
        ),
        if (error.isNotEmpty)
          Padding(padding: const EdgeInsets.all(12), child: Text(error)),
        Expanded(
          child: ids.isEmpty
              ? Center(
                  child: Text(
                    loading
                        ? '正在同步阅读情况…'
                        : status == null
                        ? '阅读情况尚未获取'
                        : '暂无成员',
                  ),
                )
              : ListView(
                  children: [
                    for (final id in ids.skip(page * 20).take(20))
                      ListTile(
                        leading: UserAvatar(
                          name: members[id]?.nickname ?? id,
                          url: widget.app.api.origins.mediaUrl(
                            members[id]?.faceURL ?? '',
                          ),
                          radius: 20,
                        ),
                        title: Text(members[id]?.nickname ?? id),
                        subtitle: Text(id),
                      ),
                  ],
                ),
        ),
        if (ids.length > 20)
          SafeArea(
            top: false,
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                TextButton(
                  onPressed: loading || page == 0
                      ? null
                      : () {
                          setState(() => page--);
                          _load(refresh: false);
                        },
                  child: const Text('上一页'),
                ),
                Text('${page + 1} / ${(ids.length / 20).ceil()}'),
                TextButton(
                  onPressed: loading || (page + 1) * 20 >= ids.length
                      ? null
                      : () {
                          setState(() => page++);
                          _load(refresh: false);
                        },
                  child: const Text('下一页'),
                ),
              ],
            ),
          ),
      ],
    ),
  );
}
