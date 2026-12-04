import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../app_controller.dart';
import '../theme.dart';

/// Owns loading, retry and mutation state for a detail screen. A failed mutation
/// stays on the page; it is never presented as success or automatically replayed.
class DataPage<T> extends StatefulWidget {
  const DataPage({
    super.key,
    required this.title,
    required this.load,
    required this.content,
    this.initialData,
    this.changes,
    this.actions = const [],
    this.showRefresh = true,
  });
  final String title;
  final Future<T> Function() load;
  final T? initialData;
  final Widget Function(BuildContext context, T data, DataPageState<T> state)
  content;
  final Stream<void>? changes;
  final List<Widget> actions;
  final bool showRefresh;
  @override
  State<DataPage<T>> createState() => DataPageState<T>();
}

class DataPageState<T> extends State<DataPage<T>> {
  T? data;
  String? error;
  bool loading = true, busy = false, refreshing = false;
  int _request = 0;
  Future<void>? _reload;
  bool _reloadAgain = false;
  StreamSubscription<void>? _subscription;
  @override
  void initState() {
    super.initState();
    data = widget.initialData;
    loading = data == null;
    _subscription = widget.changes?.listen((_) => reload());
    reload();
  }

  @override
  void dispose() {
    _request++;
    _subscription?.cancel();
    super.dispose();
  }

  Future<void> reload() {
    if (!mounted) return Future<void>.value();
    final pending = _reload;
    if (pending != null) {
      // Burst events can invalidate in-flight data; collapse them into one
      // trailing fetch rather than issuing a request for every notification.
      _reloadAgain = true;
      return pending;
    }
    final completion = Completer<void>();
    _reload = completion.future;
    unawaited(() async {
      try {
        do {
          _reloadAgain = false;
          await _loadOnce();
        } while (mounted && _reloadAgain);
      } finally {
        _reload = null;
        completion.complete();
      }
    }());
    return completion.future;
  }

  Future<void> _loadOnce() async {
    final request = ++_request;
    if (!loading) setState(() => refreshing = true);
    try {
      final value = await widget.load();
      if (!mounted || request != _request) return;
      setState(() {
        data = value;
        error = null;
        loading = false;
        refreshing = false;
      });
    } catch (e) {
      if (!mounted || request != _request) return;
      setState(() {
        error = friendlyError(e);
        loading = false;
        refreshing = false;
      });
    }
  }

  Future<bool> mutate(Future<void> Function() operation) async {
    if (!mounted || busy) return false;
    setState(() => busy = true);
    var succeeded = false;
    try {
      await operation();
      succeeded = true;
      if (mounted) await reload();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(friendlyError(e))));
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
    return succeeded;
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: Text(widget.title),
      actions: [
        ...widget.actions,
        if (widget.showRefresh)
          IconButton(
            tooltip: '刷新',
            onPressed: busy || refreshing ? null : reload,
            icon: const Icon(Icons.refresh),
          ),
      ],
    ),
    body: loading
        ? const Center(child: CircularProgressIndicator())
        : error != null && data == null
        ? StateMessage(error!, retry: reload)
        : Stack(
            children: [
              Column(
                children: [
                  if (error != null)
                    MaterialBanner(
                      content: Text(error!),
                      leading: const Icon(Icons.cloud_off_rounded),
                      actions: [
                        TextButton(
                          onPressed: refreshing ? null : reload,
                          child: const Text('重试'),
                        ),
                      ],
                    ),
                  Expanded(
                    child: AbsorbPointer(
                      absorbing: busy,
                      child: widget.content(context, data as T, this),
                    ),
                  ),
                ],
              ),
              if (busy || refreshing)
                const Positioned(
                  top: 0,
                  left: 0,
                  right: 0,
                  child: LinearProgressIndicator(minHeight: 2),
                ),
            ],
          ),
  );
}

Future<String?> promptText(
  BuildContext context,
  String title, {
  String initial = '',
  int maxLength = 100,
  bool allowEmpty = false,
  int lines = 1,
}) => showDialog<String>(
  context: context,
  builder: (_) => _TextPromptDialog(
    title: title,
    initial: initial,
    maxLength: maxLength,
    allowEmpty: allowEmpty,
    lines: lines,
  ),
);

/// The field owns its controller until its route has actually left the tree.
/// A fixed disposal delay can race accessibility/custom route transitions.
class _TextPromptDialog extends StatefulWidget {
  const _TextPromptDialog({
    required this.title,
    required this.initial,
    required this.maxLength,
    required this.allowEmpty,
    required this.lines,
  });
  final String title, initial;
  final int maxLength, lines;
  final bool allowEmpty;
  @override
  State<_TextPromptDialog> createState() => _TextPromptDialogState();
}

class _TextPromptDialogState extends State<_TextPromptDialog> {
  late final input = TextEditingController(text: widget.initial);
  final form = GlobalKey<FormState>();
  bool closing = false;
  @override
  void dispose() {
    input.dispose();
    super.dispose();
  }

  void submit() {
    if (closing || !form.currentState!.validate()) return;
    close(input.text.trim());
  }

  void close(String? value) {
    if (closing) return;
    closing = true;
    Navigator.pop(context, value);
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    scrollable: true,
    title: Text(widget.title),
    content: Form(
      key: form,
      child: TextFormField(
        controller: input,
        autofocus: true,
        maxLength: widget.maxLength,
        minLines: widget.lines,
        maxLines: widget.lines,
        textInputAction: widget.lines == 1
            ? TextInputAction.done
            : TextInputAction.newline,
        onFieldSubmitted: widget.lines == 1 ? (_) => submit() : null,
        validator: (value) =>
            !widget.allowEmpty && (value ?? '').trim().isEmpty ? '请填写内容' : null,
      ),
    ),
    actions: [
      TextButton(onPressed: () => close(null), child: const Text('取消')),
      FilledButton(onPressed: submit, child: const Text('确认')),
    ],
  );
}

class UserAvatar extends StatelessWidget {
  const UserAvatar({
    super.key,
    required this.name,
    this.url = '',
    this.radius = 24,
  });
  final String name;
  final String url;
  final double radius;
  @override
  Widget build(BuildContext context) {
    const palette = [
      Color(0xFFE8EEFF),
      Color(0xFFE5F3F0),
      Color(0xFFFFEEDC),
      Color(0xFFF0EAFB),
    ];
    final color =
        palette[name.runes.fold(0, (sum, rune) => sum + rune) % palette.length];
    final pixels = (radius * 2 * MediaQuery.devicePixelRatioOf(context)).ceil();
    return Semantics(
      label: name,
      image: true,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(radius * 0.62),
        child: Container(
          width: radius * 2,
          height: radius * 2,
          color: color,
          alignment: Alignment.center,
          child: url.isEmpty
              ? _label()
              : Image.network(
                  url,
                  width: radius * 2,
                  height: radius * 2,
                  cacheWidth: pixels,
                  cacheHeight: pixels,
                  fit: BoxFit.cover,
                  excludeFromSemantics: true,
                  errorBuilder: (_, _, _) => _label(),
                ),
        ),
      ),
    );
  }

  Widget _label() => Text(
    name.isEmpty ? 'L' : name.characters.first,
    textScaler: TextScaler.noScaling,
    style: TextStyle(
      color: LinkxTheme.ink,
      fontSize: radius * 0.8,
      fontWeight: FontWeight.w600,
    ),
  );
}

class StateMessage extends StatelessWidget {
  const StateMessage(this.text, {super.key, this.retry});
  final String text;
  final VoidCallback? retry;
  @override
  Widget build(BuildContext context) => Center(
    child: SingleChildScrollView(
      padding: const EdgeInsets.all(24),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 64,
            height: 64,
            margin: const EdgeInsets.only(bottom: 18),
            decoration: BoxDecoration(
              color: const Color(0xFFEBF0FA),
              borderRadius: BorderRadius.circular(22),
            ),
            child: Icon(
              retry == null ? Icons.forum_outlined : Icons.cloud_off_rounded,
              color: LinkxTheme.muted,
              size: 27,
            ),
          ),
          Text(
            text,
            textAlign: TextAlign.center,
            style: const TextStyle(
              color: LinkxTheme.muted,
              fontSize: 14,
              height: 1.6,
            ),
          ),
          if (retry != null)
            Padding(
              padding: const EdgeInsets.only(top: 16),
              child: OutlinedButton(onPressed: retry, child: const Text('重试')),
            ),
        ],
      ),
    ),
  );
}

Future<void> runAction(
  BuildContext context,
  Future<void> Function() action,
) async {
  try {
    await action();
  } catch (error) {
    if (!context.mounted) return;
    final text = friendlyError(error);
    if (text == '发送失败') return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
  }
}

/// Report actual clipboard completion, not just a button tap. Keep the latest
/// feedback visible without queueing stale success toasts on repeated copies.
Future<void> copyWithFeedback(
  BuildContext context,
  String text, {
  String successMessage = '已复制',
}) async {
  if (!context.mounted) return;
  void show(String message) {
    if (!context.mounted) return;
    final media = MediaQuery.of(context);
    final view = View.of(context);
    // Android's system clipboard preview sits at the bottom of the display.
    // Keep our confirmation above it, without overflowing small/keyboard views.
    final bottom = Theme.of(context).platform == TargetPlatform.android
        ? (media.size.height -
                  view.viewInsets.bottom / view.devicePixelRatio -
                  media.padding.vertical -
                  kToolbarHeight -
                  kBottomNavigationBarHeight -
                  80)
              .clamp(16.0, 144.0)
        : 16.0;
    ScaffoldMessenger.of(context)
      ..removeCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(message),
          behavior: SnackBarBehavior.floating,
          margin: EdgeInsets.fromLTRB(16, 0, 16, bottom),
          duration: const Duration(seconds: 2),
        ),
      );
  }

  if (text.trim().isEmpty) {
    show('暂无可复制的内容');
    return;
  }
  try {
    await Clipboard.setData(ClipboardData(text: text));
  } catch (_) {
    show('复制失败，请重试');
    return;
  }
  show(successMessage);
}

Future<bool> confirmAction(
  BuildContext context,
  String title,
  String body,
) async {
  var closing = false;
  return await showDialog<bool>(
        context: context,
        builder: (context) {
          void finish(bool accepted) {
            if (closing) return;
            closing = true;
            Navigator.pop(context, accepted);
          }

          return AlertDialog(
            scrollable: true,
            title: Text(title),
            content: Text(body),
            actions: [
              TextButton(
                onPressed: () => finish(false),
                child: const Text('取消'),
              ),
              FilledButton(
                onPressed: () => finish(true),
                child: const Text('确认'),
              ),
            ],
          );
        },
      ) ??
      false;
}
