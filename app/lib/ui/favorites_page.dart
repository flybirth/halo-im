import 'package:flutter/material.dart';
import 'package:flutter_openim_sdk/flutter_openim_sdk.dart';

import '../app_controller.dart';
import '../core/business_api.dart';
import '../im/social_service.dart';
import 'conversation_tools.dart';
import 'shared.dart';
import 'social_pages.dart';
import 'message_context_page.dart';
import '../core/api_error.dart';

class FavoritesPage extends StatefulWidget {
  const FavoritesPage({super.key, required this.app});
  final AppController app;
  @override
  State<FavoritesPage> createState() => _FavoritesPageState();
}

class _FavoritesPageState extends State<FavoritesPage> {
  final search = TextEditingController();
  List<Json> rows = [];
  String keyword = '', error = '';
  int page = 0;
  bool busy = false, hasMore = true;
  final deleting = <String>{};
  late final String owner;
  late final int ownerGeneration;
  bool get ownsPage =>
      mounted &&
      owner.isNotEmpty &&
      widget.app.vault.generation == ownerGeneration &&
      widget.app.vault.session?.userId == owner;
  @override
  void initState() {
    super.initState();
    owner = widget.app.vault.session?.userId ?? '';
    ownerGeneration = widget.app.vault.generation;
    _load();
  }

  @override
  void dispose() {
    search.dispose();
    super.dispose();
  }

  Future<void> _load({bool more = false}) async {
    if (!ownsPage || busy || (more && !hasMore)) return;
    final next = more ? page + 1 : 1;
    setState(() {
      busy = true;
      error = '';
    });
    if (!more) keyword = search.text.trim();
    try {
      final data = objectMap(
        await widget.app.api.get('/front/api/favorite/list', {
          'page': next,
          'page_size': 30,
          'keyword': keyword,
        }),
      );
      final records = (data['records'] as List? ?? []).map(objectMap).toList();
      if (!ownsPage) return;
      setState(() {
        rows = more ? [...rows, ...records] : records;
        page = next;
        hasMore = records.length == 30 && rows.length < intValue(data['total']);
      });
    } catch (e) {
      if (ownsPage) setState(() => error = friendlyError(e));
    } finally {
      if (ownsPage) setState(() => busy = false);
    }
  }

  Future<void> _ownedAction(Future<void> Function() action) async {
    if (!ownsPage) return;
    try {
      await action();
    } catch (error) {
      if (mounted && ownsPage) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(friendlyError(error))));
      }
    }
  }

  Future<void> _delete(Json row) async {
    final id = '${row['id']}';
    if (!ownsPage || deleting.contains(id)) return;
    if (!await confirmAction(context, '删除收藏', '仅删除这条收藏，不影响原聊天消息。') ||
        !ownsPage) {
      return;
    }
    setState(() => deleting.add(id));
    await _ownedAction(() async {
      await widget.app.api.post('/front/api/favorite/delete', {
        'id': row['id'],
      });
      if (ownsPage) {
        setState(() => rows.removeWhere((item) => item['id'] == row['id']));
      }
    });
    if (ownsPage) setState(() => deleting.remove(id));
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('我的收藏')),
    body: Column(
      children: [
        Padding(
          padding: const EdgeInsets.all(16),
          child: TextField(
            controller: search,
            onSubmitted: (_) => _load(),
            decoration: InputDecoration(
              hintText: '搜索收藏',
              suffixIcon: IconButton(
                onPressed: busy ? null : _load,
                icon: const Icon(Icons.search),
              ),
            ),
          ),
        ),
        if (busy) const LinearProgressIndicator(),
        if (error.isNotEmpty)
          TextButton(onPressed: _load, child: Text('$error · 重试')),
        Expanded(
          child: RefreshIndicator(
            onRefresh: _load,
            child: ListView(
              physics: const AlwaysScrollableScrollPhysics(),
              padding: const EdgeInsets.symmetric(horizontal: 16),
              children: [
                for (final row in rows)
                  Card(
                    child: Padding(
                      padding: const EdgeInsets.all(16),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            '${row['sender_name'] ?? ''} · ${row['source_conversation_name'] ?? ''}',
                            style: Theme.of(context).textTheme.labelLarge,
                          ),
                          const SizedBox(height: 12),
                          SelectableText('${row['content_summary'] ?? ''}'),
                          Wrap(
                            children: [
                              if (row['message_snapshot'] is Map)
                                TextButton.icon(
                                  icon: const Icon(Icons.manage_search),
                                  label: const Text('查看原消息'),
                                  onPressed: () => _ownedAction(() async {
                                    final source =
                                        '${row['source_conversation_id'] ?? ''}';
                                    if (source.isEmpty) {
                                      throw const ApiError('没有可定位的来源会话');
                                    }
                                    if (widget.app.im.userId != owner) {
                                      throw const ApiError('聊天连接尚未就绪，请稍后重试');
                                    }
                                    final conversations = await widget
                                        .app
                                        .im
                                        .sdk
                                        .conversationManager
                                        .getMultipleConversation(
                                          conversationIDList: [source],
                                        );
                                    if (!ownsPage ||
                                        widget.app.im.userId != owner) {
                                      return;
                                    }
                                    if (conversations.isEmpty) {
                                      throw const ApiError('来源会话尚未同步或已删除');
                                    }
                                    if (context.mounted && ownsPage) {
                                      await openPage(
                                        context,
                                        MessageContextPage(
                                          app: widget.app,
                                          conversation: conversations.first,
                                          message: Message.fromJson(
                                            objectMap(row['message_snapshot']),
                                          ),
                                        ),
                                      );
                                    }
                                  }),
                                ),
                              if (row['message_snapshot'] is Map)
                                TextButton.icon(
                                  icon: const Icon(Icons.forward_outlined),
                                  label: const Text('转发'),
                                  onPressed: () => _ownedAction(() async {
                                    late final Message message;
                                    try {
                                      message = Message.fromJson(
                                        objectMap(row['message_snapshot']),
                                      );
                                    } catch (_) {
                                      throw const ApiError(
                                        '收藏内容无法转发，请从原消息重新收藏',
                                      );
                                    }
                                    await openPage(
                                      context,
                                      ForwardMessagePage(
                                        app: widget.app,
                                        message: message,
                                      ),
                                    );
                                  }),
                                ),
                              TextButton.icon(
                                icon: const Icon(Icons.copy),
                                label: const Text('复制'),
                                onPressed: () => _ownedAction(
                                  () => copyWithFeedback(
                                    context,
                                    '${row['content_summary'] ?? ''}',
                                    successMessage: '收藏内容已复制',
                                  ),
                                ),
                              ),
                              TextButton.icon(
                                icon: const Icon(Icons.delete_outline),
                                label: const Text('删除'),
                                onPressed: deleting.contains('${row['id']}')
                                    ? null
                                    : () => _delete(row),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ),
                if (hasMore && rows.isNotEmpty)
                  TextButton(
                    onPressed: busy ? null : () => _load(more: true),
                    child: const Text('加载更多'),
                  ),
                if (!busy && rows.isEmpty)
                  const SizedBox(
                    height: 240,
                    child: StateMessage('暂无收藏，可在聊天中长按消息收藏'),
                  ),
              ],
            ),
          ),
        ),
      ],
    ),
  );
}

class InvitePage extends StatelessWidget {
  const InvitePage({super.key, required this.app});
  final AppController app;
  @override
  Widget build(BuildContext context) => DataPage<Json>(
    title: '邀请好友',
    load: () async =>
        objectMap(await app.api.get('/front/api/user/invite_info')),
    content: (context, data, state) => ListView(
      padding: const EdgeInsets.all(24),
      children: [
        const Text('我的邀请码'),
        const SizedBox(height: 16),
        SelectableText(
          '${data['invite_code'] ?? ''}',
          style: Theme.of(context).textTheme.headlineMedium,
        ),
        const SizedBox(height: 24),
        FilledButton(
          onPressed: () => copyWithFeedback(
            context,
            '${data['invite_code'] ?? ''}',
            successMessage: '邀请码已复制',
          ),
          child: const Text('复制邀请码'),
        ),
        const SizedBox(height: 16),
        SelectableText('${data['invite_link'] ?? ''}'),
        OutlinedButton(
          onPressed: () => copyWithFeedback(
            context,
            '${data['invite_link'] ?? ''}',
            successMessage: '邀请链接已复制',
          ),
          child: const Text('复制邀请链接'),
        ),
        const SizedBox(height: 24),
        Text('邀请数据', style: Theme.of(context).textTheme.titleMedium),
        Wrap(
          spacing: 12,
          children: [
            for (final metric in const {
              'total': '累计邀请',
              'today': '今日新增',
              'week': '近 7 日',
              'active': '有效用户',
            }.entries)
              Chip(
                label: Text(
                  '${metric.value}：${(data['stats'] as Map?)?[metric.key] ?? (metric.key == 'total' ? data['invited_count'] : 0) ?? 0}',
                ),
              ),
          ],
        ),
        if (data['trend'] is List) ...[
          const SizedBox(height: 16),
          const Text('近 7 日邀请趋势'),
          for (final day in (data['trend'] as List).whereType<Map>())
            ListTile(
              dense: true,
              title: Text('${day['label'] ?? day['date']}'),
              trailing: Text('${day['count'] ?? 0} 人'),
            ),
        ],
        const SizedBox(height: 16),
        const Text('邀请记录'),
        for (final record in (data['records'] as List? ?? []).whereType<Map>())
          ListTile(
            title: Text('${record['nickname'] ?? 'Halo 用户'}'),
            subtitle: Text(
              '${record['registration_no_masked'] ?? ''} · ${record['created_at'] ?? ''}',
            ),
            trailing: Text('${record['status_label'] ?? '有效'}'),
          ),
        if ((data['records'] as List? ?? []).isEmpty)
          const Padding(padding: EdgeInsets.all(16), child: Text('暂无邀请记录')),
      ],
    ),
  );
}
