import 'dart:async';

import 'package:flutter/material.dart';

import '../app_controller.dart';
import '../calls/call_controller.dart';
import '../theme.dart';
import '../notifications/push_controller.dart';
import 'account_page.dart';
import 'chat_page.dart';
import 'contacts_page.dart';
import 'discover_page.dart';
import 'inbox_page.dart';

class HomePage extends StatefulWidget {
  const HomePage({super.key, required this.app});
  final AppController app;
  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> with WidgetsBindingObserver {
  bool routingPush = false, foreground = false;
  String lastCallPhase = '';
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    foreground =
        WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed;
    widget.app.nativeCalls.foreground(foreground);
    widget.app.push.foreground(foreground);
    widget.app.push.addListener(_pendingPush);
    widget.app.calls.addListener(_callChanged);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) widget.app.push.start();
    });
  }

  void _callChanged() {
    if (lastCallPhase == widget.app.calls.phase.name) return;
    lastCallPhase = widget.app.calls.phase.name;
    if (!widget.app.calls.active ||
        widget.app.calls.phase.name == 'connected') {
      unawaited(widget.app.push.clearCall());
    }
    if (!widget.app.calls.active ||
        widget.app.calls.phase == CallPhase.ringing) {
      _pendingPush();
    }
  }

  @override
  void didUpdateWidget(covariant HomePage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.app == widget.app) return;
    oldWidget.app.push.removeListener(_pendingPush);
    oldWidget.app.calls.removeListener(_callChanged);
    widget.app.push.addListener(_pendingPush);
    widget.app.calls.addListener(_callChanged);
    widget.app.nativeCalls.foreground(foreground);
    widget.app.push.foreground(foreground);
    lastCallPhase = '';
    selected = 0;
    visited
      ..clear()
      ..add(0);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) widget.app.push.start();
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    foreground = state == AppLifecycleState.resumed;
    widget.app.push.foreground(foreground);
    widget.app.nativeCalls.foreground(foreground);
    // Coming back is the recovery when the message login never called back.
    if (foreground && widget.app.authenticated && !widget.app.im.ready) {
      unawaited(widget.app.reloadMessages());
    }
    if (foreground) _pendingPush();
  }

  void _pendingPush() {
    if (mounted && foreground && !routingPush) unawaited(_routePush());
  }

  Future<void> _routePush() async {
    final app = widget.app,
        raw = widget.app.push.pendingRaw,
        payload = widget.app.push.pending;
    final answering =
        app.push.pendingAction == 'accept' ||
        app.push.pendingAction == 'reject';
    if (raw.isEmpty ||
        !app.authenticated ||
        app.meetingActive ||
        (app.calls.active && !answering)) {
      return;
    }
    final generation = app.vault.generation,
        imSession = app.im.sessionEpoch,
        owner = app.im.userId;
    bool ownsSession() =>
        mounted &&
        identical(app, widget.app) &&
        app.authenticated &&
        owner.isNotEmpty &&
        app.im.userId == owner &&
        app.vault.session?.userId == owner &&
        app.vault.generation == generation &&
        app.im.sessionEpoch == imSession;
    bool current() =>
        ownsSession() &&
        foreground &&
        !app.meetingActive &&
        (!app.calls.active || answering);
    if (!current()) return;
    routingPush = true;
    try {
      if (payload.isEmpty ||
          ('${payload['_recipient_owner'] ?? ''}'.isNotEmpty &&
              payload['_recipient_owner'] != app.im.userId) ||
          (app.push.android &&
              '${payload['user_id'] ?? ''}'.isNotEmpty &&
              payload['user_id'] != app.im.userId)) {
        await app.push.acknowledge(raw);
        return;
      }
      if (isCallPush(payload)) {
        if (!expiredPush(payload, DateTime.now()) && ownsSession()) {
          await app.calls.synchronize();
        }
        if (ownsSession()) await app.push.acknowledge(raw);
        return;
      }
      if (!current() || app.push.pendingRaw != raw) return;
      final target = conversationTargetFromId(
        '${payload['conversationID'] ?? ''}',
        owner,
      );
      final group = '${payload['groupID'] ?? ''}';
      final source =
          target?.sourceId ??
          (group.isNotEmpty
              ? group
              : '${payload['senderID'] ?? payload['sendID'] ?? payload['userID'] ?? payload['sender_id'] ?? ''}');
      if (!app.im.ready || source.isEmpty) return;
      final conversation = await app.im.sdk.conversationManager
          .getOneConversation(
            sourceID: source,
            sessionType: target?.sessionType ?? (group.isNotEmpty ? 3 : 1),
          );
      if (!current() || app.push.pendingRaw != raw) return;
      await app.push.acknowledge(raw);
      if (mounted &&
          current() &&
          (app.push.pendingRaw.isEmpty || app.push.pendingRaw == raw)) {
        _selectDestination(0);
        unawaited(
          Navigator.of(context).push<void>(
            MaterialPageRoute(
              builder: (_) => ChatPage(app: app, conversation: conversation),
            ),
          ),
        );
      }
    } catch (_) {
      /* Retain payload until auth/SDK and network are ready. */
    } finally {
      routingPush = false;
      // A newer notification can arrive while the SDK lookup/ACK is pending.
      // Release this work's barrier and reconsider that payload, not the stale
      // captured one; unchanged failed payloads wait for an external retry.
      if (mounted &&
          foreground &&
          widget.app.push.pendingRaw.isNotEmpty &&
          widget.app.push.pendingRaw != raw) {
        _pendingPush();
      }
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    widget.app.push.removeListener(_pendingPush);
    widget.app.calls.removeListener(_callChanged);
    super.dispose();
  }

  int selected = 0;
  final visited = {0};

  void _selectDestination(int value) {
    if (value == selected) return;
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() {
      selected = value;
      visited.add(value);
    });
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    body: IndexedStack(
      index: selected,
      children: [
        for (var index = 0; index < 4; index++)
          TickerMode(
            enabled: selected == index,
            child: !visited.contains(index)
                ? const SizedBox.shrink()
                : switch (index) {
                    0 => InboxPage(app: widget.app),
                    1 => ContactsPage(app: widget.app),
                    2 => DiscoverPage(app: widget.app),
                    _ => AccountPage(app: widget.app),
                  },
          ),
      ],
    ),
    bottomNavigationBar: ValueListenableBuilder<int>(
      valueListenable: widget.app.im.unreadCount,
      builder: (context, unread, _) {
        Widget messageIcon(bool selected) => Badge(
          isLabelVisible: unread > 0,
          label: Text(unread > 99 ? '99+' : '$unread'),
          child: Icon(selected ? Icons.chat_bubble : Icons.chat_bubble_outline),
        );
        return DecoratedBox(
          decoration: const BoxDecoration(
            color: Colors.white,
            border: Border(top: BorderSide(color: LinkxTheme.line)),
          ),
          child: NavigationBar(
            elevation: 0,
            backgroundColor: Colors.white,
            surfaceTintColor: Colors.transparent,
            animationDuration: const Duration(milliseconds: 180),
            selectedIndex: selected,
            onDestinationSelected: _selectDestination,
            destinations: [
              NavigationDestination(
                icon: messageIcon(false),
                selectedIcon: messageIcon(true),
                label: '消息',
              ),
              const NavigationDestination(
                icon: Icon(Icons.people_outline),
                selectedIcon: Icon(Icons.people),
                label: '通讯录',
              ),
              const NavigationDestination(
                icon: Icon(Icons.explore_outlined),
                selectedIcon: Icon(Icons.explore),
                label: '发现',
              ),
              const NavigationDestination(
                icon: Icon(Icons.person_outline),
                selectedIcon: Icon(Icons.person),
                label: '我的',
              ),
            ],
          ),
        );
      },
    ),
  );
}
