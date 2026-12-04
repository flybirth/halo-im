import 'package:flutter/material.dart';
import 'package:flutter_openim_sdk/flutter_openim_sdk.dart';

import '../app_controller.dart';
import '../core/api_error.dart';
import '../core/business_api.dart';
import '../im/social_service.dart';
import 'account_page.dart';
import 'chat_page.dart';
import 'shared.dart';

Future<void> openPage(BuildContext context, Widget page) =>
    Navigator.push<void>(
      context,
      MaterialPageRoute<void>(builder: (_) => page),
    );

class UserDetailPage extends StatelessWidget {
  const UserDetailPage({
    super.key,
    required this.app,
    required this.userId,
    this.groupId = '',
  });
  final AppController app;
  final String userId, groupId;
  @override
  Widget build(BuildContext context) {
    final service = SocialService(app);
    return DataPage<Json>(
      title: '用户资料',
      changes: app.im.socialChanges.stream,
      load: () => service.user(userId, groupId: groupId),
      content: (context, info, state) {
        final name = '${info['nickname'] ?? info['username'] ?? '用户'}';
        final friend = info['friend'] == true,
            blocked = info['blocked'] == true;
        final self = info['self'] == true, official = info['official'] == true;
        Future<void> relation(String action, String title) async {
          String reason = '';
          if (action == 'add') {
            final input = await promptText(context, '好友申请', initial: '请求添加为好友');
            if (input == null) return;
            reason = input;
          } else if (!await confirmAction(
            context,
            title,
            '确认对 $name 执行$title？',
          )) {
            return;
          }
          if (!context.mounted) return;
          await state.mutate(
            () => service.changeRelationship(
              userId,
              action,
              groupId: groupId,
              reason: reason,
            ),
          );
        }

        return ListView(
          padding: const EdgeInsets.all(20),
          children: [
            Center(
              child: UserAvatar(
                name: name,
                url: app.api.origins.mediaUrl('${info['avatar'] ?? ''}'),
                radius: 42,
              ),
            ),
            const SizedBox(height: 16),
            Text(
              name,
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.headlineSmall,
            ),
            if (official) const Center(child: Chip(label: Text('官方客服'))),
            ListTile(
              title: const Text('Halo 号'),
              subtitle: SelectableText(
                '${info['registration_no_masked'] ?? '—'}',
              ),
            ),
            if ('${info['signature'] ?? ''}'.isNotEmpty)
              ListTile(
                title: const Text('个性签名'),
                subtitle: Text('${info['signature']}'),
              ),
            if (info['presence'] is Map &&
                enabledValue(info['presence']['visible']))
              ListTile(
                title: Text(
                  enabledValue(info['presence']['is_online']) ? '在线' : '离线',
                ),
              ),
            if (friend && !blocked) ...[
              FilledButton(
                onPressed: () => runAction(context, () async {
                  final conversation = await app.im.conversationFor(userId);
                  if (context.mounted) {
                    await openPage(
                      context,
                      ChatPage(app: app, conversation: conversation),
                    );
                  }
                }),
                child: const Text('发送消息'),
              ),
              if (!official)
                ListTile(
                  title: const Text('修改备注'),
                  subtitle: Text(
                    '${info['remark'] ?? ''}'.trim().isEmpty
                        ? '未设置'
                        : '${info['remark']}',
                  ),
                  trailing: const Icon(Icons.edit_outlined),
                  onTap: () async {
                    final current = '${info['remark'] ?? ''}'.trim();
                    final text = await promptText(
                      context,
                      '好友备注',
                      initial: current,
                      maxLength: 32,
                      allowEmpty: true,
                    );
                    if (text == null || !context.mounted) return;
                    final saved = await state.mutate(
                      () => service.setFriendRemark(
                        userId,
                        text,
                        groupId: groupId,
                      ),
                    );
                    if (saved && context.mounted) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(
                          content: Text(text.isEmpty ? '已清除备注' : '备注已保存'),
                        ),
                      );
                    }
                  },
                ),
            ],
            if (!self && !official) ...[
              if (!friend &&
                  !blocked &&
                  (groupId.isEmpty || enabledValue(info['can_add_from_group'])))
                FilledButton(
                  onPressed: () => relation('add', '添加好友'),
                  child: const Text('添加好友'),
                ),
              if (friend && !blocked)
                ListTile(
                  leading: const Icon(Icons.person_remove_outlined),
                  title: const Text('删除好友'),
                  onTap: () => relation('delete', '删除好友'),
                ),
              ListTile(
                leading: const Icon(Icons.block),
                title: Text(blocked ? '移出黑名单' : '加入黑名单'),
                onTap: () => relation(
                  blocked ? 'unblock' : 'block',
                  blocked ? '移出黑名单' : '加入黑名单',
                ),
              ),
            ],
          ],
        );
      },
    );
  }
}

class BlacklistPage extends StatelessWidget {
  const BlacklistPage({super.key, required this.app});
  final AppController app;
  @override
  Widget build(BuildContext context) => DataPage<List<BlacklistInfo>>(
    title: '黑名单',
    changes: app.im.socialChanges.stream,
    load: () => app.im.sdk.friendshipManager.getBlacklist(),
    content: (context, rows, state) => rows.isEmpty
        ? const StateMessage('黑名单为空')
        : ListView(
            children: [
              for (final row in rows)
                ListTile(
                  leading: UserAvatar(
                    name: row.nickname ?? '',
                    url: app.api.origins.mediaUrl(row.faceURL ?? ''),
                  ),
                  title: Text(row.nickname ?? '用户'),
                  trailing: TextButton(
                    child: const Text('移出'),
                    onPressed: () async {
                      final service = SocialService(app);
                      if (!await confirmAction(
                            context,
                            '移出黑名单',
                            '恢复接收该用户的消息和申请？',
                          ) ||
                          !context.mounted) {
                        return;
                      }
                      await state.mutate(
                        () =>
                            service.changeRelationship(row.userID!, 'unblock'),
                      );
                    },
                  ),
                ),
            ],
          ),
  );
}

class ApplicationsPage extends StatefulWidget {
  const ApplicationsPage({super.key, required this.app});
  final AppController app;
  @override
  State<ApplicationsPage> createState() => _ApplicationsPageState();
}

class _ApplicationsPageState extends State<ApplicationsPage> {
  bool groups = false, sent = false;
  Future<List<Json>> _load() async {
    final im = widget.app.im.sdk;
    if (groups) {
      final rows = sent
          ? await im.groupManager.getGroupApplicationListAsApplicant()
          : await im.groupManager.getGroupApplicationListAsRecipient();
      return rows.map((entry) => entry.toJson()).toList();
    }
    final rows = sent
        ? await im.friendshipManager.getFriendApplicationListAsApplicant()
        : await im.friendshipManager.getFriendApplicationListAsRecipient();
    return rows.map((entry) => entry.toJson()).toList();
  }

  Future<void> _handle(Json row, bool accept) async {
    final im = widget.app.im;
    final generation = widget.app.vault.generation, owner = im.userId;
    final isGroup = groups;
    void requireCurrent() {
      if (!mounted ||
          generation != widget.app.vault.generation ||
          owner != im.userId ||
          !im.ready) {
        throw const ApiError('登录会话已改变，请重新打开申请列表');
      }
    }

    requireCurrent();
    if (intValue(row['handleResult']) != 0 || sent) {
      throw const ApiError('该申请已处理');
    }
    final message = accept ? '已同意' : '已拒绝';
    if (isGroup) {
      final id = '${row['groupID'] ?? ''}', user = '${row['userID'] ?? ''}';
      if (await SocialService(widget.app).groupRole(id) < 60) {
        throw const ApiError('没有群审核权限');
      }
      requireCurrent();
      final fresh = await im.sdk.groupManager
          .getGroupApplicationListAsRecipient();
      requireCurrent();
      if (!fresh.any(
        (item) =>
            item.groupID == id && item.userID == user && item.handleResult == 0,
      )) {
        throw const ApiError('该入群申请已处理，请刷新列表');
      }
      if (accept) {
        await im.sdk.groupManager.acceptGroupApplication(
          groupID: id,
          userID: user,
          handleMsg: message,
        );
      } else {
        await im.sdk.groupManager.refuseGroupApplication(
          groupID: id,
          userID: user,
          handleMsg: message,
        );
      }
    } else {
      final id = '${row['fromUserID'] ?? ''}';
      final fresh = await im.sdk.friendshipManager
          .getFriendApplicationListAsRecipient();
      requireCurrent();
      if (!fresh.any(
        (item) => item.fromUserID == id && item.handleResult == 0,
      )) {
        throw const ApiError('该好友申请已处理，请刷新列表');
      }
      if (accept) {
        await im.sdk.friendshipManager.acceptFriendApplication(
          userID: id,
          handleMsg: message,
        );
      } else {
        await im.sdk.friendshipManager.refuseFriendApplication(
          userID: id,
          handleMsg: message,
        );
      }
    }
    if (generation == widget.app.vault.generation && owner == im.userId) {
      im.socialChanges.add(null);
    }
  }

  @override
  Widget build(BuildContext context) => DataPage<List<Json>>(
    key: ValueKey('$groups/$sent'),
    title: '好友与入群申请',
    changes: widget.app.im.socialChanges.stream,
    load: _load,
    content: (context, rows, state) => Column(
      children: [
        Padding(
          padding: const EdgeInsets.all(12),
          child: SegmentedButton<bool>(
            segments: const [
              ButtonSegment(value: false, label: Text('好友申请')),
              ButtonSegment(value: true, label: Text('入群申请')),
            ],
            selected: {groups},
            onSelectionChanged: (value) =>
                setState(() => groups = value.single),
          ),
        ),
        SwitchListTile(
          title: const Text('我发出的申请'),
          value: sent,
          onChanged: (value) => setState(() => sent = value),
        ),
        Expanded(
          child: rows.isEmpty
              ? const StateMessage('暂无申请')
              : ListView(
                  children: [
                    for (final row in rows)
                      Card(
                        margin: const EdgeInsets.symmetric(
                          horizontal: 16,
                          vertical: 6,
                        ),
                        child: Padding(
                          padding: const EdgeInsets.all(12),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                '${groups
                                    ? row['nickname']
                                    : sent
                                    ? row['toNickname']
                                    : row['fromNickname'] ?? '用户'}',
                                style: Theme.of(context).textTheme.titleMedium,
                              ),
                              if (groups) Text('群聊：${row['groupName'] ?? ''}'),
                              Text('${row['reqMsg'] ?? ''}'),
                              if (intValue(row['handleResult']) != 0 || sent)
                                Text(switch (intValue(row['handleResult'])) {
                                  1 => '已同意',
                                  -1 => '已拒绝',
                                  _ => '待审核',
                                })
                              else
                                Wrap(
                                  spacing: 12,
                                  children: [
                                    OutlinedButton(
                                      onPressed: () async {
                                        if (await confirmAction(
                                              context,
                                              '拒绝申请',
                                              '确认拒绝这条申请？',
                                            ) &&
                                            context.mounted) {
                                          await state.mutate(
                                            () => _handle(row, false),
                                          );
                                        }
                                      },
                                      child: const Text('拒绝'),
                                    ),
                                    FilledButton(
                                      onPressed: () => state.mutate(
                                        () => _handle(row, true),
                                      ),
                                      child: const Text('同意'),
                                    ),
                                  ],
                                ),
                            ],
                          ),
                        ),
                      ),
                  ],
                ),
        ),
      ],
    ),
  );
}

class ChooseContactsPage extends StatefulWidget {
  const ChooseContactsPage({
    super.key,
    required this.app,
    this.initial = const {},
    this.excluded = const {},
  });
  final AppController app;
  final Set<String> initial, excluded;
  @override
  State<ChooseContactsPage> createState() => _ChooseContactsPageState();
}

class _ChooseContactsPageState extends State<ChooseContactsPage> {
  late final selected = {...widget.initial};
  final search = TextEditingController();
  String query = '';
  @override
  void dispose() {
    search.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => DataPage<List<FriendInfo>>(
    title: '选择联系人',
    load: () =>
        widget.app.im.sdk.friendshipManager.getFriendList(filterBlack: true),
    content: (context, rows, state) {
      final filtered = rows.where((row) {
        final id = row.userID ?? row.friendUserID ?? '';
        return id.isNotEmpty &&
            !widget.excluded.contains(id) &&
            !officialService(widget.app.appConfig, id) &&
            '${row.remark ?? ''} ${row.nickname ?? ''}'.toLowerCase().contains(
              query.trim().toLowerCase(),
            );
      }).toList();
      final searchField = Padding(
        padding: const EdgeInsets.all(16),
        child: TextField(
          controller: search,
          onChanged: (value) => setState(() => query = value),
          decoration: InputDecoration(
            prefixIcon: const Icon(Icons.search),
            hintText: '搜索联系人',
            suffixIcon: query.isEmpty
                ? null
                : IconButton(
                    tooltip: '清空搜索',
                    icon: const Icon(Icons.close_rounded),
                    onPressed: () => setState(() {
                      search.clear();
                      query = '';
                    }),
                  ),
          ),
        ),
      );
      Widget contact(BuildContext context, int index) {
        final row = filtered[index], id = row.userID ?? row.friendUserID!;
        return CheckboxListTile(
          value: selected.contains(id),
          title: Text(
            (row.remark ?? '').isNotEmpty ? row.remark! : row.nickname ?? '好友',
          ),
          onChanged: (value) => setState(() {
            if (value == true) {
              selected.add(id);
            } else {
              selected.remove(id);
            }
          }),
        );
      }

      final empty = StateMessage(
        query.trim().isEmpty ? '暂无可选择的联系人' : '没有找到联系人\n试试其他昵称',
      );
      final confirmation = SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: FilledButton(
            onPressed: () => Navigator.pop(context, selected),
            child: Text('确认（${selected.length}）'),
          ),
        ),
      );
      return LayoutBuilder(
        builder: (context, constraints) {
          // With a landscape keyboard, the fixed header/footer can be taller
          // than the remaining viewport. Scroll the whole form in that case.
          if (constraints.maxHeight < 280) {
            return CustomScrollView(
              keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
              slivers: [
                SliverToBoxAdapter(child: searchField),
                if (filtered.isEmpty)
                  SliverToBoxAdapter(child: empty)
                else
                  SliverList.builder(
                    itemCount: filtered.length,
                    itemBuilder: contact,
                  ),
                SliverToBoxAdapter(child: confirmation),
              ],
            );
          }
          return Column(
            children: [
              searchField,
              Expanded(
                child: filtered.isEmpty
                    ? empty
                    : ListView.builder(
                        keyboardDismissBehavior:
                            ScrollViewKeyboardDismissBehavior.onDrag,
                        itemCount: filtered.length,
                        itemBuilder: contact,
                      ),
              ),
              confirmation,
            ],
          );
        },
      );
    },
  );
}

class CreateGroupPage extends StatefulWidget {
  const CreateGroupPage({super.key, required this.app});
  final AppController app;
  @override
  State<CreateGroupPage> createState() => _CreateGroupPageState();
}

class _CreateGroupPageState extends State<CreateGroupPage> {
  final _form = GlobalKey<FormState>();
  final name = TextEditingController();
  Set<String> selected = {};
  bool busy = false;
  @override
  void dispose() {
    name.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (busy || !_form.currentState!.validate()) return;
    FocusScope.of(context).unfocus();
    setState(() => busy = true);
    await runAction(context, () async {
      await widget.app.api.post('/front/api/group/create', {
        'name': name.text.trim(),
        'member_ids': selected.toList(),
      });
      widget.app.im.socialChanges.add(null);
      if (mounted) Navigator.pop(context);
    });
    if (mounted) setState(() => busy = false);
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('创建群组')),
    body: Form(
      key: _form,
      child: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          TextFormField(
            controller: name,
            maxLength: 64,
            enabled: !busy,
            textInputAction: TextInputAction.done,
            autovalidateMode: AutovalidateMode.onUserInteraction,
            validator: (value) =>
                (value ?? '').trim().isEmpty ? '请输入群名称' : null,
            onFieldSubmitted: (_) => _submit(),
            decoration: const InputDecoration(labelText: '群名称'),
          ),
          ListTile(
            title: Text('选择成员（${selected.length}）'),
            trailing: const Icon(Icons.person_add_alt),
            onTap: busy
                ? null
                : () async {
                    final result = await Navigator.push<Set<String>>(
                      context,
                      MaterialPageRoute(
                        builder: (_) => ChooseContactsPage(
                          app: widget.app,
                          initial: selected,
                        ),
                      ),
                    );
                    if (result != null && mounted) {
                      setState(() => selected = result);
                    }
                  },
          ),
          FilledButton(
            onPressed: busy ? null : _submit,
            child: Text(busy ? '创建中…' : '创建群组'),
          ),
        ],
      ),
    ),
  );
}

class JoinGroupPage extends StatefulWidget {
  const JoinGroupPage({super.key, required this.app});
  final AppController app;
  @override
  State<JoinGroupPage> createState() => _JoinGroupPageState();
}

class _JoinGroupPageState extends State<JoinGroupPage> {
  final _form = GlobalKey<FormState>();
  final code = TextEditingController();
  bool busy = false;
  @override
  void dispose() {
    code.dispose();
    super.dispose();
  }

  Future<void> _join() async {
    if (busy || !_form.currentState!.validate()) return;
    FocusScope.of(context).unfocus();
    setState(() => busy = true);
    await runAction(context, () async {
      final result = objectMap(
        await widget.app.api.post('/front/api/group/resolve_invite_code', {
          'invite_code': code.text.trim().toUpperCase(),
        }),
      );
      final id = '${result['group_id'] ?? result['groupID'] ?? ''}';
      if (id.isEmpty) throw const ApiError('群邀请码无效');
      if (!mounted ||
          !await confirmAction(
            context,
            '申请加入群组',
            '加入 ${result['name'] ?? result['group_name'] ?? '该群组'}？是否入群由群规则和审核结果决定。',
          ) ||
          !mounted) {
        return;
      }
      await widget.app.im.sdk.groupManager.joinGroup(
        groupID: id,
        reason: '通过邀请码申请加入群聊',
        joinSource: 4,
      );
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(const SnackBar(content: Text('申请已提交，请查看入群结果')));
        Navigator.pop(context);
      }
    });
    if (mounted) setState(() => busy = false);
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('通过邀请码入群')),
    body: Form(
      key: _form,
      child: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          TextFormField(
            controller: code,
            maxLength: 64,
            enabled: !busy,
            textInputAction: TextInputAction.done,
            textCapitalization: TextCapitalization.characters,
            autocorrect: false,
            autovalidateMode: AutovalidateMode.onUserInteraction,
            validator: (value) =>
                (value ?? '').trim().isEmpty ? '请输入群邀请码' : null,
            onFieldSubmitted: (_) => _join(),
            decoration: const InputDecoration(labelText: '群邀请码'),
          ),
          FilledButton(
            onPressed: busy ? null : _join,
            child: Text(busy ? '处理中…' : '查看并申请加入'),
          ),
        ],
      ),
    ),
  );
}

class GroupInvitePage extends StatelessWidget {
  const GroupInvitePage({super.key, required this.app, required this.groupId});
  final AppController app;
  final String groupId;
  @override
  Widget build(BuildContext context) => DataPage<Json>(
    title: '群邀请',
    load: () async => objectMap(
      await app.api.get('/front/api/group/invite_code', {'group_id': groupId}),
    ),
    content: (context, data, state) => ListView(
      padding: const EdgeInsets.all(24),
      children: [
        const Text('把邀请码发给好友，对方可在通讯录中选择“通过邀请码入群”。'),
        const SizedBox(height: 32),
        SelectableText(
          '${data['invite_code'] ?? ''}',
          textAlign: TextAlign.center,
          style: Theme.of(context).textTheme.headlineMedium,
        ),
        const SizedBox(height: 24),
        FilledButton(
          onPressed: () => copyWithFeedback(
            context,
            '${data['invite_code'] ?? ''}',
            successMessage: '群邀请码已复制',
          ),
          child: const Text('复制邀请码'),
        ),
      ],
    ),
  );
}

Widget reportPage(AppController app, String type, String id) => ApiFormPage(
  app: app,
  title: '提交举报',
  route: '/front/api/report/submit',
  fields: const [
    FormFieldSpec('reason', '举报原因', maxLength: 100, multiline: true),
  ],
  extra: {'target_type': type, 'target_id': id},
);
