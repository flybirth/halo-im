import 'dart:async';

import 'package:flutter/material.dart';

import '../app_controller.dart';
import '../theme.dart';
import 'shared.dart';

class NotificationsPage extends StatefulWidget {
  const NotificationsPage({super.key, required this.app});
  final AppController app;
  @override
  State<NotificationsPage> createState() => _NotificationsPageState();
}

class _NotificationsPageState extends State<NotificationsPage>
    with WidgetsBindingObserver {
  bool checking = true;
  bool busy = false;
  bool openingSettings = false;
  bool statusUnavailable = false;
  int _statusRequest = 0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    unawaited(_refresh());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _statusRequest++;
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) unawaited(_refresh());
  }

  Future<void> _refresh() async {
    if (!mounted) return;
    final request = ++_statusRequest;
    try {
      await widget.app.push.readStatus().timeout(const Duration(seconds: 6));
      if (!mounted || request != _statusRequest) return;
      setState(() {
        checking = false;
        statusUnavailable = false;
      });
    } catch (_) {
      if (!mounted || request != _statusRequest) return;
      setState(() {
        checking = false;
        statusUnavailable = true;
      });
    }
  }

  Future<void> _retry() async {
    if (busy || openingSettings) return;
    setState(() => busy = true);
    try {
      // An unavailable status is not proof that the service needs rebinding.
      // Only an explicit service retry repairs the existing binding once.
      if (!statusUnavailable &&
          widget.app.push.native['notification_permission'] is bool) {
        await widget.app.push.start(requestPermission: false, force: true);
      }
      await _refresh();
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> _openSettings() async {
    if (openingSettings || busy) return;
    setState(() => openingSettings = true);
    try {
      await runAction(context, () async {
        try {
          await widget.app.push.channel
              .invokeMethod<void>('settings')
              .timeout(const Duration(seconds: 6));
        } catch (_) {
          // Opening settings never grants permission or marks push as ready.
          throw StateError('暂时无法打开通知设置，请在手机设置中找到 Halo');
        }
      });
    } finally {
      if (mounted) setState(() => openingSettings = false);
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.app.push,
    builder: (context, _) {
      final push = widget.app.push;
      final allowed = push.native['notification_permission'];
      final unknown = checking || statusUnavailable || allowed is! bool;
      final enabled = allowed == true && !unknown;
      final messagesBlocked =
          enabled && push.native['message_channel_enabled'] == false;
      final state = '${push.native['state'] ?? ''}';
      final restricted = state == 'background_restricted';
      final issue =
          push.error.isNotEmpty ||
          const {
            'unauthorized',
            'registration_failed',
            'background_restricted',
            'disconnected',
            'disabled',
            'invalid_event',
          }.contains(state);
      final title = !push.supported
          ? '当前设备暂不支持消息通知'
          : checking
          ? '正在查看通知设置'
          : unknown
          ? '暂时无法获取通知状态'
          : messagesBlocked
          ? '新消息提醒已关闭'
          : enabled
          ? '系统通知已开启'
          : '开启新消息提醒';
      final description = !push.supported
          ? '你仍可在应用内查看新消息。'
          : checking
          ? '请稍候…'
          : unknown
          ? '请稍后重试，也可以前往系统设置查看。'
          : messagesBlocked
          ? '系统通知已开启，但聊天消息提醒被关闭。请在系统设置中开启。'
          : enabled
          ? '你可以在系统设置中调整声音、横幅和锁屏提醒。'
          : '开启后可显示新消息提醒；提醒可能受网络和手机后台限制影响。';

      return Scaffold(
        appBar: AppBar(title: const Text('消息通知')),
        body: SafeArea(
          top: false,
          child: ListView(
            padding: const EdgeInsets.all(20),
            children: [
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Container(
                        width: 48,
                        height: 48,
                        decoration: BoxDecoration(
                          color: Theme.of(context).colorScheme.primaryContainer,
                          borderRadius: BorderRadius.circular(14),
                        ),
                        child: Icon(
                          enabled && !messagesBlocked
                              ? Icons.notifications_active_outlined
                              : Icons.notifications_none_rounded,
                          color: LinkxTheme.blue,
                        ),
                      ),
                      const SizedBox(height: 20),
                      Text(
                        title,
                        style: Theme.of(context).textTheme.titleLarge,
                      ),
                      const SizedBox(height: 8),
                      Text(
                        description,
                        style: Theme.of(context).textTheme.bodyMedium,
                      ),
                      if (push.supported && !checking) ...[
                        const SizedBox(height: 24),
                        if (enabled && !messagesBlocked)
                          OutlinedButton(
                            onPressed: openingSettings || busy
                                ? null
                                : _openSettings,
                            child: const Text('通知设置'),
                          )
                        else
                          FilledButton(
                            onPressed: openingSettings || busy
                                ? null
                                : _openSettings,
                            child: Text(
                              openingSettings
                                  ? '正在打开…'
                                  : unknown
                                  ? '查看系统设置'
                                  : '去开启',
                            ),
                          ),
                      ],
                    ],
                  ),
                ),
              ),
              if (push.supported &&
                  !checking &&
                  (unknown || (enabled && !messagesBlocked && issue)))
                Padding(
                  padding: const EdgeInsets.only(top: 20, left: 4, right: 4),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (enabled) ...[
                        Text(
                          restricted ? '后台提醒受限' : '消息提醒暂不可用',
                          style: Theme.of(context).textTheme.titleSmall,
                        ),
                        const SizedBox(height: 6),
                        Text(
                          restricted
                              ? '请在手机设置中允许 Halo 在后台运行，减少提醒延迟。'
                              : '请检查网络连接后重试。你仍可在应用内查看消息。',
                          style: Theme.of(context).textTheme.bodyMedium,
                        ),
                      ],
                      TextButton(
                        onPressed: busy || openingSettings
                            ? null
                            : () => runAction(context, _retry),
                        child: Text(busy ? '正在重试…' : '重试'),
                      ),
                    ],
                  ),
                ),
            ],
          ),
        ),
      );
    },
  );
}
