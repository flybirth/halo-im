import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_openim_sdk/flutter_openim_sdk.dart';
import 'package:image_picker/image_picker.dart';
import 'package:video_player/video_player.dart';

import '../app_controller.dart';
import '../theme.dart';
import '../core/attachment_cache.dart';
import '../core/chat_image.dart';
import '../core/file_attachment.dart';
import '../core/media_selection.dart';
import '../im/chat_controller.dart';
import '../im/custom_messages.dart';
import '../im/ordinary_packets.dart';
import '../im/openim_service.dart' show GroupAccessState;
import '../im/message_actions.dart';
import '../im/social_service.dart';
import '../im/group_message_service.dart';
import 'group_read_page.dart';
import 'conversation_tools.dart';
import 'social_pages.dart';
import 'chat_media_save.dart';
import 'link_text.dart';
import 'media_message.dart';
import 'media_preview_frame.dart';
import 'shared.dart';
import 'custom_message.dart';
import 'red_packet.dart';
import 'chat_composer.dart';
import 'chat_scroll_controller.dart';
import 'voice_capture.dart';
import 'file_attachment_page.dart';

String chatTimeLabel(int timestamp, {DateTime? now}) {
  final date = DateTime.fromMillisecondsSinceEpoch(timestamp);
  final today = now ?? DateTime.now();
  final clock =
      '${date.hour.toString().padLeft(2, '0')}:${date.minute.toString().padLeft(2, '0')}';
  final day = DateTime(date.year, date.month, date.day);
  final currentDay = DateTime(today.year, today.month, today.day);
  if (day == currentDay) return clock;
  if (day == DateTime(today.year, today.month, today.day - 1)) {
    return '昨天 $clock';
  }
  return '${date.year == today.year ? '' : '${date.year}年'}${date.month}月${date.day}日 $clock';
}

class _ReadOnlyChatNotice extends StatelessWidget {
  const _ReadOnlyChatNotice({required this.message, this.onRetry});
  final String message;
  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context) => Semantics(
    liveRegion: true,
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 18),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          const Icon(
            Icons.info_outline_rounded,
            size: 18,
            color: LinkxTheme.muted,
          ),
          const SizedBox(width: 8),
          Flexible(
            child: Text(
              message,
              textAlign: TextAlign.center,
              style: const TextStyle(
                color: LinkxTheme.ink,
                fontSize: 14,
                height: 1.5,
              ),
            ),
          ),
          if (onRetry != null)
            TextButton(onPressed: onRetry, child: const Text('重新检查')),
        ],
      ),
    ),
  );
}

class ChatPage extends StatefulWidget {
  const ChatPage({super.key, required this.app, required this.conversation});
  final AppController app;
  final ConversationInfo conversation;

  // Routes can be opened from inbox, contacts, search or a notification. Keep
  // their existing state rather than opening a second controller over a draft.
  static final _mountedPages = <_ChatPageState>{};

  static bool revealExisting(
    BuildContext context,
    AppController app,
    ConversationInfo conversation,
  ) {
    final id = conversation.conversationID;
    if (id.isEmpty || !app.authenticated || !app.im.ready) return false;
    final navigator = Navigator.of(context);
    for (final page in _mountedPages.toList().reversed) {
      final route = page._route;
      if (!page.mounted ||
          !identical(page.widget.app, app) ||
          page.widget.conversation.conversationID != id ||
          page._owner.isEmpty ||
          page._owner != app.im.userId ||
          page._owner != app.vault.session?.userId ||
          page._sessionEpoch != app.im.sessionEpoch ||
          page._authGeneration != app.vault.generation ||
          route == null ||
          !route.isActive ||
          !identical(route.navigator, navigator)) {
        continue;
      }
      navigator.popUntil((candidate) => identical(candidate, route));
      return true;
    }
    return false;
  }

  @override
  State<ChatPage> createState() => _ChatPageState();
}

class _ChatPageState extends State<ChatPage> with WidgetsBindingObserver {
  late final String _owner;
  late final int _sessionEpoch, _authGeneration;
  ModalRoute<dynamic>? _route;
  late final chat = ChatController(
    widget.app.im,
    widget.conversation,
    authorizeRevoke: (message) =>
        GroupMessageService(widget.app)
            .authorizeRevoke(message, widget.conversation),
    loadGroupReadCounts: (message) async {
      final status = await GroupMessageService(widget.app)
          .readStatus(message, widget.conversation);
      return GroupHasReadInfo.fromJson(status.counts);
    },
  );
  final _input = TextEditingController();
  final _inputFocus = FocusNode();
  final _scroll = ChatScrollController();
  final mentions = <String, String>{};
  var _mentionOpen = false;
  var _ignoreComposerMention = false;
  var _lastComposerText = '';
  int? _pendingMentionAt;
  List<Message>? _indexedMessages;
  Map<Key, int> _messageIndices = const {};
  bool _followingQueuedMessage = false;
  bool _voiceMode = false;
  bool _voiceActive = false;
  bool _interruptedMedia = false;
  String? _mediaStatus;
  String? _lastSendBlock;
  BuildContext? _attachmentSheetContext;
  BuildContext? _messageSheetContext;

  Key _messageKey(Message message) {
    final id = message.clientMsgID ?? message.serverMsgID;
    return id == null || id.isEmpty ? ObjectKey(message) : ValueKey(id);
  }

  void _indexMessages() {
    if (identical(_indexedMessages, chat.items)) return;
    _indexedMessages = chat.items;
    _messageIndices = {
      for (var i = 0; i < chat.items.length; i++)
        _messageKey(chat.items[i]): chat.items.length - i - 1,
    };
  }

  void _showQueuedMessage() {
    _followingQueuedMessage = true;
    _scroll.releaseReadingPosition();
    // Respond to the local queue, not a potentially slow server ACK. Waiting
    // for ACK used to pull readers back down seconds after they scrolled away.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _followingQueuedMessage = false;
      if (!mounted || !_scroll.hasClients) return;
      if (MediaQuery.disableAnimationsOf(context)) {
        _scroll.jumpTo(0);
      } else {
        unawaited(
          _scroll.animateTo(
            0,
            duration: const Duration(milliseconds: 200),
            curve: Curves.easeOutCubic,
          ),
        );
      }
    });
  }

  @override
  void initState() {
    super.initState();
    _owner = widget.app.im.userId;
    _sessionEpoch = widget.app.im.sessionEpoch;
    _authGeneration = widget.app.vault.generation;
    ChatPage._mountedPages.add(this);
    WidgetsBinding.instance.addObserver(this);
    _input.text = widget.conversation.draftText ?? '';
    _lastComposerText = _input.text;
    _input.addListener(_onComposerChanged);
    chat.addListener(_chatChanged);
    widget.app.calls.addListener(_mediaAvailabilityChanged);
    unawaited(
      widget.app.push.enterConversation(widget.conversation.conversationID),
    );
    unawaited(chat.load());
    unawaited(_checkInterruptedMedia());
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _route = ModalRoute.of(context);
  }

  Future<void> _checkInterruptedMedia() async {
    final owner = widget.app.im.userId;
    final notice = await InterruptedMediaSelection.instance.takeNotice();
    if (notice != null && mounted && widget.app.im.userId == owner) {
      setState(() => _interruptedMedia = true);
    }
  }

  void _checkMediaSession(String owner, int epoch) {
    if (!mounted ||
        widget.app.im.userId != owner ||
        widget.app.im.sessionEpoch != epoch) {
      throw StateError('聊天已变化，请返回需要发送的聊天重新选择');
    }
    _requireSendAccess();
  }

  void _requireSendAccess() {
    if (!chat.canSend) {
      throw StateError(chat.sendBlockedReason ?? '当前暂时无法发送消息，请稍后重试');
    }
  }

  void _chatChanged() {
    if (!_followingQueuedMessage && !identical(_indexedMessages, chat.items)) {
      _scroll.preserveReadingPosition();
    }
    final reason = chat.sendBlockedReason;
    if (reason == _lastSendBlock) return;
    _lastSendBlock = reason;
    if (reason == null) return;
    // A membership event can arrive while typing, recording or choosing an
    // attachment. Remove only this page's own sheets, never another route.
    scheduleMicrotask(() {
      if (!mounted || chat.sendBlockedReason == null) return;
      _inputFocus.unfocus();
      for (final sheet in [_attachmentSheetContext, _messageSheetContext]) {
        if (sheet != null &&
            sheet.mounted &&
            (ModalRoute.of(sheet)?.isCurrent ?? false)) {
          Navigator.of(sheet).pop();
        }
      }
      setState(() {
        _voiceActive = false;
        _voiceMode = false;
      });
    });
  }

  void _mediaAvailabilityChanged() {
    if (mounted) setState(() {});
  }

  void _setVoiceMode(bool enabled) {
    if (!chat.canSend || _voiceActive || picking || chat.sending) return;
    if (enabled) _inputFocus.unfocus();
    setState(() => _voiceMode = enabled);
    if (!enabled) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && !_voiceMode) _inputFocus.requestFocus();
      });
    }
  }

  Future<void> _beforeVoice() async {
    _requireSendAccess();
    if (widget.app.calls.active || widget.app.meetingActive) {
      throw StateError('通话或会议进行中，暂时不能录制语音');
    }
    await VoiceMessageTile.pauseActive();
    _requireSendAccess();
    if (!mounted || widget.app.calls.active || widget.app.meetingActive) {
      throw StateError('当前无法录制语音，请稍后重试');
    }
  }

  Future<void> _sendVoice(VoiceRecording voice) async {
    if (!mounted) throw StateError('聊天页面已关闭，语音未发送');
    var queued = false;
    try {
      await chat.sendVoice(
        voice.path,
        voice.seconds,
        onQueued: () {
          queued = true;
          if (mounted) _showQueuedMessage();
        },
      );
      if (!queued) throw StateError('消息尚未发送，请稍后重试');
    } catch (error) {
      // Once queued, retry that same message instead of creating a duplicate.
      if (!queued) rethrow;
      if (mounted && chat.sendBlockedReason != null) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(chat.sendBlockedReason!)),
        );
      }
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    chat.visible = state == AppLifecycleState.resumed;
    if (chat.visible) unawaited(chat.load());
  }

  @override
  void dispose() {
    unawaited(
      widget.app.push.closeConversation(widget.conversation.conversationID),
    );
    ChatPage._mountedPages.remove(this);
    WidgetsBinding.instance.removeObserver(this);
    widget.app.calls.removeListener(_mediaAvailabilityChanged);
    _input.removeListener(_onComposerChanged);
    unawaited(chat.saveDraft(_input.text));
    chat.dispose();
    _input.dispose();
    _inputFocus.dispose();
    _scroll.dispose();
    super.dispose();
  }

  void _onComposerChanged() {
    final value = _input.value;
    final text = value.text;
    final previous = _lastComposerText;
    _lastComposerText = text;
    if (_ignoreComposerMention ||
        _mentionOpen ||
        picking ||
        attachmentMenuOpen ||
        _voiceMode ||
        _voiceActive ||
        !chat.canSend ||
        chat.sending ||
        (widget.conversation.groupID ?? '').isEmpty ||
        !_inputFocus.hasFocus ||
        !_typedMentionAt(previous, text, value.selection)) {
      return;
    }
    // Push after this notification. Opening a route inside the controller
    // listener can run while the field is still applying the new value.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _mentionOpen) return;
      unawaited(_openMentionPicker());
    });
  }

  bool _typedMentionAt(String previous, String text, TextSelection selection) {
    if (!selection.isCollapsed) return false;
    final cursor = selection.extentOffset;
    if (text.length != previous.length + 1 ||
        cursor < 1 ||
        cursor > text.length) {
      return false;
    }
    final at = text.substring(cursor - 1, cursor);
    if (at != '@' && at != '＠') return false;
    if (text.replaceRange(cursor - 1, cursor, '') != previous) return false;
    if (cursor >= 2 &&
        RegExp(r'[A-Za-z0-9._%+\-]')
            .hasMatch(text.substring(cursor - 2, cursor - 1))) {
      return false;
    }
    return true;
  }

  int? _mentionAtIndex() {
    final text = _input.text;
    final selection = _input.selection;
    if (selection.isValid) {
      final cursor = selection.extentOffset.clamp(0, text.length);
      if (cursor > 0) {
        final mark = text.substring(cursor - 1, cursor);
        if (mark == '@' || mark == '＠') return cursor - 1;
      }
    }
    if (text.endsWith('@') || text.endsWith('＠')) return text.length - 1;
    return null;
  }

  Future<void> _openMentionPicker() async {
    final groupId = widget.conversation.groupID;
    if (_mentionOpen || !mounted || groupId == null || groupId.isEmpty) return;
    _mentionOpen = true;
    _pendingMentionAt = _mentionAtIndex();
    try {
      final result = await Navigator.push<Map<String, String>>(
        context,
        MaterialPageRoute(
          builder: (_) => MentionPicker(app: widget.app, groupId: groupId),
        ),
      );
      if (result != null && mounted) _insertMentions(result);
    } finally {
      _mentionOpen = false;
      _pendingMentionAt = null;
    }
  }

  void _insertMentions(Map<String, String> result) {
    final labels = result.values
        .map((name) => name.trim())
        .where((name) => name.isNotEmpty)
        .toList();
    if (labels.isEmpty) return;
    mentions.addAll(result);
    final addition = '${labels.map((name) => '@$name').join(' ')} ';
    final text = _input.text;
    final at = _pendingMentionAt;
    late final String next;
    late final int caret;
    if (at != null &&
        at >= 0 &&
        at < text.length &&
        (text.substring(at, at + 1) == '@' ||
            text.substring(at, at + 1) == '＠')) {
      final lead =
          at > 0 && !RegExp(r'[\s\u3000]').hasMatch(text.substring(at - 1, at))
          ? ' '
          : '';
      final piece = '$lead$addition';
      next = text.replaceRange(at, at + 1, piece);
      caret = at + piece.length;
    } else {
      final cursor = _input.selection.isValid
          ? _input.selection.extentOffset.clamp(0, text.length)
          : text.length;
      final prefix = text.substring(0, cursor);
      final gap = prefix.isNotEmpty && !RegExp(r'\s$').hasMatch(prefix)
          ? ' '
          : '';
      final piece = '$gap$addition';
      next = text.replaceRange(cursor, cursor, piece);
      caret = cursor + piece.length;
    }
    _ignoreComposerMention = true;
    _input.value = TextEditingValue(
      text: next,
      selection: TextSelection.collapsed(offset: caret),
    );
    _lastComposerText = next;
    _ignoreComposerMention = false;
    _inputFocus.requestFocus();
  }

  Future<void> _send() async {
    final text = _input.text;
    if (text.trim().isEmpty || chat.sending || !chat.canSend) return;
    await runAction(context, () async {
      await chat.sendText(
        text,
        mentions: {
          for (final entry in mentions.entries)
            if (text.contains('@${entry.value}')) entry.key: entry.value,
        },
        onQueued: () {
          if (mounted && _input.text == text) _input.clear();
          mentions.clear();
          _showQueuedMessage();
        },
      );
    });
  }

  bool picking = false;

  Future<void> _sendFileAttachment(
    PreparedFileAttachment file, {
    VoidCallback? onQueued,
  }) async {
    if (!mounted) throw StateError('聊天页面已关闭，文件未发送');
    var queued = false;
    try {
      await chat.sendFile(
        file.path,
        file.name,
        onQueued: () {
          queued = true;
          if (mounted) _showQueuedMessage();
          onQueued?.call();
        },
      );
      if (!queued) throw StateError('文件尚未发送，请稍后重试');
    } catch (_) {
      // The message queue owns the copy after insertion, even on upload failure.
      // Retrying creates no second message and never removes its local file.
      if (!queued) rethrow;
      if (mounted && chat.sendBlockedReason != null) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(chat.sendBlockedReason!)),
        );
      }
    }
  }

  Future<void> _attachment(String kind) async {
    if (!chat.canSend || picking || chat.sending || _voiceActive) return;
    if (kind == 'voice') {
      _setVoiceMode(true);
      return;
    }
    setState(() => picking = true);
    final owner = widget.app.im.userId;
    final epoch = widget.app.im.sessionEpoch;
    var holdPicking = true;
    void releasePicking() {
      if (!holdPicking) return;
      holdPicking = false;
      if (!mounted) return;
      setState(() {
        picking = false;
        _mediaStatus = null;
      });
    }

    try {
      await runAction(context, () async {
        if (kind == 'sticker') {
          final sticker = await pickSticker(context);
          if (sticker != null && mounted) await chat.sendSticker(sticker);
        } else if (kind == 'packet') {
          final groupId = widget.conversation.groupID ?? '';
          await openRedPacketComposer(
            context,
            widget.app,
            groupId: groupId,
            recipientId: groupId.isEmpty ? widget.conversation.userID ?? '' : '',
          );
        } else if (kind == 'mention') {
          await _openMentionPicker();
        } else if (kind == 'image' || kind == 'camera') {
          if (kind == 'camera' &&
              (widget.app.calls.active || widget.app.meetingActive)) {
            throw StateError('通话或会议进行中，暂时不能使用相机');
          }
          final file = await ImagePicker().pickImage(
            source: kind == 'camera' ? ImageSource.camera : ImageSource.gallery,
          );
          if (file == null || !mounted) return;
          _checkMediaSession(owner, epoch);
          if (kIsWeb) {
            await chat.sendImage(
              file.path,
              onQueued: () {
                releasePicking();
                if (mounted) _showQueuedMessage();
              },
            );
            return;
          }
          setState(() => _mediaStatus = '正在读取图片…');
          await validatePickedMedia(file, label: '图片');
          _checkMediaSession(owner, epoch);
          setState(() => _mediaStatus = '正在压缩图片…');
          final cache = AttachmentCache.forUser(owner);
          final prepared = await ChatImagePreparer(cache: cache)
              .prepare(file.path);
          var queued = false;
          try {
            _checkMediaSession(owner, epoch);
            await chat.sendImage(
              prepared.path,
              onQueued: () {
                queued = true;
                releasePicking();
                if (mounted) _showQueuedMessage();
              },
            );
          } catch (_) {
            // The queued message keeps this copy for upload and retry.
            if (!queued && prepared.generated) {
              unawaited(
                cache.discardGenerated(prepared.path).catchError((Object _) {}),
              );
            }
            rethrow;
          }
        } else if (kind == 'video' || kind == 'capture') {
          if (kind == 'capture' &&
              (widget.app.calls.active || widget.app.meetingActive)) {
            throw StateError('通话或会议进行中，暂时不能使用相机');
          }
          final file = await ImagePicker().pickVideo(
            source: kind == 'capture'
                ? ImageSource.camera
                : ImageSource.gallery,
          );
          if (file == null || !mounted) return;
          _checkMediaSession(owner, epoch);
          setState(() => _mediaStatus = '正在读取视频…');
          await validatePickedMedia(file, label: '视频');
          _checkMediaSession(owner, epoch);
          final player = VideoPlayerController.file(File(file.path));
          String? snapshot;
          var queued = false;
          final cache = AttachmentCache.forUser(owner);
          try {
            await player.initialize().timeout(const Duration(seconds: 20));
            _checkMediaSession(owner, epoch);
            if (player.value.duration <= Duration.zero) {
              throw StateError('视频内容无法读取，请选择其他视频');
            }
            final directory = await cache.directory();
            _checkMediaSession(owner, epoch);
            snapshot = await waitForVideoThumbnail(
              const MethodChannel('linkx/media').invokeMethod<String>(
                'videoThumbnail',
                {'path': file.path, 'directory': directory.path},
              ),
              discard: cache.discardGenerated,
            );
            if (snapshot == null) throw StateError('视频封面生成失败，请选择其他视频');
            await validatePickedMedia(XFile(snapshot), label: '视频封面');
            _checkMediaSession(owner, epoch);
            await chat.sendVideo(
              file.path,
              snapshot,
              (player.value.duration.inMilliseconds / 1000).ceil(),
              onQueued: () {
                queued = true;
                releasePicking();
                if (mounted) _showQueuedMessage();
              },
            );
          } finally {
            // A queued upload owns its thumbnail even if upload fails; its
            // retry must reuse the same file and client message ID.
            if (!queued && snapshot != null) {
              unawaited(
                cache.discardGenerated(snapshot).catchError((Object _) {}),
              );
            }
            unawaited(player.dispose().catchError((Object _) {}));
          }
        } else if (kind == 'file') {
          await Navigator.push<void>(
            context,
            MaterialPageRoute(
              builder: (_) => FileAttachmentPage(
                userId: widget.app.im.userId,
                onSend: _sendFileAttachment,
              ),
            ),
          );
        }
      });
    } finally {
      if (holdPicking && mounted) {
        setState(() {
          picking = false;
          _mediaStatus = null;
        });
      }
    }
  }

  bool openingMenu = false;
  Future<void> _menu(Message message) async {
    if (openingMenu) return;
    // Bind every menu action before the bottom sheet or confirmation can wait.
    final actions = MessageActions(widget.app);
    openingMenu = true;
    bool adminRevoke = false;
    String? action;
    try {
      final permission = chat.canSend
          ? GroupMessageService(widget.app)
                .canAdminRevoke(message, widget.conversation)
          : Future<bool>.value(false);
      action = await showModalBottomSheet<String>(
        context: context,
        showDragHandle: true,
        builder: (context) => FutureBuilder<bool>(
          future: permission,
          builder: (context, permission) {
            _messageSheetContext = context;
            adminRevoke = permission.data == true;
            return SafeArea(
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    for (final entry in {
                      if (!isRevokeNotice(message)) 'forward': '转发',
                      if (!isRevokeNotice(message)) 'favorite': '收藏',
                      'delete': '删除',
                      if (message.sendID != widget.app.im.userId)
                        'report': '举报',
                    }.entries)
                      ListTile(
                        title: Text(entry.value),
                        onTap: () => Navigator.pop(context, entry.key),
                      ),
                    if ([102, 104, 105].contains(message.contentType))
                      ListTile(
                        leading: const Icon(Icons.download_outlined),
                        title: const Text('保存到手机'),
                        onTap: () => Navigator.pop(context, 'save'),
                      ),
                    if ([101, 106, 114].contains(message.contentType))
                      ListTile(
                        leading: const Icon(Icons.copy_outlined),
                        title: const Text('复制'),
                        onTap: () => Navigator.pop(context, 'copy'),
                      ),
                    if (!isRevokeNotice(message) && chat.canSend)
                      ListTile(
                        leading: const Icon(Icons.reply_outlined),
                        title: const Text('引用回复'),
                        onTap: () => Navigator.pop(context, 'quote'),
                      ),
                    if (chat.canSend &&
                        (message.sendID == widget.app.im.userId ||
                            adminRevoke) &&
                        !isRevokeNotice(message) &&
                        ![1, 3].contains(message.status) &&
                        !chat.failed.contains(message.clientMsgID))
                      ListTile(
                        leading: const Icon(Icons.undo),
                        title: Text(adminRevoke ? '管理员撤回' : '撤回'),
                        onTap: () => Navigator.pop(context, 'revoke'),
                      ),
                  ],
                ),
              ),
            );
          },
        ),
      );
    } finally {
      openingMenu = false;
      _messageSheetContext = null;
    }
    if (!mounted || !actions.current) return;
    if (action == 'forward') {
      await openPage(
        context,
        ForwardMessagePage(app: widget.app, message: message),
      );
    }
    if (!mounted) return;
    if (action == 'favorite') {
      await runAction(context, () async {
        await actions.favorite(message, widget.conversation);
        if (mounted) {
          ScaffoldMessenger.of(context)
              .showSnackBar(const SnackBar(content: Text('已收藏')));
        }
      });
    }
    if (!mounted) return;
    if (action == 'report') {
      await openPage(
        context,
        reportPage(
          widget.app,
          'message',
          message.clientMsgID ?? message.serverMsgID ?? '',
        ),
      );
    }
    if (!mounted) return;
    if (action == 'delete' &&
        await confirmAction(context, '删除消息', '删除当前账号的这条消息记录？') &&
        mounted) {
      await runAction(
        context,
        () => actions.delete(message, widget.conversation),
      );
    }
    if (!mounted) return;
    if (action == 'save') {
      final kind = switch (message.contentType) {
        102 => 'image',
        104 => 'video',
        _ => 'file',
      };
      final url = switch (message.contentType) {
        102 => widget.app.api.origins.mediaUrl(
          message.pictureElem?.sourcePicture?.url ??
              message.pictureElem?.snapshotPicture?.url ??
              '',
        ),
        104 => widget.app.api.origins.mediaUrl(
          message.videoElem?.videoUrl ?? '',
        ),
        _ => widget.app.api.origins.mediaUrl(message.fileElem?.sourceUrl ?? ''),
      };
      final name = switch (message.contentType) {
        102 => 'image.jpg',
        104 => 'video.mp4',
        _ => message.fileElem?.fileName ?? '文件',
      };
      final localPath = switch (message.contentType) {
        104 => message.videoElem?.videoPath,
        105 => message.fileElem?.filePath,
        _ => message.pictureElem?.sourcePath,
      };
      await runAction(
        context,
        () => saveChatMedia(
          context,
          userId: widget.app.im.userId,
          url: url,
          localPath: localPath,
          name: name,
          kind: kind,
        ),
      );
    }
    if (!mounted) return;
    if (action == 'copy') {
      await copyWithFeedback(
        context,
        messageSummary(message),
        successMessage: '消息已复制',
      );
    }
    if (!mounted) return;
    if (action == 'quote' && chat.canSend) chat.setQuote(message);
    if (action == 'revoke' &&
        chat.canSend &&
        await confirmAction(
          context,
          adminRevoke ? '管理员撤回' : '撤回消息',
          adminRevoke
              ? '确认撤回 ${message.senderNickname ?? '该成员'} 的这条群消息？'
              : '撤回后对方将无法查看这条消息，是否继续？',
        ) &&
        mounted) {
      await runAction(context, () => chat.revoke(message));
    }
  }

  Widget _body(Message message) {
    final custom = customMessage(
      context,
      widget.app,
      message,
      conversation: widget.conversation,
    );
    if (custom != null) return custom;
    final media = mediaMessage(
      widget.app,
      message,
      context,
      voiceEnabled:
          !_voiceActive &&
          !widget.app.calls.active &&
          !widget.app.meetingActive,
    );
    if (media != null) return media;
    if (message.contentType == 102) {
      final raw =
          message.pictureElem?.snapshotPicture?.url ??
          message.pictureElem?.sourcePicture?.url ??
          '';
      final pendingPreview = kIsWeb &&
          message.sendID == widget.app.im.userId &&
          message.status != 2 &&
          raw.startsWith('blob:');
      final url = pendingPreview ? raw : widget.app.api.origins.mediaUrl(raw);
      if (url.isNotEmpty) {
        return GestureDetector(
          onTap: () => Navigator.push(
            context,
            MaterialPageRoute<void>(
              builder: (_) => ImageMessagePage(
                url: pendingPreview
                    ? raw
                    : widget.app.api.origins.mediaUrl(
                        message.pictureElem?.sourcePicture?.url ?? raw,
                      ),
                userId: widget.app.im.userId,
              ),
            ),
          ),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(12),
            child: CachedMediaView(
              url: url,
              userId: widget.app.im.userId,
              width: 210,
              height: 180,
              cacheWidth: (210 * MediaQuery.devicePixelRatioOf(context)).ceil(),
              fit: BoxFit.cover,
              error: const Padding(
                padding: EdgeInsets.all(20),
                child: Text('图片加载失败'),
              ),
            ),
          ),
        );
      }
    }
    return LinkText(
      messageSummary(message),
      style: const TextStyle(fontSize: 15, height: 1.55, color: LinkxTheme.ink),
    );
  }

  bool attachmentMenuOpen = false;
  Future<void> _showAttachments() async {
    if (!chat.canSend ||
        attachmentMenuOpen ||
        chat.sending ||
        picking ||
        _voiceActive) {
      return;
    }
    attachmentMenuOpen = true;
    FocusScope.of(context).unfocus();
    // Opening or dismissing this sheet never changes the draft or quote.
    final items = <(String, String, IconData)>[
      ('sticker', '表情', Icons.emoji_emotions_outlined),
      if ((widget.conversation.groupID ?? '').isNotEmpty)
        ('mention', '@群成员', Icons.alternate_email_rounded),
      if ((widget.conversation.groupID ?? '').isNotEmpty ||
          !officialService(
            widget.app.appConfig,
            widget.conversation.userID ?? '',
          ))
        (
          'packet',
          (widget.conversation.groupID ?? '').isEmpty ? 'USDT红包' : '群红包',
          Icons.redeem_outlined,
        ),
      ('image', '相册图片', Icons.photo_outlined),
      ('camera', '拍照', Icons.photo_camera_outlined),
      ('voice', '语音消息', Icons.mic_none_rounded),
      ('video', '相册视频', Icons.video_library_outlined),
      ('capture', '拍摄视频', Icons.videocam_outlined),
      ('file', '文件', Icons.insert_drive_file_outlined),
    ];
    String? selected;
    try {
      selected = await showModalBottomSheet<String>(
        context: context,
        isScrollControlled: true,
        useSafeArea: true,
        showDragHandle: true,
        requestFocus: false,
        backgroundColor: Colors.white,
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(26)),
        ),
        builder: (sheetContext) {
          _attachmentSheetContext = sheetContext;
          return SafeArea(
            top: false,
            child: ConstrainedBox(
              constraints: BoxConstraints(
                maxHeight: MediaQuery.sizeOf(sheetContext).height * .72,
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(24, 0, 12, 8),
                    child: Row(
                      children: [
                        const Expanded(
                          child: Text(
                            '更多功能',
                            style: TextStyle(
                              fontSize: 18,
                              fontWeight: FontWeight.w600,
                              color: LinkxTheme.ink,
                            ),
                          ),
                        ),
                        IconButton(
                          tooltip: '关闭附件面板',
                          onPressed: () => Navigator.pop(sheetContext),
                          icon: const Icon(
                            Icons.close_rounded,
                            color: LinkxTheme.muted,
                          ),
                        ),
                      ],
                    ),
                  ),
                  Flexible(
                    child: LayoutBuilder(
                      builder: (context, constraints) {
                        final fontScale =
                            MediaQuery.textScalerOf(context).scale(14) / 14;
                        final columns =
                            constraints.maxWidth >= 360 && fontScale <= 1.3
                            ? 3
                            : 2;
                        return GridView.builder(
                          key: const ValueKey('chat-attachment-grid'),
                          shrinkWrap: true,
                          padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                          gridDelegate:
                              SliverGridDelegateWithFixedCrossAxisCount(
                                crossAxisCount: columns,
                                mainAxisExtent: 86 + 22 * fontScale,
                                crossAxisSpacing: 8,
                                mainAxisSpacing: 8,
                              ),
                          itemCount: items.length,
                          itemBuilder: (context, index) {
                            final item = items[index];
                            return Semantics(
                              button: true,
                              child: Material(
                                color: Colors.white,
                                child: InkWell(
                                  key: ValueKey('attachment-${item.$1}'),
                                  borderRadius: BorderRadius.circular(18),
                                  onTap: () =>
                                      Navigator.pop(sheetContext, item.$1),
                                  child: Column(
                                    mainAxisAlignment: MainAxisAlignment.center,
                                    children: [
                                      Container(
                                        width: 54,
                                        height: 54,
                                        decoration: BoxDecoration(
                                          color: LinkxTheme.canvas,
                                          borderRadius: BorderRadius.circular(
                                            17,
                                          ),
                                        ),
                                        child: Icon(
                                          item.$3,
                                          size: 25,
                                          color: LinkxTheme.blue,
                                        ),
                                      ),
                                      const SizedBox(height: 9),
                                      Padding(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 4,
                                        ),
                                        child: Text(
                                          item.$2,
                                          maxLines: 2,
                                          overflow: TextOverflow.ellipsis,
                                          textAlign: TextAlign.center,
                                          style: const TextStyle(
                                            fontSize: 13,
                                            fontWeight: FontWeight.w500,
                                            color: LinkxTheme.ink,
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            );
                          },
                        );
                      },
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      );
    } finally {
      attachmentMenuOpen = false;
      _attachmentSheetContext = null;
    }
    if (selected != null && mounted) await _attachment(selected);
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: chat,
    builder: (context, _) {
      _indexMessages();
      return Scaffold(
        backgroundColor: LinkxTheme.canvas,
        appBar: AppBar(
          backgroundColor: Colors.white,
          surfaceTintColor: Colors.transparent,
          titleSpacing: 0,
          toolbarHeight: 68,
          actions: [
            if ((widget.conversation.groupID ?? '').isEmpty &&
                !officialService(
                  widget.app.appConfig,
                  widget.conversation.userID ?? '',
                ))
              PopupMenuButton<bool>(
                tooltip: '发起通话',
                icon: const Icon(Icons.call_outlined),
                itemBuilder: (_) => const [
                  PopupMenuItem(value: false, child: Text('语音通话')),
                  PopupMenuItem(value: true, child: Text('视频通话')),
                ],
                onSelected: (video) => runAction(context, () async {
                  if (widget.app.meetingActive) throw StateError('请先离开当前会议');
                  final id = widget.conversation.userID ?? '';
                  final info = await SocialService(widget.app).user(id);
                  if (info['friend'] != true ||
                      info['blocked'] == true ||
                      info['self'] == true) {
                    throw StateError('当前好友关系不允许通话');
                  }
                  await widget.app.calls.start(
                    userId: id,
                    name: widget.conversation.showName ?? '好友',
                    avatar: widget.conversation.faceURL ?? '',
                    withVideo: video,
                  );
                }),
              ),
            IconButton(
              tooltip: '聊天设置',
              icon: const Icon(Icons.more_horiz),
              onPressed: () => openPage(
                context,
                ConversationSettingsPage(
                  app: widget.app,
                  conversation: widget.conversation,
                ),
              ),
            ),
          ],
          title: Row(
            children: [
              UserAvatar(
                name: widget.conversation.showName ?? '聊天',
                url: widget.app.api.origins.mediaUrl(
                  widget.conversation.faceURL ?? '',
                ),
                radius: 18,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  widget.conversation.showName ?? '聊天',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 17,
                    fontWeight: FontWeight.w600,
                    color: LinkxTheme.ink,
                  ),
                ),
              ),
            ],
          ),
          bottom: const PreferredSize(
            preferredSize: Size.fromHeight(1),
            child: Divider(height: 1, color: LinkxTheme.line),
          ),
        ),
        body: Column(
          children: [
            if (chat.error != null && chat.error != '发送失败')
              MaterialBanner(
                content: Text(chat.error!),
                actions: [
                  TextButton(
                    onPressed: chat.loading ? null : chat.load,
                    child: const Text('刷新聊天'),
                  ),
                ],
              ),
            Expanded(
              child: chat.loading && chat.items.isEmpty
                  ? const Center(child: CircularProgressIndicator())
                  : ListView.builder(
                      key: const ValueKey('chat-history'),
                      controller: _scroll,
                      findChildIndexCallback: (key) => _messageIndices[key],
                      keyboardDismissBehavior:
                          ScrollViewKeyboardDismissBehavior.onDrag,
                      reverse: true,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 18,
                      ),
                      itemCount: chat.items.length + 1,
                      itemBuilder: (context, index) {
                        if (index == chat.items.length) {
                          return Center(
                            child: chat.hasMore
                                ? TextButton(
                                    onPressed: chat.loading
                                        ? null
                                        : () => chat.load(older: true),
                                    child: Text(
                                      chat.loading ? '加载中…' : '加载更早消息',
                                    ),
                                  )
                                : const Padding(
                                    padding: EdgeInsets.all(16),
                                    child: Text(
                                      '没有更多消息',
                                      style: TextStyle(
                                        fontSize: 12,
                                        color: LinkxTheme.muted,
                                      ),
                                    ),
                                  ),
                          );
                        }
                        final message =
                            chat.items[chat.items.length - index - 1];
                        final mine = message.sendID == widget.app.im.userId;
                        final position = chat.items.length - index - 1;
                        final timestamp =
                            message.sendTime ?? message.createTime ?? 0;
                        final previous = position > 0
                            ? chat.items[position - 1]
                            : null;
                        final showTime =
                            timestamp > 0 &&
                            (previous == null ||
                                timestamp -
                                        (previous.sendTime ??
                                            previous.createTime ??
                                            0) >=
                                    300000);
                        final system =
                            isRevokeNotice(message) ||
                            message.notificationElem != null;
                        return AnchoredChatMessage(
                          key: _messageKey(message),
                          controller: _scroll,
                          child: Column(
                            children: [
                              if (showTime)
                                Padding(
                                  padding: const EdgeInsets.only(
                                    top: 14,
                                    bottom: 18,
                                  ),
                                  child: Text(
                                    chatTimeLabel(timestamp),
                                    style: const TextStyle(
                                      fontSize: 11,
                                      color: LinkxTheme.muted,
                                    ),
                                  ),
                                ),
                              if (system)
                                Padding(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 32,
                                    vertical: 12,
                                  ),
                                  child: GestureDetector(
                                    onLongPress: () => _menu(message),
                                    child: Text(
                                      messageSummary(
                                        message,
                                        selfUserId: widget.app.im.userId,
                                      ),
                                      textAlign: TextAlign.center,
                                      style: const TextStyle(
                                        fontSize: 12,
                                        color: LinkxTheme.muted,
                                        height: 1.6,
                                      ),
                                    ),
                                  ),
                                )
                              else
                                Align(
                                  alignment: mine
                                      ? Alignment.centerRight
                                      : Alignment.centerLeft,
                                  child: Padding(
                                    padding: const EdgeInsets.symmetric(
                                      vertical: 7,
                                    ),
                                    child: Row(
                                      mainAxisSize: MainAxisSize.min,
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        if (!mine)
                                          Padding(
                                            padding: const EdgeInsets.only(
                                              right: 8,
                                            ),
                                            child: UserAvatar(
                                              name:
                                                  message.senderNickname ?? '',
                                              url: widget.app.api.origins
                                                  .mediaUrl(
                                                    message.senderFaceUrl ?? '',
                                                  ),
                                              radius: 19,
                                            ),
                                          ),
                                        if (chat.isFailed(message) &&
                                            chat.canSend)
                                          Tooltip(
                                            message: '重试发送',
                                            child: TextButton.icon(
                                              onPressed:
                                                  chat.sending || _voiceActive
                                                  ? null
                                                  : () => runAction(
                                                      context,
                                                      () => chat.retryFailed(
                                                        message,
                                                      ),
                                                    ),
                                              icon: const Icon(
                                                Icons.refresh,
                                                size: 18,
                                              ),
                                              label: const Text('重试'),
                                            ),
                                          ),
                                        Flexible(
                                          child: ConstrainedBox(
                                            constraints: BoxConstraints(
                                              maxWidth:
                                                  (MediaQuery.sizeOf(context)
                                                              .width *
                                                          .76)
                                                      .clamp(0, 560)
                                                      .toDouble(),
                                            ),
                                            child: Column(
                                              crossAxisAlignment: mine
                                                  ? CrossAxisAlignment.end
                                                  : CrossAxisAlignment.start,
                                              children: [
                                                if (!mine &&
                                                    (widget
                                                                .conversation
                                                                .groupID ??
                                                            '')
                                                        .isNotEmpty)
                                                  Text(
                                                    message.senderNickname ??
                                                        '',
                                                    maxLines: 1,
                                                    overflow:
                                                        TextOverflow.ellipsis,
                                                    style: const TextStyle(
                                                      fontSize: 11,
                                                      color: LinkxTheme.muted,
                                                    ),
                                                  ),
                                                GestureDetector(
                                                  onLongPress: () =>
                                                      _menu(message),
                                                  child: Container(
                                                    padding:
                                                        ordinaryPacketCard(
                                                              message,
                                                            ) !=
                                                            null
                                                        ? EdgeInsets.zero
                                                        : const EdgeInsets.symmetric(
                                                            horizontal: 14,
                                                            vertical: 11,
                                                          ),
                                                    decoration: BoxDecoration(
                                                      color:
                                                          ordinaryPacketCard(
                                                                message,
                                                              ) !=
                                                              null
                                                          ? Colors.transparent
                                                          : mine
                                                          ? const Color(
                                                              0xFFE6EEFF,
                                                            )
                                                          : Colors.white,
                                                      border:
                                                          ordinaryPacketCard(
                                                                message,
                                                              ) !=
                                                              null
                                                          ? null
                                                          : Border.all(
                                                              color: mine
                                                                  ? const Color(
                                                                      0xFFDBE6FC,
                                                                    )
                                                                  : const Color(
                                                                      0xFFE9EDF3,
                                                                    ),
                                                            ),
                                                      borderRadius: BorderRadius.only(
                                                        topLeft:
                                                            Radius.circular(
                                                              mine ? 16 : 5,
                                                            ),
                                                        topRight:
                                                            Radius.circular(
                                                              mine ? 5 : 16,
                                                            ),
                                                        bottomLeft:
                                                            const Radius.circular(
                                                              16,
                                                            ),
                                                        bottomRight:
                                                            const Radius.circular(
                                                              16,
                                                            ),
                                                      ),
                                                    ),
                                                    child: _body(message),
                                                  ),
                                                ),
                                                if (mine &&
                                                    !isRevokeNotice(message))
                                                  InkWell(
                                                    onTap:
                                                        !chat.isPending(
                                                              message,
                                                            ) &&
                                                            hasGroupReadStats(
                                                              message,
                                                              widget
                                                                  .conversation,
                                                              widget
                                                                  .app
                                                                  .im
                                                                  .userId,
                                                            )
                                                        ? () => openPage(
                                                            context,
                                                            GroupReadPage(
                                                              app: widget.app,
                                                              message: message,
                                                              conversation: widget
                                                                  .conversation,
                                                              onStatus: (status) =>
                                                                  chat.updateGroupReadStatus(
                                                                    message.clientMsgID ??
                                                                        '',
                                                                    GroupHasReadInfo.fromJson(
                                                                      status
                                                                          .counts,
                                                                    ),
                                                                  ),
                                                            ),
                                                          )
                                                        : null,
                                                    child: Padding(
                                                      padding:
                                                          const EdgeInsets.symmetric(
                                                            vertical: 5,
                                                          ),
                                                      child: Text(
                                                        chat.failureLabel(
                                                              message,
                                                            ) ??
                                                            chat.pendingLabel(
                                                              message,
                                                            ) ??
                                                            messageDeliveryStatus(
                                                              message,
                                                              group:
                                                                  (widget.conversation.groupID ??
                                                                          '')
                                                                      .isNotEmpty,
                                                            ),
                                                        style: const TextStyle(
                                                          fontSize: 11,
                                                          color:
                                                              LinkxTheme.muted,
                                                        ),
                                                      ),
                                                    ),
                                                  ),
                                              ],
                                            ),
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                            ],
                          ),
                        );
                      },
                    ),
            ),
            DecoratedBox(
              decoration: const BoxDecoration(
                color: Colors.white,
                border: Border(top: BorderSide(color: LinkxTheme.line)),
              ),
              child: SafeArea(
                top: false,
                child: chat.sendBlockedReason != null
                    ? _ReadOnlyChatNotice(
                        message: chat.sendBlockedReason!,
                        onRetry:
                            widget.app.im.groupAccess(
                                  widget.conversation.groupID ?? '',
                                ) ==
                                GroupAccessState.unknown
                            ? () => runAction(context, chat.refreshGroupAccess)
                            : null,
                      )
                    : Container(
                        color: Colors.white,
                        padding: const EdgeInsets.fromLTRB(4, 8, 8, 8),
                        child: Column(
                          children: [
                            if (_interruptedMedia)
                              ListTile(
                                dense: true,
                                leading: const Icon(
                                  Icons.info_outline,
                                  size: 20,
                                  color: LinkxTheme.muted,
                                ),
                                title: const Text(
                                  '上次选择的照片或视频被系统中断，请重新选择后发送',
                                  style: TextStyle(fontSize: 12),
                                ),
                                trailing: IconButton(
                                  tooltip: '关闭提示',
                                  onPressed: () =>
                                      setState(() => _interruptedMedia = false),
                                  icon: const Icon(Icons.close, size: 18),
                                ),
                              ),
                            if (_mediaStatus != null)
                              Padding(
                                padding: const EdgeInsets.fromLTRB(
                                  14,
                                  0,
                                  14,
                                  8,
                                ),
                                child: Row(
                                  children: [
                                    const SizedBox(
                                      width: 14,
                                      height: 14,
                                      child: CircularProgressIndicator(
                                        strokeWidth: 2,
                                      ),
                                    ),
                                    const SizedBox(width: 8),
                                    Expanded(
                                      child: Text(
                                        _mediaStatus!,
                                        style: const TextStyle(
                                          fontSize: 12,
                                          color: LinkxTheme.muted,
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            if (chat.quote != null)
                              ListTile(
                                dense: true,
                                leading: const Icon(
                                  Icons.reply_rounded,
                                  size: 20,
                                  color: LinkxTheme.muted,
                                ),
                                title: Text(
                                  '回复：${messageSummary(chat.quote)}',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                                trailing: IconButton(
                                  tooltip: '取消回复',
                                  onPressed: () => chat.setQuote(null),
                                  icon: const Icon(Icons.close),
                                ),
                              ),
                            ChatComposer(
                              controller: _input,
                              focusNode: _inputFocus,
                              sending: chat.sending,
                              picking: picking || _voiceActive,
                              voiceMode: _voiceMode,
                              voiceInput: _voiceMode
                                  ? VoiceCapture(
                                      key: ValueKey(
                                        'voice-capture-${widget.app.im.userId}',
                                      ),
                                      userId: widget.app.im.userId,
                                      enabled:
                                          !picking &&
                                          (!chat.sending || _voiceActive) &&
                                          !widget.app.calls.active &&
                                          !widget.app.meetingActive &&
                                          (ModalRoute.of(context)?.isCurrent ??
                                              true),
                                      beforeStart: _beforeVoice,
                                      onRecorded: _sendVoice,
                                      onActiveChanged: (active) {
                                        WidgetsBinding.instance
                                            .addPostFrameCallback((_) {
                                              if (mounted &&
                                                  _voiceActive != active) {
                                                setState(
                                                  () => _voiceActive = active,
                                                );
                                              }
                                            });
                                      },
                                    )
                                  : null,
                              onVoice: () => _setVoiceMode(!_voiceMode),
                              onAttachments: _showAttachments,
                              onSend: _send,
                            ),
                          ],
                        ),
                      ),
              ),
            ),
          ],
        ),
      );
    },
  );
}
