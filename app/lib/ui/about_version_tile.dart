import 'dart:async';

import 'package:flutter/material.dart';

import 'shared.dart';

/// The legacy five-tap diagnostic stays hidden during ordinary account use.
/// It only reads the selected origin; it never probes or changes routing.
class AboutVersionTile extends StatefulWidget {
  const AboutVersionTile({
    super.key,
    required this.versionLabel,
    required this.currentOrigin,
  });

  final String versionLabel;
  final Uri? Function() currentOrigin;

  @override
  State<AboutVersionTile> createState() => _AboutVersionTileState();
}

class _AboutVersionTileState extends State<AboutVersionTile>
    with WidgetsBindingObserver {
  Timer? _tapDeadline;
  int _taps = 0;
  bool _revealed = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  void _reset() {
    _tapDeadline?.cancel();
    _taps = 0;
    _revealed = false;
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!TickerMode.valuesOf(context).enabled ||
        ModalRoute.isCurrentOf(context) == false) {
      _reset();
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed && mounted) {
      setState(_reset);
    }
  }

  void _tap() {
    if (_revealed) return;
    _tapDeadline?.cancel();
    _taps++;
    if (_taps >= 5) {
      setState(() => _revealed = true);
    } else {
      _tapDeadline = Timer(const Duration(milliseconds: 1500), () => _taps = 0);
    }
  }

  @override
  void dispose() {
    _tapDeadline?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final uri = _revealed ? widget.currentOrigin() : null;
    // Even if a caller passes a full URL, never display credentials or tokens.
    final origin =
        uri != null &&
            uri.scheme == 'https' &&
            uri.host.isNotEmpty &&
            uri.userInfo.isEmpty
        ? uri.origin
        : null;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ListTile(
          leading: const Icon(Icons.info_outline),
          title: const Text('关于 Halo'),
          subtitle: Text(widget.versionLabel),
          onTap: _tap,
        ),
        if (_revealed)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 8, 16),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '当前线路',
                        style: Theme.of(context).textTheme.labelLarge,
                      ),
                      const SizedBox(height: 6),
                      Text(origin ?? '暂未连接', softWrap: true),
                    ],
                  ),
                ),
                if (origin != null)
                  IconButton(
                    tooltip: '复制当前线路',
                    onPressed: () => copyWithFeedback(context, origin),
                    icon: const Icon(Icons.copy_outlined, size: 20),
                  ),
              ],
            ),
          ),
      ],
    );
  }
}
