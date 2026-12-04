import 'package:flutter/material.dart';
import 'package:flutter_openim_sdk/flutter_openim_sdk.dart';

import '../app_controller.dart';
import '../core/api_error.dart';
import '../im/chat_controller.dart';
import 'custom_message.dart';
import 'media_message.dart';
import 'shared.dart';
import 'chat_page.dart';
import 'social_pages.dart';

class MessageContextPage extends StatefulWidget {
  const MessageContextPage({
    super.key,
    required this.app,
    required this.conversation,
    required this.message,
  });
  final AppController app;
  final ConversationInfo conversation;
  final Message message;
  @override
  State<MessageContextPage> createState() => _MessageContextPageState();
}

class _MessageContextPageState extends State<MessageContextPage> {
  final anchor = GlobalKey();
  int count = 20;
  bool positioned = false;
  @override
  Widget build(BuildContext context) => DataPage<List<Message>>(
    key: ValueKey(count),
    title: '消息所在位置',
    load: () async {
      final id = widget.message.clientMsgID ?? '';
      if (id.isEmpty) throw const ApiError('原消息缺少本地索引，无法定位');
      final manager = widget.app.im.sdk.messageManager;
      final found = await manager.findMessageList(
        searchParams: [
          SearchParams(
            conversationID: widget.conversation.conversationID,
            clientMsgIDList: [id],
          ),
        ],
      );
      final matches =
          found.searchResultItems
              ?.expand((row) => row.messageList ?? <Message>[])
              .where((row) => row.clientMsgID == id)
              .toList() ??
          [];
      if (matches.isEmpty) throw const ApiError('原消息尚未同步到本机或已被删除');
      final message = matches.first;
      final before = await manager.getAdvancedHistoryMessageList(
        conversationID: widget.conversation.conversationID,
        startMsg: message,
        count: count,
      );
      final after = await manager.getAdvancedHistoryMessageListReverse(
        conversationID: widget.conversation.conversationID,
        startMsg: message,
        count: count,
      );
      if ((before.errCode ?? 0) != 0 || (after.errCode ?? 0) != 0) {
        throw const ApiError('聊天上下文暂未同步，请重试');
      }
      return mergeMessages([
        ...before.messageList ?? [],
        message,
        ...after.messageList ?? [],
      ]);
    },
    content: (context, messages, state) {
      if (!positioned) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (anchor.currentContext != null) {
            positioned = true;
            Scrollable.ensureVisible(anchor.currentContext!, alignment: .35);
          }
        });
      }
      return ListView(
        padding: const EdgeInsets.all(16),
        children: [
          for (final message in messages)
            Container(
              key: message.clientMsgID == widget.message.clientMsgID
                  ? anchor
                  : null,
              margin: const EdgeInsets.only(bottom: 12),
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: message.clientMsgID == widget.message.clientMsgID
                    ? const Color(0xffe0eaff)
                    : Colors.white,
                borderRadius: BorderRadius.circular(12),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '${message.senderNickname ?? ''} · ${DateTime.fromMillisecondsSinceEpoch(message.sendTime ?? message.createTime ?? 0).toLocal()}',
                    style: const TextStyle(
                      fontSize: 11,
                      color: Colors.blueGrey,
                    ),
                  ),
                  const SizedBox(height: 8),
                  customMessage(
                        context,
                        widget.app,
                        message,
                        conversation: widget.conversation,
                      ) ??
                      mediaMessage(widget.app, message, context) ??
                      (message.contentType == 102
                          ? Image.network(
                              widget.app.api.origins.mediaUrl(
                                message.pictureElem?.sourcePicture?.url ?? '',
                              ),
                              height: 200,
                              errorBuilder: (_, _, _) => const Text('图片加载失败'),
                            )
                          : SelectableText(messageSummary(message))),
                ],
              ),
            ),
          if (count < 200)
            TextButton(
              onPressed: () => setState(() {
                count += 20;
                positioned = false;
              }),
              child: const Text('展开更多上下文'),
            ),
          FilledButton(
            onPressed: () => openPage(
              context,
              ChatPage(app: widget.app, conversation: widget.conversation),
            ),
            child: const Text('返回会话继续聊天'),
          ),
        ],
      );
    },
  );
}
