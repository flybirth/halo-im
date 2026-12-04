import 'dart:async';

import 'package:flutter/material.dart';

import '../core/business_api.dart';
import 'client_update_prompt.dart';

/// Checks the shared update policy once the app is on screen, and again when
/// it returns to the foreground. A failed check leaves the app usable.
class ClientUpdateHost extends StatefulWidget {
  const ClientUpdateHost({super.key, required this.api, required this.child});

  final BusinessApi api;
  final Widget child;

  @override
  State<ClientUpdateHost> createState() => _ClientUpdateHostState();
}

/// Soft prompt is once per process, including a login that rebuilds the app.
bool _softShownThisProcess = false;

class _ClientUpdateHostState extends State<ClientUpdateHost>
    with WidgetsBindingObserver {
  bool _checking = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    WidgetsBinding.instance.addPostFrameCallback((_) => _check());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) unawaited(_check());
  }

  Future<void> _check() async {
    if (!mounted || _checking) return;
    _checking = true;
    try {
      final decision = await fetchClientUpdate(
        widget.api,
        ios: Theme.of(context).platform == TargetPlatform.iOS,
      );
      if (!mounted || decision == null || !decision.visible) return;
      if (decision.prompt && _softShownThisProcess) return;
      if (decision.prompt) _softShownThisProcess = true;
      // Stay checked while a force dialog is open so a resume cannot stack another.
      await showClientUpdateDialog(context, decision);
    } catch (_) {
      // A version check must not block login or an already open session.
    } finally {
      _checking = false;
    }
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
