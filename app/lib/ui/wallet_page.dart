import 'package:flutter/material.dart';

import '../app_controller.dart';
import '../core/business_api.dart';
import '../im/ordinary_packets.dart';
import '../im/social_service.dart';
import '../theme.dart';

class UsdtWalletPage extends StatefulWidget {
  const UsdtWalletPage({super.key, required this.app});
  final AppController app;
  @override
  State<UsdtWalletPage> createState() => _UsdtWalletPageState();
}

class _UsdtWalletPageState extends State<UsdtWalletPage> {
  String balance = '0.00';
  List<Json> rows = [];
  String error = '';
  int page = 0;
  bool busy = false, hasMore = true;
  late final String owner;
  late final int ownerGeneration;

  bool get ownsPage =>
      mounted &&
      owner.isNotEmpty &&
      widget.app.vault.generation == ownerGeneration &&
      widget.app.vault.session?.userId == owner;

  OrdinaryPackets get packets => OrdinaryPackets(widget.app.api);

  @override
  void initState() {
    super.initState();
    owner = widget.app.vault.session?.userId ?? '';
    ownerGeneration = widget.app.vault.generation;
    _load();
  }

  Future<void> _load({bool more = false}) async {
    if (!ownsPage || busy || (more && !hasMore)) return;
    final next = more ? page + 1 : 1;
    setState(() {
      busy = true;
      error = '';
    });
    try {
      final wallet = await packets.balance();
      final history = await packets.history(page: next);
      final records = [
        for (final row in history['rows'] as List? ?? [])
          if (row is Map) objectMap(row),
      ];
      if (!ownsPage) return;
      setState(() {
        balance = '${wallet['balance'] ?? '0.00'}';
        rows = more ? [...rows, ...records] : records;
        page = next;
        hasMore = records.length == 30;
      });
    } catch (e) {
      if (ownsPage) setState(() => error = friendlyError(e));
    } finally {
      if (ownsPage) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('USDT钱包')),
    body: RefreshIndicator(
      onRefresh: () => _load(),
      child: ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 28),
        children: [
          DecoratedBox(
            decoration: BoxDecoration(
              color: const Color(0xFFC44536),
              borderRadius: BorderRadius.circular(22),
            ),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(22, 26, 22, 28),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    '可用余额',
                    style: TextStyle(color: Color(0xFFFFE0BD), fontSize: 13),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    '$balance USDT',
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 32,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 8),
                  const Text(
                    '用于发红包和收款，后台可调入余额',
                    style: TextStyle(color: Color(0xFFFFEBE0), fontSize: 12),
                  ),
                ],
              ),
            ),
          ),
          if (error.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 16),
              child: Text(error, style: const TextStyle(color: Color(0xFFC44536))),
            ),
          const Padding(
            padding: EdgeInsets.fromLTRB(4, 22, 4, 8),
            child: Text(
              '收支明细',
              style: TextStyle(fontWeight: FontWeight.w600, fontSize: 16),
            ),
          ),
          if (!busy && rows.isEmpty && error.isEmpty)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 40),
              child: Text(
                '还没有红包记录',
                textAlign: TextAlign.center,
                style: TextStyle(color: LinkxTheme.muted),
              ),
            ),
          for (final row in rows)
            ListTile(
              contentPadding: const EdgeInsets.symmetric(horizontal: 4),
              title: Text(ledgerKindText('${row['kind'] ?? ''}')),
              subtitle: Text('${row['created_at'] ?? ''}'),
              trailing: Text(
                '${row['delta'] ?? '0.00'} USDT',
                style: TextStyle(
                  color: '${row['delta'] ?? ''}'.startsWith('-')
                      ? LinkxTheme.ink
                      : const Color(0xFFC44536),
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          if (hasMore && rows.isNotEmpty)
            TextButton(
              onPressed: busy ? null : () => _load(more: true),
              child: Text(busy ? '加载中' : '加载更多'),
            ),
          if (busy && rows.isEmpty)
            const Padding(
              padding: EdgeInsets.only(top: 40),
              child: Center(child: CircularProgressIndicator()),
            ),
        ],
      ),
    ),
  );
}
