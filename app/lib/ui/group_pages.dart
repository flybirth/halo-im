import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';

import '../app_controller.dart';
import '../core/api_error.dart';
import '../core/business_api.dart';
import '../im/social_service.dart';
import 'shared.dart';
import 'social_pages.dart';

class GroupDetailPage extends StatelessWidget {
  const GroupDetailPage({super.key, required this.app, required this.groupId});
  final AppController app;
  final String groupId;
  @override
  Widget build(BuildContext context) {
    final service = SocialService(app);
    return DataPage<Json>(
      title: '群资料与管理',
      changes: app.im.socialChanges.stream,
      load: () async {
        final role = await service.groupRole(groupId);
        final myNickname = await service.ownGroupNickname(groupId);
        final groups = await app.im.sdk.groupManager.getGroupsInfo(
          groupIDList: [groupId],
        );
        if (groups.isEmpty) throw const ApiError('群信息不存在');
        final business = objectMap(
          await app.api.get('/front/api/group/detail', {'group_id': groupId}),
        )..remove('invite_code');
        return {
          ...groups.first.toJson(),
          'business': business,
          'myRole': role,
          'myNickname': myNickname,
        };
      },
      content: (context, group, state) {
        final role = intValue(group['myRole']),
            business = objectMap(group['business']);
        Future<void> textSetting(
          String title,
          String action,
          String key,
          String initial, {
          bool empty = false,
          int max = 64,
          int lines = 1,
        }) async {
          final text = await promptText(
            context,
            title,
            initial: initial,
            allowEmpty: empty,
            maxLength: max,
            lines: lines,
          );
          if (text == null || !context.mounted) return;
          await state.mutate(
            () => service.groupAction(groupId, action, {key: text}),
          );
        }

        return ListView(
          padding: const EdgeInsets.all(16),
          children: [
            ListTile(
              leading: UserAvatar(
                name: '${group['groupName'] ?? '群聊'}',
                url: app.api.origins.mediaUrl('${group['faceURL'] ?? ''}'),
              ),
              title: Text('${group['groupName'] ?? '群聊'}'),
              subtitle: Text(
                '${group['memberCount'] ?? 0} 位成员 · ${role == 100
                    ? '群主'
                    : role >= 60
                    ? '管理员'
                    : '成员'}',
              ),
            ),
            ListTile(
              title: const Text('群成员'),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => openPage(
                context,
                GroupMembersPage(app: app, groupId: groupId),
              ),
            ),
            ListTile(
              title: const Text('群邀请码'),
              trailing: const Icon(Icons.qr_code),
              onTap: () => openPage(
                context,
                GroupInvitePage(app: app, groupId: groupId),
              ),
            ),
            ListTile(
              title: const Text('邀请好友'),
              trailing: const Icon(Icons.person_add_alt),
              onTap: () async {
                final ids = await Navigator.push<Set<String>>(
                  context,
                  MaterialPageRoute(
                    builder: (_) => ChooseContactsPage(app: app),
                  ),
                );
                if (ids == null || ids.isEmpty || !context.mounted) return;
                await state.mutate(() => service.inviteMembers(groupId, ids));
              },
            ),
            ListTile(
              title: const Text('我在本群的昵称'),
              subtitle: Text(
                '${group['myNickname'] ?? ''}'.trim().isEmpty
                    ? '未设置'
                    : '${group['myNickname']}',
              ),
              onTap: () async {
                final current = '${group['myNickname'] ?? ''}'.trim();
                final text = await promptText(
                  context,
                  '群昵称',
                  initial: current,
                  maxLength: 32,
                  allowEmpty: true,
                );
                if (text == null || !context.mounted) return;
                final saved = await state.mutate(
                  () => service.setGroupNickname(groupId, text),
                );
                if (saved && context.mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(
                      content: Text(text.isEmpty ? '已清除群昵称' : '群昵称已保存'),
                    ),
                  );
                }
              },
            ),
            ListTile(
              title: const Text('群公告'),
              subtitle: Text('${group['notification'] ?? '暂无公告'}'),
              onTap: role < 60
                  ? null
                  : () => textSetting(
                      '编辑群公告',
                      'announcement',
                      'announcement',
                      '${group['notification'] ?? ''}',
                      empty: true,
                      max: 2000,
                      lines: 5,
                    ),
            ),
            if (role >= 60) ...[
              const Divider(),
              ListTile(
                title: const Text('更换群头像'),
                onTap: () => state.mutate(() async {
                  final freshRole = await service.groupRole(groupId);
                  if (freshRole < 60) throw const ApiError('仅群主和管理员可以修改群头像');
                  final image = await ImagePicker().pickImage(
                    source: ImageSource.gallery,
                    maxWidth: 1600,
                    maxHeight: 1600,
                    imageQuality: 88,
                  );
                  if (image == null) return;
                  await service.setGroupAvatar(groupId, image.path);
                }),
              ),
              ListTile(
                title: const Text('修改群名称'),
                onTap: () => textSetting(
                  '修改群名称',
                  'update_name',
                  'name',
                  '${group['groupName'] ?? ''}',
                ),
              ),
              SwitchListTile(
                title: const Text('全员禁言'),
                value: intValue(group['status']) == 3,
                onChanged: (value) => state.mutate(
                  () => service.groupAction(groupId, 'set_all_mute', {
                    'is_muted': value,
                  }),
                ),
              ),
              SwitchListTile(
                title: const Text('允许通过群成员添加好友'),
                value: business.containsKey('allow_member_friend_add')
                    ? enabledValue(business['allow_member_friend_add'])
                    : intValue(group['applyMemberFriend']) != 1,
                onChanged: (value) => state.mutate(
                  () => service.groupAction(groupId, 'set_member_friend_add', {
                    'allow': value ? 1 : 0,
                  }),
                ),
              ),
              ListTile(
                title: const Text('入群方式'),
                subtitle: DropdownButton<int>(
                  isExpanded: true,
                  value: business.containsKey('join_approval')
                      ? intValue(business['join_approval']).clamp(0, 2)
                      : switch (intValue(group['needVerification'])) {
                          2 => 0,
                          1 => 1,
                          _ => 2,
                        },
                  items: const [
                    DropdownMenuItem(value: 0, child: Text('允许直接加入')),
                    DropdownMenuItem(value: 1, child: Text('需要管理员审核')),
                    DropdownMenuItem(value: 2, child: Text('禁止主动申请')),
                  ],
                  onChanged: (value) {
                    if (value != null) {
                      state.mutate(
                        () => service.groupAction(
                          groupId,
                          'set_join_approval',
                          {'join_mode': value},
                        ),
                      );
                    }
                  },
                ),
              ),
              ListTile(
                title: const Text('入群申请'),
                onTap: () => openPage(context, ApplicationsPage(app: app)),
              ),
            ],
            const Divider(),
            ListTile(
              title: Text(
                role == 100 ? '解散群组' : '退出群组',
                style: const TextStyle(color: Colors.red),
              ),
              onTap: () async {
                if (!await confirmAction(
                      context,
                      role == 100 ? '解散群组' : '退出群组',
                      role == 100 ? '解散后所有成员将离开群组，此操作不可撤销。' : '确认退出该群组？',
                    ) ||
                    !context.mounted) {
                  return;
                }
                final success = await state.mutate(() async {
                  final currentRole = await service.groupRole(groupId);
                  if (role == 100) {
                    await service.groupAction(groupId, 'dissolve', {});
                  } else {
                    if (currentRole == 100) throw const ApiError('群主请先转让群组');
                    await app.im.quitGroup(groupId);
                    app.im.socialChanges.add(null);
                  }
                });
                if (success && context.mounted) Navigator.pop(context);
              },
            ),
          ],
        );
      },
    );
  }
}

class GroupMembersPage extends StatefulWidget {
  const GroupMembersPage({super.key, required this.app, required this.groupId});
  final AppController app;
  final String groupId;
  @override
  State<GroupMembersPage> createState() => _GroupMembersPageState();
}

class _GroupMembersPageState extends State<GroupMembersPage> {
  int page = 1;
  String query = '';
  Future<Json> _load() async {
    final role = await SocialService(widget.app).groupRole(widget.groupId);
    final data = objectMap(
      await widget.app.api.get('/front/api/group/members', {
        'group_id': widget.groupId,
        'page': page,
        'page_size': 50,
      }),
    );
    return {...data, 'myRole': role};
  }

  Future<void> _manage(Json row, DataPageState<Json> state) async {
    final id = '${row['im_user_id'] ?? ''}';
    if (id.isEmpty) return;
    await runAction(context, () async {
      final service = SocialService(widget.app);
      final role = await service.groupRole(widget.groupId);
      final entries = await widget.app.im.sdk.groupManager.getGroupMembersInfo(
        groupID: widget.groupId,
        userIDList: [id],
      );
      if (entries.isEmpty ||
          !canManageGroupMember(
            role,
            entries.first.roleLevel ?? 0,
            self: id == widget.app.im.userId,
          )) {
        throw const ApiError('没有管理此成员的权限');
      }
      if (!mounted) return;
      final muted =
          (entries.first.muteEndTime ?? 0) >
          DateTime.now().millisecondsSinceEpoch ~/ 1000;
      final action = await showModalBottomSheet<String>(
        context: context,
        showDragHandle: true,
        builder: (sheet) => SafeArea(
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                for (final entry in <String, String>{
                  if (muted)
                    'unmute': '解除禁言'
                  else ...{
                    'mute600': '禁言 10 分钟',
                    'mute3600': '禁言 1 小时',
                    'mute86400': '禁言 24 小时',
                  },
                  'remove': '移出群聊',
                  if (role == 100) ...{
                    'admin': entries.first.roleLevel == 60 ? '取消管理员' : '设为管理员',
                    'transfer': '转让群主',
                  },
                }.entries)
                  ListTile(
                    title: Text(entry.value),
                    onTap: () => Navigator.pop(sheet, entry.key),
                  ),
              ],
            ),
          ),
        ),
      );
      if (action == null || !mounted) return;
      if (!await confirmAction(context, '确认成员管理操作', '确认执行所选操作？权限会再次校验。') ||
          !mounted) {
        return;
      }
      await state.mutate(() async {
        final fields = <String, dynamic>{'user_id': id};
        if (action.startsWith('mute') || action == 'unmute') {
          await service.groupAction(widget.groupId, 'set_member_mute', {
            ...fields,
            'is_muted': action != 'unmute',
            'muted_seconds': action == 'unmute'
                ? 0
                : int.parse(action.substring(4)),
          });
        } else if (action == 'remove') {
          await service.groupAction(widget.groupId, 'remove_member', fields);
        } else if (action == 'admin') {
          await service.groupAction(widget.groupId, 'set_admin', {
            ...fields,
            'is_admin': entries.first.roleLevel == 60 ? 0 : 1,
          });
        } else if (action == 'transfer') {
          await service.groupAction(widget.groupId, 'transfer_owner', fields);
        }
      });
    });
  }

  @override
  Widget build(BuildContext context) => DataPage<Json>(
    key: ValueKey(page),
    title: '群成员',
    load: _load,
    changes: widget.app.im.socialChanges.stream,
    content: (context, data, state) {
      final restricted =
          !data.containsKey('member_friend_add_disabled') ||
          enabledValue(data['member_friend_add_disabled']);
      final rows = (data['data'] as List? ?? [])
          .whereType<Map>()
          .map(objectMap)
          .toList();
      String name(Json row) =>
          '${row['group_nickname'] ?? ''}'.trim().isNotEmpty
          ? '${row['group_nickname']}'
          : restricted
          ? '${row['masked_name'] ?? '群成员'}'
          : '${row['display_name'] ?? '群成员'}';
      return Column(
        children: [
          Padding(
            padding: const EdgeInsets.all(16),
            child: TextField(
              onChanged: (value) => setState(() => query = value),
              decoration: const InputDecoration(
                hintText: '筛选当前页成员',
                prefixIcon: Icon(Icons.search),
              ),
            ),
          ),
          if (restricted)
            const Padding(
              padding: EdgeInsets.all(8),
              child: Text('本群已限制成员资料查看与发现'),
            ),
          Expanded(
            child: ListView(
              children: [
                for (final row in rows)
                  if (name(row).toLowerCase().contains(query.toLowerCase()))
                    ListTile(
                      leading: UserAvatar(
                        name: name(row),
                        url: widget.app.api.origins.mediaUrl(
                          '${row['avatar'] ?? ''}',
                        ),
                      ),
                      title: Text(name(row)),
                      onTap:
                          restricted ||
                              !enabledValue(row['allows_group_profile_entry'])
                          ? null
                          : () => openPage(
                              context,
                              UserDetailPage(
                                app: widget.app,
                                userId: '${row['im_user_id']}',
                                groupId: widget.groupId,
                              ),
                            ),
                      trailing: intValue(data['myRole']) < 60
                          ? null
                          : IconButton(
                              tooltip: '管理成员',
                              onPressed: () => _manage(row, state),
                              icon: const Icon(Icons.more_horiz),
                            ),
                    ),
              ],
            ),
          ),
          SafeArea(
            top: false,
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                TextButton(
                  onPressed: page <= 1 ? null : () => setState(() => page--),
                  child: const Text('上一页'),
                ),
                Text('$page / ${data['last_page'] ?? 1}'),
                TextButton(
                  onPressed: page >= intValue(data['last_page'])
                      ? null
                      : () => setState(() => page++),
                  child: const Text('下一页'),
                ),
              ],
            ),
          ),
        ],
      );
    },
  );
}
