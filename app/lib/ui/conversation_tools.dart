import 'package:flutter/material.dart';
import 'package:flutter_openim_sdk/flutter_openim_sdk.dart';

import '../app_controller.dart';
import '../im/chat_controller.dart';
import '../im/message_actions.dart';
import '../im/openim_service.dart';
import '../im/social_service.dart';
import 'group_pages.dart';
import 'shared.dart';
import 'social_pages.dart';
import 'message_context_page.dart';

class ConversationSettingsPage extends StatelessWidget {
  const ConversationSettingsPage({
    super.key,
    required this.app,
    required this.conversation,
  });
  final AppController app;
  final ConversationInfo conversation;
  @override
  Widget build(BuildContext context) => DataPage<ConversationInfo>(
    title: '聊天设置',
    initialData: conversation,
    load: () async {
      final results = await app.im.sdk.conversationManager
          .getMultipleConversation(
            conversationIDList: [conversation.conversationID],
          );
      final current = results.isEmpty ? conversation : results.first;
      final groupId = current.groupID ?? conversation.groupID ?? '';
      if (groupId.isNotEmpty) {
        try {
          await app.im.checkGroupAccess(groupId);
        } catch (_) {}
      }
      return current;
    },
    content: (context, current, state) {
      final groupId = current.groupID ?? conversation.groupID ?? '';
      final userId = current.userID ?? conversation.userID ?? '';
      final group = groupId.isNotEmpty;
      final access = group ? app.im.groupAccess(groupId) : null;
      final departed =
          access == GroupAccessState.left ||
          access == GroupAccessState.dismissed;
      return ListView(
        children: [
          ListTile(
            title: Text(current.showName ?? '聊天'),
            subtitle: Text(group ? '群资料与管理' : '用户资料'),
            leading: UserAvatar(
              name: current.showName ?? '',
              url: app.api.origins.mediaUrl(current.faceURL ?? ''),
            ),
            onTap: !group && userId.isEmpty
                ? null
                : () => openPage(
                    context,
                    group
                        ? GroupDetailPage(app: app, groupId: groupId)
                        : UserDetailPage(app: app, userId: userId),
                  ),
          ),
          SwitchListTile(
            title: const Text('置顶聊天'),
            value: current.isPinned == true,
            onChanged: (value) => state.mutate(
              () =>
                  SocialService(app)
                      .setConversationFlag(current, pinned: value),
            ),
          ),
          SwitchListTile(
            title: const Text('消息免打扰'),
            value: current.recvMsgOpt == 2,
            onChanged: (value) => state.mutate(
              () =>
                  SocialService(app).setConversationFlag(current, muted: value),
            ),
          ),
          ListTile(
            title: const Text('查找聊天记录'),
            leading: const Icon(Icons.search),
            onTap: () => openPage(
              context,
              MessageSearchPage(app: app, conversation: current),
            ),
          ),
          ListTile(
            title: const Text('清空聊天记录'),
            leading: const Icon(Icons.delete_outline),
            onTap: () async {
              if (!await confirmAction(
                    context,
                    '清空聊天记录',
                    '清空当前账号的这个会话记录，无法撤销。确定继续？',
                  ) ||
                  !context.mounted) {
                return;
              }
              await state.mutate(() async {
                await app.im.sdk.conversationManager
                    .clearConversationAndDeleteAllMsg(
                      conversationID: current.conversationID,
                    );
                app.im.invalidations.add(null);
                await app.im.refreshConversations();
              });
            },
          ),
          ListTile(
            title: Text(departed ? '删除会话' : '从会话列表移除'),
            leading: const Icon(Icons.remove_circle_outline),
            onTap: () async {
              var removeForGood = departed;
              if (group && !removeForGood) {
                try {
                  final fresh = await app.im.checkGroupAccess(groupId);
                  removeForGood =
                      fresh == GroupAccessState.left ||
                      fresh == GroupAccessState.dismissed;
                } catch (_) {}
              }
              if (!context.mounted) return;
              if (removeForGood) {
                if (!await confirmAction(
                      context,
                      '删除会话',
                      '删除这个群的聊天记录。之后这个群再有新消息，也不会回到会话列表。',
                    ) ||
                    !context.mounted) {
                  return;
                }
                final success = await state.mutate(() async {
                  await app.im.deleteDepartedGroupConversation(current);
                });
                if (success && context.mounted) Navigator.pop(context);
                return;
              }
              if (!await confirmAction(
                    context,
                    '移除会话',
                    '仅隐藏会话，不删除聊天记录。收到新消息时会重新出现。',
                  ) ||
                  !context.mounted) {
                return;
              }
              final success = await state.mutate(() async {
                await app.im.sdk.conversationManager.hideConversation(
                  conversationID: current.conversationID,
                );
                await app.im.refreshConversations();
              });
              if (success && context.mounted) Navigator.pop(context);
            },
          ),
        ],
      );
    },
  );
}

class ForwardMessagePage extends StatefulWidget {
  const ForwardMessagePage({
    super.key,
    required this.app,
    required this.message,
  });
  final AppController app;
  final Message message;
  @override
  State<ForwardMessagePage> createState() => _ForwardMessagePageState();
}

class _ForwardMessagePageState extends State<ForwardMessagePage> {
  late final MessageActions _actions;
  String query = '';
  bool busy = false;
  @override
  void initState() {
    super.initState();
    _actions = MessageActions(widget.app);
  }

  Future<void> _send(ConversationInfo target) async {
    if (busy) return;
    final actions = _actions;
    if (!await confirmAction(
          context,
          '转发消息',
          '转发给 ${target.showName ?? '此会话'}？',
        ) ||
        !mounted ||
        busy) {
      return;
    }
    setState(() => busy = true);
    await runAction(context, () async {
      await actions.forward(widget.message, target);
      if (mounted) Navigator.pop(context);
    });
    if (mounted) setState(() => busy = false);
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('转发给')),
    body: ListenableBuilder(
      listenable: widget.app.im,
      builder: (context, _) => Column(
        children: [
          if (busy) const LinearProgressIndicator(),
          Padding(
            padding: const EdgeInsets.all(16),
            child: TextField(
              onChanged: (value) => setState(() => query = value),
              decoration: const InputDecoration(
                hintText: '搜索已有会话',
                prefixIcon: Icon(Icons.search),
              ),
            ),
          ),
          Expanded(
            child: ListView(
              children: [
                for (final row in widget.app.im.conversations)
                  if ([1, 3].contains(row.conversationType) &&
                      (row.showName ?? '').toLowerCase().contains(
                        query.toLowerCase(),
                      ))
                    ListTile(
                      title: Text(row.showName ?? '聊天'),
                      onTap: busy ? null : () => _send(row),
                    ),
                if (widget.app.im.hasMore)
                  TextButton(
                    onPressed: busy
                        ? null
                        : () => widget.app.im.refreshConversations(more: true),
                    child: const Text('加载更多会话'),
                  ),
              ],
            ),
          ),
        ],
      ),
    ),
  );
}

class MessageSearchPage extends StatefulWidget {
  const MessageSearchPage({
    super.key,
    required this.app,
    required this.conversation,
  });
  final AppController app;
  final ConversationInfo conversation;
  @override
  State<MessageSearchPage> createState() => _MessageSearchPageState();
}

class _MessageSearchPageState extends State<MessageSearchPage> {
  final input = TextEditingController();
  List<Message> rows = [];
  bool busy = false, more = false;
  int page = 1, type = 0;
  String query = '', error = '';
  @override
  void dispose() {
    input.dispose();
    super.dispose();
  }

  Future<void> _search({bool next = false}) async {
    if (busy) return;
    final nextPage = next ? page + 1 : 1;
    if (!next) query = input.text.trim();
    setState(() {
      busy = true;
      error = '';
    });
    try {
      final result = await widget.app.im.sdk.messageManager.searchLocalMessages(
        conversationID: widget.conversation.conversationID,
        keywordList: query.isEmpty ? [] : [query],
        messageTypeList: type == 0 ? [] : [type],
        pageIndex: nextPage,
        count: 30,
      );
      final found =
          result.searchResultItems
              ?.expand((item) => item.messageList ?? <Message>[])
              .toList() ??
          <Message>[];
      if (!mounted) return;
      setState(() {
        rows = next ? [...rows, ...found] : found;
        page = nextPage;
        more = found.length == 30;
      });
    } catch (e) {
      if (mounted) setState(() => error = friendlyError(e));
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('查找聊天记录')),
    body: Column(
      children: [
        Padding(
          padding: const EdgeInsets.all(16),
          child: TextField(
            controller: input,
            onSubmitted: (_) => _search(),
            decoration: InputDecoration(
              hintText: '搜索关键词',
              suffixIcon: IconButton(
                onPressed: busy ? null : _search,
                icon: const Icon(Icons.search),
              ),
            ),
          ),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: DropdownButton<int>(
            isExpanded: true,
            value: type,
            items: [
              for (final entry in {
                0: '全部消息',
                101: '文字',
                102: '图片',
                103: '语音',
                104: '视频',
                105: '文件',
              }.entries)
                DropdownMenuItem(value: entry.key, child: Text(entry.value)),
            ],
            onChanged: busy
                ? null
                : (value) {
                    setState(() => type = value ?? 0);
                    _search();
                  },
          ),
        ),
        if (busy) const LinearProgressIndicator(),
        if (error.isNotEmpty)
          Padding(padding: const EdgeInsets.all(12), child: Text(error)),
        Expanded(
          child: ListView(
            children: [
              for (final row in rows)
                ListTile(
                  title: Text(
                    messageSummary(row),
                    maxLines: 3,
                    overflow: TextOverflow.ellipsis,
                  ),
                  subtitle: Text(row.senderNickname ?? ''),
                  onTap: () => openPage(
                    context,
                    MessageContextPage(
                      app: widget.app,
                      conversation: widget.conversation,
                      message: row,
                    ),
                  ),
                ),
              if (more)
                TextButton(
                  onPressed: busy ? null : () => _search(next: true),
                  child: const Text('加载更多'),
                ),
              if (!busy && rows.isEmpty)
                const Padding(
                  padding: EdgeInsets.all(32),
                  child: Text('搜索已同步到本机的聊天记录', textAlign: TextAlign.center),
                ),
            ],
          ),
        ),
      ],
    ),
  );
}
