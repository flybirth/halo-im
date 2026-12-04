import 'package:flutter/material.dart';
import 'package:flutter_openim_sdk/flutter_openim_sdk.dart';

import '../app_controller.dart';
import '../im/session_invitation_sender.dart';
import '../theme.dart';
import 'shared.dart';

/// Single-recipient invitation picker shared by meetings and live broadcasts.
/// Unlike forwarding, its source is the address book, not existing chats.
class SessionInvitePage extends StatefulWidget {
  SessionInvitePage({
    super.key,
    required AppController app,
    required Message message,
    required this.invitationTitle,
  }) : sender = SessionInvitationSender(app, message);
  final SessionInvitationSender sender;
  final String invitationTitle;

  @override
  State<SessionInvitePage> createState() => _SessionInvitePageState();
}

class _SessionInvitePageState extends State<SessionInvitePage> {
  final search = TextEditingController();
  List<InvitationRecipient> recipients = [];
  bool loading = true, busy = false, sending = false, groups = false;
  String query = '';
  String? error;
  int request = 0;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    request++;
    search.dispose();
    widget.sender.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final current = ++request;
    setState(() {
      loading = true;
      error = null;
    });
    try {
      final rows = await widget.sender.load();
      if (mounted && current == request) setState(() => recipients = rows);
    } catch (e) {
      if (mounted && current == request) {
        setState(() => error = friendlyError(e));
      }
    } finally {
      if (mounted && current == request) setState(() => loading = false);
    }
  }

  Future<void> _invite(InvitationRecipient recipient) async {
    if (busy) return;
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() => busy = true);
    try {
      final confirmed = await confirmAction(
        context,
        '发送邀请',
        '将“${widget.invitationTitle}”邀请发送给${recipient.group ? '群聊' : ''}“${recipient.name}”？',
      );
      if (!mounted || !confirmed) return;
      setState(() => sending = true);
      await widget.sender.send(recipient);
      if (!mounted) return;
      final messenger = ScaffoldMessenger.of(context);
      Navigator.pop(context);
      messenger
        ..removeCurrentSnackBar()
        ..showSnackBar(const SnackBar(content: Text('邀请已发送')));
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
          ..removeCurrentSnackBar()
          ..showSnackBar(SnackBar(content: Text(friendlyError(e))));
      }
    } finally {
      if (mounted) {
        setState(() {
          busy = false;
          sending = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final rows = recipients
        .where(
          (row) =>
              row.group == groups &&
              row.name.toLowerCase().contains(query.trim().toLowerCase()),
        )
        .toList();
    return PopScope(
      canPop: !sending,
      child: Scaffold(
        backgroundColor: Colors.white,
        appBar: AppBar(
          title: const Text('发送邀请'),
          actions: [
            IconButton(
              onPressed: loading || busy ? null : _load,
              tooltip: '刷新联系人',
              icon: const Icon(Icons.refresh_rounded),
            ),
          ],
        ),
        body: Column(
          children: [
            if (sending) const LinearProgressIndicator(),
            Expanded(
              child: CustomScrollView(
                keyboardDismissBehavior:
                    ScrollViewKeyboardDismissBehavior.onDrag,
                slivers: [
                  SliverPadding(
                    padding: const EdgeInsets.fromLTRB(20, 8, 20, 0),
                    sliver: SliverToBoxAdapter(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          TextField(
                            controller: search,
                            enabled: !busy,
                            onChanged: (value) => setState(() => query = value),
                            textInputAction: TextInputAction.search,
                            decoration: InputDecoration(
                              hintText: '搜索好友或群',
                              prefixIcon: const Icon(
                                Icons.search_rounded,
                                size: 22,
                              ),
                              suffixIcon: query.isEmpty
                                  ? null
                                  : IconButton(
                                      tooltip: '清空搜索',
                                      onPressed: busy
                                          ? null
                                          : () {
                                              search.clear();
                                              setState(() => query = '');
                                            },
                                      icon: const Icon(
                                        Icons.close_rounded,
                                        size: 20,
                                      ),
                                    ),
                            ),
                          ),
                          const SizedBox(height: 8),
                          Row(
                            children: [
                              _RecipientTab(
                                label: '好友',
                                selected: !groups,
                                onPressed: busy
                                    ? null
                                    : () => setState(() => groups = false),
                              ),
                              const SizedBox(width: 12),
                              _RecipientTab(
                                label: '群聊',
                                selected: groups,
                                onPressed: busy
                                    ? null
                                    : () => setState(() => groups = true),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ),
                  const SliverToBoxAdapter(child: Divider()),
                  if (loading)
                    const SliverFillRemaining(
                      hasScrollBody: false,
                      child: Center(child: CircularProgressIndicator()),
                    )
                  else if (error != null)
                    SliverFillRemaining(
                      hasScrollBody: false,
                      child: StateMessage(error!, retry: _load),
                    )
                  else if (rows.isEmpty)
                    SliverFillRemaining(
                      hasScrollBody: false,
                      child: StateMessage(
                        query.trim().isEmpty
                            ? (groups ? '暂无可邀请的群聊' : '暂无可邀请的好友')
                            : '没有找到匹配的联系人',
                      ),
                    )
                  else
                    SliverList.builder(
                      itemCount: rows.length,
                      itemBuilder: (context, index) => _RecipientRow(
                        recipient: rows[index],
                        faceUrl: widget.sender.app.api.origins.mediaUrl(
                          rows[index].faceUrl,
                        ),
                        onTap: busy ? null : () => _invite(rows[index]),
                      ),
                    ),
                  SliverToBoxAdapter(
                    child: SizedBox(
                      height: MediaQuery.paddingOf(context).bottom + 16,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _RecipientTab extends StatelessWidget {
  const _RecipientTab({
    required this.label,
    required this.selected,
    required this.onPressed,
  });
  final String label;
  final bool selected;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) => Semantics(
    selected: selected,
    child: TextButton(
      onPressed: onPressed,
      style: TextButton.styleFrom(
        foregroundColor: selected ? LinkxTheme.blue : const Color(0xFF596579),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        padding: const EdgeInsets.fromLTRB(12, 10, 12, 0),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(label, style: LinkxTheme.display.copyWith(fontSize: 16)),
          const SizedBox(height: 10),
          Container(
            width: 22,
            height: 2,
            color: selected ? LinkxTheme.blue : Colors.transparent,
          ),
        ],
      ),
    ),
  );
}

class _RecipientRow extends StatelessWidget {
  const _RecipientRow({
    required this.recipient,
    required this.faceUrl,
    required this.onTap,
  });
  final InvitationRecipient recipient;
  final String faceUrl;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => Column(
    children: [
      InkWell(
        onTap: onTap,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 76),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
            child: Row(
              children: [
                UserAvatar(name: recipient.name, url: faceUrl, radius: 22),
                const SizedBox(width: 14),
                Expanded(
                  child: Text(
                    recipient.name,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.bodyLarge
                        ?.copyWith(fontWeight: FontWeight.w500),
                  ),
                ),
                const SizedBox(width: 10),
                const Icon(
                  Icons.chevron_right_rounded,
                  size: 20,
                  color: LinkxTheme.muted,
                ),
              ],
            ),
          ),
        ),
      ),
      const Padding(padding: EdgeInsets.only(left: 78), child: Divider()),
    ],
  );
}
