import 'dart:async';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/api_error.dart';
import '../core/file_attachment.dart';
import '../theme.dart';

typedef AttachmentPicker = Future<PlatformFile?> Function();
typedef AttachmentPrepare = Future<PreparedFileAttachment> Function(
  PlatformFile file, {
  bool Function()? isCancelled,
});
typedef AttachmentDiscard = Future<void> Function(PreparedFileAttachment file);
typedef AttachmentSend = Future<void> Function(
  PreparedFileAttachment file, {
  VoidCallback? onQueued,
});

// A timeout cannot dismiss a native document picker. Keep the lock until the
// underlying operation actually settles, even if its original page is gone.
class _NativePickerGate {
  static bool pending = false;

  static Future<PlatformFile?> pick(AttachmentPicker picker) async {
    if (pending) throw PlatformException(code: 'multiple_request');
    pending = true;
    try {
      return await picker();
    } finally {
      pending = false;
    }
  }
}

/// Selects and prepares a document before the user explicitly sends it.
///
/// [onSend]'s onQueued callback transfers ownership immediately, allowing this
/// page to close while the chat shows upload progress. Before that callback a
/// thrown exception leaves ownership here. A queued file is never discarded.
class FileAttachmentPage extends StatefulWidget {
  const FileAttachmentPage({
    super.key,
    required this.userId,
    required this.onSend,
    this.picker,
    this.prepare,
    this.discard,
    this.pickerTimeout = const Duration(minutes: 2),
  });

  final String userId;
  final AttachmentSend onSend;
  final AttachmentPicker? picker;
  final AttachmentPrepare? prepare;
  final AttachmentDiscard? discard;
  final Duration pickerTimeout;

  @override
  State<FileAttachmentPage> createState() => _FileAttachmentPageState();
}

class _FileAttachmentPageState extends State<FileAttachmentPage> {
  late final FileAttachmentPreparer _preparer;
  PreparedFileAttachment? _prepared;
  bool _selecting = false;
  bool _preparing = false;
  bool _pickerTimedOut = false;
  bool _sending = false;
  bool _queued = false;
  int _generation = 0;
  String? _error;
  Timer? _pickerTimer;

  @override
  void initState() {
    super.initState();
    _preparer = FileAttachmentPreparer.forUser(widget.userId);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(_choose());
    });
  }

  Future<void> _discard(PreparedFileAttachment file) async {
    try {
      await (widget.discard ?? _preparer.discard)(file);
    } catch (_) {
      // Best-effort local cleanup must not produce a detached async error.
    }
  }

  Future<void> _choose() async {
    if (_selecting || _preparing || _sending) return;
    final generation = ++_generation;
    setState(() {
      _selecting = true;
      _pickerTimedOut = false;
      _error = null;
    });
    _pickerTimer = Timer(widget.pickerTimeout, () {
      if (!mounted || generation != _generation || !_selecting) return;
      ++_generation;
      setState(() {
        _pickerTimedOut = true;
        _error = '文件选择尚未完成。请先在系统文件页取消；如果文件页没有出现，可返回聊天后重新打开 App 再试。';
      });
    });
    try {
      final selected = await _NativePickerGate.pick(
        widget.picker ?? () => FilePicker.pickFile(type: FileType.any),
      );
      _pickerTimer?.cancel();
      if (!mounted) return;
      if (generation != _generation) {
        setState(() => _selecting = false);
        return;
      }
      setState(() => _selecting = false);
      if (selected == null) return;
      setState(() => _preparing = true);
      final AttachmentPrepare prepare = widget.prepare ?? _preparer.prepare;
      final ready = await prepare(
        selected,
        isCancelled: () => !mounted || generation != _generation,
      );
      if (!mounted || generation != _generation) {
        await _discard(ready);
        return;
      }
      final previous = _prepared;
      setState(() {
        _prepared = ready;
        _preparing = false;
      });
      if (previous != null) unawaited(_discard(previous));
    } catch (error) {
      _pickerTimer?.cancel();
      if (!mounted) return;
      if (generation != _generation) {
        setState(() => _selecting = false);
        return;
      }
      setState(() {
        _selecting = false;
        _preparing = false;
        _error = _selectionError(error);
      });
    }
  }

  Future<void> _send() async {
    final file = _prepared;
    if (file == null || _sending || _selecting || _preparing) return;
    setState(() {
      _sending = true;
      _error = null;
    });
    try {
      await widget.onSend(file, onQueued: _transferToQueue);
      // Also supports senders that transfer ownership only on completion.
      _transferToQueue();
    } catch (_) {
      _sending = false;
      // The chat owns any terminal failure/unknown result after onQueued.
      // Neither a late error nor page disposal may delete its retry copy.
      if (_queued) return;
      if (!mounted) {
        _prepared = null;
        await _discard(file);
        return;
      }
      setState(() {
        _error = '文件暂时未能发送，请重试。';
      });
    }
  }

  void _transferToQueue() {
    if (_queued) return;
    _queued = true;
    _prepared = null;
    _sending = false;
    if (!mounted) return;
    final navigator = Navigator.of(context);
    final route = ModalRoute.of(context);
    if (route != null && !route.isCurrent) {
      navigator.removeRoute(route);
    } else {
      navigator.pop();
    }
  }

  @override
  void dispose() {
    ++_generation;
    _pickerTimer?.cancel();
    final file = _prepared;
    // An in-flight send might already be owned by the message queue. Its
    // completion handler handles cleanup only when ownership did not transfer.
    if (file != null && !_sending) unawaited(_discard(file));
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final file = _prepared;
    final busy = _preparing || (_selecting && !_pickerTimedOut);
    final canChoose = !_selecting && !_preparing && !_sending;
    return Scaffold(
      appBar: AppBar(title: const Text('发送文件')),
      body: SafeArea(
        top: false,
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(20, 24, 20, 24),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Container(
                padding: const EdgeInsets.all(20),
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(20),
                  border: Border.all(color: LinkxTheme.line),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Container(
                      width: 56,
                      height: 56,
                      decoration: BoxDecoration(
                        color: const Color(0xFFEAF0FF),
                        borderRadius: BorderRadius.circular(16),
                      ),
                      child: const Icon(
                        Icons.description_outlined,
                        size: 28,
                        color: LinkxTheme.blue,
                      ),
                    ),
                    const SizedBox(height: 20),
                    Text(
                      file?.name ?? '选择要发送的文件',
                      maxLines: 4,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.titleLarge,
                    ),
                    const SizedBox(height: 8),
                    Text(
                      file == null ? '支持文档、表格、压缩包等文件' : _size(file.bytes),
                      style: Theme.of(context).textTheme.bodyMedium
                          ?.copyWith(color: LinkxTheme.muted),
                    ),
                    const SizedBox(height: 20),
                    const Divider(),
                    const SizedBox(height: 16),
                    Text(
                      file == null ? '单个文件最大 90 MB' : '确认无误后，点击下方按钮发送',
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ],
                ),
              ),
              if (busy || _sending) ...[
                const SizedBox(height: 20),
                Semantics(
                  liveRegion: true,
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Padding(
                        padding: EdgeInsets.only(top: 3),
                        child: SizedBox.square(
                          dimension: 18,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Text(
                          _sending
                              ? '正在提交发送，可返回聊天查看状态…'
                              : _preparing
                              ? '正在准备文件，请稍候…'
                              : '请在系统文件页选择文件…',
                          style: Theme.of(context).textTheme.bodyMedium,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
              if (_error != null) ...[
                const SizedBox(height: 20),
                Semantics(
                  liveRegion: true,
                  child: Text(
                    _error!,
                    style: Theme.of(context).textTheme.bodyMedium
                        ?.copyWith(color: const Color(0xFFB13937)),
                  ),
                ),
              ],
              const SizedBox(height: 28),
              if (file != null) ...[
                FilledButton(
                  onPressed: canChoose ? _send : null,
                  child: Text(_sending ? '正在发送…' : '发送文件'),
                ),
                const SizedBox(height: 12),
                OutlinedButton(
                  onPressed: canChoose ? _choose : null,
                  child: const Text('重新选择'),
                ),
              ] else
                FilledButton(
                  onPressed: canChoose ? _choose : null,
                  child: const Text('选择文件'),
                ),
              const SizedBox(height: 8),
              TextButton(
                onPressed: () => Navigator.of(context).maybePop(),
                child: Text(_sending ? '返回聊天' : '取消'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

String _size(int bytes) {
  if (bytes >= 1024 * 1024) {
    return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
  }
  if (bytes >= 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
  return '$bytes B';
}

String _selectionError(Object error) {
  if (error is ApiError) return error.message;
  if (error is PlatformException) {
    final code = error.code.toLowerCase();
    if (code == 'multiple_request' || code.contains('already_active')) {
      return '已有文件选择窗口打开，请先完成或取消上一次选择。';
    }
    if (code.contains('permission') || code.contains('denied')) {
      return '无法访问这个文件，请在系统文件页允许访问，或选择其他文件。';
    }
    if (code == 'load_failed') {
      return '文件尚未准备好，请先在“文件”App 中下载到本机，再重新选择。';
    }
  }
  return '暂时无法选择文件，请重新选择。';
}
