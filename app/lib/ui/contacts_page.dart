import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_openim_sdk/flutter_openim_sdk.dart';

import '../app_controller.dart';
import '../im/social_service.dart';
import '../theme.dart';
import 'chat_page.dart';
import 'shared.dart';
import 'social_pages.dart';
import 'group_pages.dart';

class ContactsPage extends StatefulWidget {
  const ContactsPage({super.key, required this.app});
  final AppController app;
  @override
  State<ContactsPage> createState() => _ContactsPageState();
}

class _ContactsPageState extends State<ContactsPage> {
  List<FriendInfo> friends = [];
  List<GroupInfo> groups = [];
  String? error;
  bool loading = true;
  bool showGroups = false;
  String query = '';
  List<Object> visibleRows = [];
  List<String> friendSearch = [], groupSearch = [];
  final search = TextEditingController();
  StreamSubscription<void>? subscription;
  Timer? refreshDebounce;
  Future<void>? pendingLoad;
  bool refreshQueued = false;
  int request = 0;
  @override
  void initState() {
    super.initState();
    widget.app.im.addListener(_scheduleLoad);
    _load();
    subscription = widget.app.im.socialChanges.stream.listen(
      (_) => _scheduleLoad(),
    );
  }

  @override
  void dispose() {
    request++;
    refreshDebounce?.cancel();
    subscription?.cancel();
    widget.app.im.removeListener(_scheduleLoad);
    search.dispose();
    super.dispose();
  }

  // Native SDK events commonly arrive in bursts. Keep one request in flight
  // and one trailing refresh, instead of re-reading the entire address book
  // for every friend/group notification.
  void _scheduleLoad() {
    if (!mounted) return;
    if (pendingLoad != null) {
      refreshQueued = true;
      return;
    }
    refreshDebounce?.cancel();
    refreshDebounce = Timer(const Duration(milliseconds: 180), _load);
  }

  Future<void> _load() {
    refreshDebounce?.cancel();
    if (pendingLoad != null) return pendingLoad!;
    final operation = _fetch();
    pendingLoad = operation;
    return operation.whenComplete(() {
      pendingLoad = null;
      if (refreshQueued && mounted) {
        refreshQueued = false;
        _scheduleLoad();
      }
    });
  }

  void _filterRows() {
    final term = query.toLowerCase();
    final source = showGroups ? groups : friends;
    final terms = showGroups ? groupSearch : friendSearch;
    visibleRows = term.isEmpty
        ? source
        : [
            for (var index = 0; index < source.length; index++)
              if (terms[index].contains(term)) source[index],
          ];
  }

  Future<void> _fetch() async {
    final current = ++request;
    final generation = widget.app.vault.generation;
    final userId = widget.app.vault.session?.userId;
    bool currentRequest() =>
        mounted &&
        current == request &&
        widget.app.vault.generation == generation &&
        widget.app.vault.session?.userId == userId;
    setState(() {
      loading = true;
      error = null;
    });
    try {
      final im = widget.app.im;
      if (!im.ready) {
        final waiting =
            im.lastError == null &&
            (im.connection == '连接中' || im.connection == '连接中断，正在重连');
        if (waiting) {
          final deadline = DateTime.now().add(const Duration(seconds: 12));
          while (!im.ready &&
              im.lastError == null &&
              DateTime.now().isBefore(deadline)) {
            await Future<void>.delayed(const Duration(milliseconds: 200));
            if (!currentRequest()) return;
          }
        }
        if (!im.ready) {
          if (!currentRequest()) return;
          error = im.lastError ?? '消息还没有连上，请下拉重试';
          friends = [];
          groups = [];
          friendSearch = [];
          groupSearch = [];
          _filterRows();
          if (currentRequest()) setState(() => loading = false);
          return;
        }
      }
      final results = await Future.wait([
        widget.app.im.sdk.friendshipManager.getFriendList(),
        widget.app.im.sdk.groupManager.getJoinedGroupList(),
      ]).timeout(const Duration(seconds: 12));
      if (!currentRequest()) return;
      friends = (results[0] as List).cast<FriendInfo>();
      groups = (results[1] as List).cast<GroupInfo>();
      friendSearch = [
        for (final friend in friends)
          '${friend.remark ?? ''} ${friend.nickname ?? ''}'.toLowerCase(),
      ];
      groupSearch = [
        for (final group in groups) (group.groupName ?? '').toLowerCase(),
      ];
      _filterRows();
    } catch (e) {
      if (currentRequest()) error = friendlyError(e);
    }
    if (currentRequest()) setState(() => loading = false);
  }

  Future<void> _open(String? id, bool group) async {
    if (id == null || id.isEmpty) return;
    await runAction(context, () async {
      final conversation = await widget.app.im.conversationFor(
        id,
        group: group,
      );
      if (mounted) {
        await Navigator.push(
          context,
          MaterialPageRoute<void>(
            builder: (_) =>
                ChatPage(app: widget.app, conversation: conversation),
          ),
        );
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final rows = visibleRows;
    return RefreshIndicator(
      onRefresh: _load,
      child: CustomScrollView(
        key: const PageStorageKey('contacts-scroll'),
        keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
        physics: const AlwaysScrollableScrollPhysics(),
        slivers: [
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
            sliver: SliverToBoxAdapter(
              child: Column(
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: TextField(
                          controller: search,
                          onChanged: (value) => setState(() {
                            query = value.trim();
                            _filterRows();
                          }),
                          decoration: InputDecoration(
                            hintText: '搜索好友或群组',
                            prefixIcon: const Icon(
                              Icons.search_rounded,
                              size: 21,
                            ),
                            suffixIcon: query.isEmpty
                                ? null
                                : IconButton(
                                    tooltip: '清空搜索',
                                    onPressed: () {
                                      search.clear();
                                      setState(() {
                                        query = '';
                                        _filterRows();
                                      });
                                    },
                                    icon: const Icon(
                                      Icons.close_rounded,
                                      size: 18,
                                    ),
                                  ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      IconButton.filledTonal(
                        tooltip: '添加好友',
                        onPressed: () =>
                            openPage(context, SearchUserPage(app: widget.app)),
                        icon: const Icon(Icons.person_add_alt_1_outlined),
                      ),
                    ],
                  ),
                  const SizedBox(height: 16),
                  Material(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(18),
                    clipBehavior: Clip.antiAlias,
                    child: ListTile(
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: 16,
                        vertical: 6,
                      ),
                      leading: Container(
                        width: 42,
                        height: 42,
                        decoration: BoxDecoration(
                          color: const Color(0xFFEAF0FF),
                          borderRadius: BorderRadius.circular(13),
                        ),
                        child: const Icon(
                          Icons.mark_email_unread_outlined,
                          color: LinkxTheme.blue,
                          size: 21,
                        ),
                      ),
                      title: const Text(
                        '好友与群申请',
                        style: TextStyle(fontWeight: FontWeight.w600),
                      ),
                      subtitle: const Text(
                        '查看好友请求与入群申请',
                        style: TextStyle(fontSize: 12),
                      ),
                      trailing: const Icon(
                        Icons.chevron_right_rounded,
                        color: LinkxTheme.muted,
                        size: 20,
                      ),
                      onTap: () =>
                          openPage(context, ApplicationsPage(app: widget.app)),
                    ),
                  ),
                  const SizedBox(height: 20),
                  Row(
                    children: [
                      Expanded(
                        child: SegmentedButton<bool>(
                          showSelectedIcon: false,
                          segments: [
                            ButtonSegment(
                              value: false,
                              label: Text('好友 ${friends.length}'),
                            ),
                            ButtonSegment(
                              value: true,
                              label: Text('群组 ${groups.length}'),
                            ),
                          ],
                          selected: {showGroups},
                          onSelectionChanged: (selection) => setState(() {
                            showGroups = selection.single;
                            _filterRows();
                          }),
                        ),
                      ),
                      PopupMenuButton<String>(
                        tooltip: '联系人操作',
                        icon: const Icon(Icons.more_horiz_rounded),
                        onSelected: (value) =>
                            openPage(context, switch (value) {
                              'create' => CreateGroupPage(app: widget.app),
                              'join' => JoinGroupPage(app: widget.app),
                              _ => BlacklistPage(app: widget.app),
                            }),
                        itemBuilder: (_) => const [
                          PopupMenuItem(value: 'create', child: Text('创建群组')),
                          PopupMenuItem(value: 'join', child: Text('通过邀请码入群')),
                          PopupMenuItem(value: 'black', child: Text('黑名单')),
                        ],
                      ),
                    ],
                  ),
                  if (loading)
                    const Padding(
                      padding: EdgeInsets.only(top: 12),
                      child: LinearProgressIndicator(minHeight: 2),
                    ),
                  if (error != null && rows.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(top: 12),
                      child: Row(
                        children: [
                          const Icon(
                            Icons.cloud_off_outlined,
                            color: LinkxTheme.muted,
                            size: 18,
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              '暂时无法刷新，已保留现有列表',
                              style: Theme.of(context).textTheme.bodySmall,
                            ),
                          ),
                          TextButton(onPressed: _load, child: const Text('重试')),
                        ],
                      ),
                    ),
                ],
              ),
            ),
          ),
          if (rows.isEmpty)
            SliverFillRemaining(
              hasScrollBody: false,
              child: loading
                  ? const Center(
                      child: SizedBox(
                        width: 28,
                        height: 28,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      ),
                    )
                  : error != null
                  ? StateMessage('通讯录暂时无法加载\n$error', retry: _load)
                  : Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        StateMessage(
                          query.isNotEmpty
                              ? '没有找到匹配结果\n试试其他昵称或群名称'
                              : showGroups
                              ? '还没有加入群组\n和伙伴们开启群聊'
                              : '还没有好友\n添加一位朋友，开启第一段对话',
                        ),
                        if (query.isEmpty)
                          Padding(
                            padding: const EdgeInsets.only(bottom: 32),
                            child: OutlinedButton.icon(
                              onPressed: () => openPage(
                                context,
                                showGroups
                                    ? JoinGroupPage(app: widget.app)
                                    : SearchUserPage(app: widget.app),
                              ),
                              icon: Icon(
                                showGroups
                                    ? Icons.group_add_outlined
                                    : Icons.person_add_alt_outlined,
                                size: 18,
                              ),
                              label: Text(showGroups ? '加入群组' : '添加好友'),
                            ),
                          ),
                      ],
                    ),
            )
          else
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
              sliver: SliverList.builder(
                itemCount: rows.length,
                itemBuilder: (context, index) {
                  final row = rows[index];
                  final friend = row is FriendInfo ? row : null;
                  final group = row is GroupInfo ? row : null;
                  final name = friend != null
                      ? ((friend.remark ?? '').isNotEmpty
                            ? friend.remark!
                            : friend.nickname ?? '好友')
                      : group?.groupName ?? '群组';
                  final id =
                      friend?.userID ?? friend?.friendUserID ?? group?.groupID;
                  return Material(
                    color: Colors.white,
                    borderRadius: BorderRadius.vertical(
                      top: index == 0 ? const Radius.circular(18) : Radius.zero,
                      bottom: index == rows.length - 1
                          ? const Radius.circular(18)
                          : Radius.zero,
                    ),
                    clipBehavior: Clip.antiAlias,
                    child: Column(
                      children: [
                        ListTile(
                          contentPadding: const EdgeInsets.symmetric(
                            horizontal: 16,
                            vertical: 6,
                          ),
                          leading: UserAvatar(
                            name: name,
                            url: widget.app.api.origins.mediaUrl(
                              friend?.faceURL ?? group?.faceURL ?? '',
                            ),
                          ),
                          title: Text(
                            name,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontWeight: FontWeight.w500),
                          ),
                          subtitle: group == null
                              ? ((friend?.remark ?? '').isNotEmpty
                                    ? Text(
                                        friend?.nickname ?? '',
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                      )
                                    : null)
                              : Text('${group.memberCount ?? 0} 位成员'),
                          trailing: const Icon(
                            Icons.chevron_right_rounded,
                            size: 18,
                            color: LinkxTheme.muted,
                          ),
                          onTap: () {
                            if (id == null || id.isEmpty) return;
                            if (group != null) {
                              _open(id, true);
                            } else {
                              openPage(
                                context,
                                UserDetailPage(app: widget.app, userId: id),
                              );
                            }
                          },
                          onLongPress: group == null || id == null
                              ? null
                              : () => openPage(
                                  context,
                                  GroupDetailPage(app: widget.app, groupId: id),
                                ),
                        ),
                        if (index < rows.length - 1)
                          const Divider(height: 1, indent: 80, endIndent: 16),
                      ],
                    ),
                  );
                },
              ),
            ),
        ],
      ),
    );
  }
}

class SearchUserPage extends StatefulWidget {
  const SearchUserPage({super.key, required this.app});
  final AppController app;
  @override
  State<SearchUserPage> createState() => _SearchUserPageState();
}

class _SearchUserPageState extends State<SearchUserPage> {
  final input = TextEditingController();
  List<Map<String, dynamic>> rows = [];
  String? error;
  String? queryError;
  bool busy = false;
  bool searched = false;
  final pending = <String>{};
  final requested = <String>{};
  @override
  void dispose() {
    input.dispose();
    super.dispose();
  }

  Future<void> _search() async {
    if (busy) return;
    if (input.text.trim().isEmpty) {
      setState(() => queryError = '请输入 Halo 号或昵称');
      return;
    }
    FocusScope.of(context).unfocus();
    setState(() {
      busy = true;
      searched = true;
      error = null;
      queryError = null;
    });
    try {
      final result = await widget.app.api.get('/front/api/user/search', {
        'keyword': input.text.trim(),
        'page': 1,
        'page_size': 20,
      });
      final list = result is Map ? result['data'] : null;
      if (mounted) {
        rows = list is List
            ? list
                  .whereType<Map>()
                  .map((row) => Map<String, dynamic>.from(row))
                  .toList()
            : [];
      }
    } catch (e) {
      error = friendlyError(e);
    }
    if (mounted) setState(() => busy = false);
  }

  Future<void> _add(Map<String, dynamic> user) async {
    final id = user['user_id']?.toString() ?? '';
    if (id.isEmpty || pending.contains(id) || requested.contains(id)) return;
    final service = SocialService(widget.app);
    setState(() => pending.add(id));
    try {
      final confirmed = await confirmAction(
        context,
        '添加好友',
        '向 ${user['nickname'] ?? user['username'] ?? '该用户'} 发送好友申请？',
      );
      if (!confirmed || !mounted) return;
      await runAction(context, () async {
        await service.changeRelationship(id, 'add', reason: '请求添加为好友');
        if (mounted) setState(() => requested.add(id));
      });
    } finally {
      if (mounted) setState(() => pending.remove(id));
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('添加好友')),
    body: Column(
      children: [
        Padding(
          padding: const EdgeInsets.all(16),
          child: TextField(
            controller: input,
            enabled: !busy,
            textInputAction: TextInputAction.search,
            onSubmitted: (_) => _search(),
            onChanged: (_) {
              if (queryError != null) setState(() => queryError = null);
            },
            decoration: InputDecoration(
              hintText: '输入 Halo 号或昵称',
              errorText: queryError,
              suffixIcon: IconButton(
                tooltip: '搜索',
                onPressed: busy ? null : _search,
                icon: const Icon(Icons.search),
              ),
            ),
          ),
        ),
        if (busy) const LinearProgressIndicator(),
        Expanded(
          child: error != null
              ? StateMessage(error!, retry: _search)
              : rows.isEmpty
              ? StateMessage(
                  searched
                      ? '没有找到该用户\n请检查 Halo 号或尝试其他昵称'
                      : '通过 Halo 号或昵称寻找朋友\n发送申请后，等待对方确认',
                )
              : ListView.builder(
                  itemCount: rows.length,
                  itemBuilder: (context, index) {
                    final row = rows[index];
                    final id = row['user_id']?.toString() ?? '';
                    final name = (row['nickname'] ?? row['username'] ?? '用户')
                        .toString();
                    return ListTile(
                      leading: UserAvatar(
                        name: name,
                        url: widget.app.api.origins.mediaUrl(
                          row['avatar']?.toString() ?? '',
                        ),
                      ),
                      title: Text(name),
                      subtitle: Text(
                        'Halo号：${row['registration_no_masked'] ?? '—'}',
                      ),
                      trailing: id == widget.app.im.userId
                          ? const Text('我')
                          : TextButton(
                              onPressed:
                                  pending.contains(id) || requested.contains(id)
                                  ? null
                                  : () => _add(row),
                              child: Text(
                                requested.contains(id) ? '已申请' : '添加',
                              ),
                            ),
                    );
                  },
                ),
        ),
      ],
    ),
  );
}
