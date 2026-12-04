import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_openim_sdk/flutter_openim_sdk.dart';

import '../app_controller.dart';
import '../core/api_error.dart';
import '../core/business_api.dart';
import '../im/custom_messages.dart';
import '../im/ordinary_packets.dart';
import '../im/social_service.dart';
import '../im/chat_controller.dart';
import '../meetings/meeting_invitation.dart';
import 'live_pages.dart';
import 'meeting_pages.dart';
import 'red_packet.dart';
import 'shared.dart';
import 'social_pages.dart';

Widget? customMessage(
  BuildContext context,
  AppController app,
  Message message, {
  ConversationInfo? conversation,
}) {
  Widget card(
    IconData icon,
    String title,
    String subtitle,
    VoidCallback? action, {
    int maxLines = 3,
  }) => InkWell(
    onTap: action,
    child: SizedBox(
      width: 230,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, color: const Color(0xff265eff)),
          const SizedBox(height: 8),
          Text(
            title,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontWeight: FontWeight.w600),
          ),
          const SizedBox(height: 6),
          Text(
            subtitle,
            maxLines: maxLines,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontSize: 12),
          ),
        ],
      ),
    ),
  );
  if (message.contentType == 107) {
    return card(
      Icons.forum_outlined,
      message.mergeElem?.title ?? '聊天记录',
      (message.mergeElem?.abstractList ?? []).join('\n'),
      () => openPage(
        context,
        Scaffold(
          appBar: AppBar(title: const Text('聊天记录')),
          body: ListView(
            children: [
              for (final child
                  in (message.mergeElem?.multiMessage ?? <Message>[]))
                ListTile(
                  title: Text(messageSummary(child)),
                  subtitle: Text(child.senderNickname ?? ''),
                ),
            ],
          ),
        ),
      ),
    );
  }
  if (message.contentType == 108) {
    final id = message.cardElem?.userID ?? '';
    return card(
      Icons.badge_outlined,
      message.cardElem?.nickname ?? '个人名片',
      '查看资料',
      id.isEmpty
          ? null
          : () => openPage(
              context,
              UserDetailPage(
                app: app,
                userId: id,
                groupId: conversation?.groupID ?? '',
              ),
            ),
    );
  }
  if (message.contentType == 109) {
    return card(
      Icons.location_on_outlined,
      '位置',
      message.locationElem?.description ?? '',
      () => showDialog<void>(
        context: context,
        builder: (_) => AlertDialog(
          title: const Text('位置'),
          content: SelectableText(
            '${message.locationElem?.description ?? ''}\n纬度 ${message.locationElem?.latitude}\n经度 ${message.locationElem?.longitude}',
          ),
        ),
      ),
    );
  }
  if (message.contentType != 110) return null;
  final data = customData(message);
  switch (customKind(data)) {
    case 'packet':
      final card = ordinaryPacketCard(message);
      if (card == null) return null;
      return RedPacketCard(
        key: ValueKey(card['packet_id']),
        app: app,
        card: card,
        group: (conversation?.groupID ?? '').isNotEmpty,
      );
    case 'sticker':
      return Semantics(
        label: '${data['name'] ?? '表情'}',
        child: Text(
          '${data['emoji'] ?? '🙂'}',
          style: const TextStyle(fontSize: 44),
        ),
      );
    case 'meeting':
      return card(
        Icons.groups_outlined,
        '${data['title'] ?? 'Halo 会议'}',
        meetingInviteCardSubtitle(data),
        () => runAction(context, () async {
          final code = '${data['meeting_code'] ?? ''}';
          if (!RegExp(r'^\d{6,9}$').hasMatch(code)) {
            throw const ApiError('会议邀请不完整');
          }
          await enterMeeting(
            context,
            app,
            code: code,
            password: '${data['meeting_password'] ?? ''}',
          );
        }),
        // The appointment line wraps once inside the 230-wide card.
        maxLines: 5,
      );
    case 'live':
      return card(
        Icons.live_tv_outlined,
        '${data['title'] ?? 'Halo 直播'}',
        '点击观看直播',
        () => runAction(context, () async {
          final id = '${data['stream_id'] ?? ''}';
          if (id.isEmpty ||
              id.length > 128 ||
              !RegExp(r'^[\w-]+$').hasMatch(id)) {
            throw const ApiError('直播邀请不完整');
          }
          await openPage(context, LiveWatchPage(app: app, streamId: id));
        }),
      );
    case 'call':
      final text = callRecordText(data);
      final peer = conversation?.userID ?? '';
      return card(
        data['callType'] == 'c100'
            ? Icons.videocam_outlined
            : Icons.call_outlined,
        text.title,
        text.detail,
        peer.isEmpty
            ? null
            : () => runAction(context, () async {
                final info = await SocialService(app).user(peer);
                if (info['friend'] != true ||
                    info['blocked'] == true ||
                    officialService(app.appConfig, peer)) {
                  throw const ApiError('当前好友关系不允许通话');
                }
                await app.calls.start(
                  userId: peer,
                  name: conversation?.showName ?? '好友',
                  avatar: conversation?.faceURL ?? '',
                  withVideo: data['callType'] == 'c100',
                );
              }),
      );
  }
  return null;
}

Future<Json?> pickSticker(BuildContext context) async {
  final raw = jsonDecode(
    await rootBundle.loadString('assets/content/stickers.json'),
  ) as List;
  if (!context.mounted) return null;
  return showModalBottomSheet<Json>(
    context: context,
    showDragHandle: true,
    builder: (context) => SafeArea(
      child: SizedBox(
        height: 320,
        child: GridView.count(
          crossAxisCount: 6,
          children: [
            for (final sticker in raw.whereType<Map>())
              InkWell(
                onTap: () =>
                    Navigator.pop(context, Map<String, dynamic>.from(sticker)),
                child: Center(
                  child: Semantics(
                    label: '${sticker['name']}',
                    child: Text(
                      '${sticker['emoji']}',
                      style: const TextStyle(fontSize: 30),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    ),
  );
}

class MentionPicker extends StatefulWidget {
  const MentionPicker({super.key, required this.app, required this.groupId});
  final AppController app;
  final String groupId;
  @override
  State<MentionPicker> createState() => _MentionPickerState();
}

class _MentionPickerState extends State<MentionPicker> {
  static const _pageSize = 500;
  int page = 0;
  String query = '', submitted = '';
  final _search = TextEditingController();

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  void _submitSearch() => setState(() {
    submitted = query.trim();
    page = 0;
  });

  @override
  Widget build(BuildContext context) => DataPage<Json>(
    key: ValueKey('$page:$submitted'),
    title: '选择提醒对象',
    load: () async {
      // Members stay available when the role lookup fails. Role only decides
      // whether @所有人 is offered; sending still checks that permission.
      final roleFuture = () async {
        try {
          return await SocialService(widget.app).groupRole(widget.groupId);
        } catch (_) {
          return 0;
        }
      }();
      final rows = submitted.isEmpty
          ? await widget.app.im.sdk.groupManager.getGroupMemberList(
              groupID: widget.groupId,
              filter: 0,
              offset: page * _pageSize,
              count: _pageSize,
            )
          : await widget.app.im.sdk.groupManager.searchGroupMembers(
              groupID: widget.groupId,
              keywordList: [submitted],
              isSearchMemberNickname: true,
              isSearchUserID: true,
              offset: page * _pageSize,
              count: _pageSize,
            );
      return {'role': await roleFuture, 'rows': rows};
    },
    content: (context, data, state) {
      final rows = data['rows'] as List<GroupMembersInfo>;
      final keyword = query.trim().toLowerCase();
      final serverFiltered =
          keyword.isNotEmpty && keyword == submitted.toLowerCase();
      final shown = [
        for (final user in rows)
          if (_mentionChoice(user, widget.app.im.userId) case final choice?
              when serverFiltered ||
                  keyword.isEmpty ||
                  choice.label.toLowerCase().contains(keyword) ||
                  choice.id.toLowerCase().contains(keyword))
            choice,
      ];
      return Column(
        children: [
          Padding(
            padding: const EdgeInsets.all(16),
            child: TextField(
              controller: _search,
              textInputAction: TextInputAction.search,
              onChanged: (value) => setState(() => query = value),
              onSubmitted: (_) => _submitSearch(),
              decoration: InputDecoration(
                hintText: '搜索群昵称',
                suffixIcon: IconButton(
                  tooltip: '搜索群成员',
                  onPressed: _submitSearch,
                  icon: const Icon(Icons.search),
                ),
              ),
            ),
          ),
          Expanded(
            child: ListView(
              children: [
                if (intValue(data['role']) >= 60 &&
                    page == 0 &&
                    submitted.isEmpty &&
                    keyword.isEmpty)
                  ListTile(
                    title: const Text('@所有人'),
                    onTap: () => Navigator.pop(context, <String, String>{
                      'AtAllTag': '所有人',
                    }),
                  ),
                if (shown.isEmpty)
                  Padding(
                    padding: const EdgeInsets.all(32),
                    child: Text(
                      keyword.isEmpty ? '没有可提醒的群成员' : '没有匹配的群成员，可点搜索在全群查找',
                      textAlign: TextAlign.center,
                    ),
                  ),
                for (final choice in shown)
                  ListTile(
                    title: Text(choice.label),
                    onTap: () => Navigator.pop(context, <String, String>{
                      choice.id: choice.label,
                    }),
                  ),
              ],
            ),
          ),
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              TextButton(
                onPressed: page > 0 ? () => setState(() => page--) : null,
                child: const Text('上一页'),
              ),
              TextButton(
                onPressed: rows.length >= _pageSize
                    ? () => setState(() => page++)
                    : null,
                child: const Text('下一页'),
              ),
            ],
          ),
        ],
      );
    },
  );
}

class _MentionChoice {
  const _MentionChoice(this.id, this.label);
  final String id;
  final String label;
}

_MentionChoice? _mentionChoice(GroupMembersInfo user, String selfId) {
  final id = (user.userID ?? '').trim();
  if (id.isEmpty || id == selfId) return null;
  final nickname = (user.nickname ?? '')
      .replaceAll(RegExp(r'[\r\n\t]'), ' ')
      .trim();
  final raw = nickname.isEmpty ? id : nickname;
  final label = raw.length <= 120 ? raw : raw.substring(0, 120);
  return _MentionChoice(id, label.isEmpty ? id : label);
}
