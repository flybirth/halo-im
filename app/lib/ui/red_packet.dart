import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../app_controller.dart';
import '../core/api_error.dart';
import '../core/business_api.dart';
import '../im/ordinary_packets.dart';
import '../theme.dart';
import 'shared.dart';
import 'social_pages.dart';

const _red = Color(0xFFC44536);
const _deep = Color(0xFF922B25);
const _gold = Color(0xFFF2D08A);
const _ink = Color(0xFFFFF4E8);

Future<void> openRedPacketComposer(
  BuildContext context,
  AppController app, {
  String groupId = '',
  String recipientId = '',
}) {
  return openPage(
    context,
    SendRedPacketPage(app: app, groupId: groupId, recipientId: recipientId),
  );
}

Future<void> openRedPacket(
  BuildContext context,
  AppController app,
  String packetId, {
  ValueChanged<Json>? onStatus,
}) {
  return showGeneralDialog<void>(
    context: context,
    barrierDismissible: true,
    barrierLabel: '关闭红包',
    barrierColor: const Color(0x99102036),
    pageBuilder: (context, _, _) =>
        RedPacketSheet(app: app, packetId: packetId, onStatus: onStatus),
  );
}

class RedPacketCard extends StatefulWidget {
  const RedPacketCard({
    super.key,
    required this.app,
    required this.card,
    this.group = false,
  });
  final AppController app;
  final Json card;
  final bool group;

  @override
  State<RedPacketCard> createState() => _RedPacketCardState();
}

class _RedPacketCardState extends State<RedPacketCard> {
  Json? status;

  @override
  Widget build(BuildContext context) {
    final greeting = '${widget.card['greeting'] ?? '恭喜发财，大吉大利'}';
    final packet = status;
    final summary = packet == null || packet['can_open'] == true
        ? ''
        : packetStatusText(packet);
    final label = widget.group ? 'USDT 群红包' : 'USDT红包';
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: () => openRedPacket(
          context,
          widget.app,
          '${widget.card['packet_id']}',
          onStatus: (value) {
            if (mounted) setState(() => status = value);
          },
        ),
        borderRadius: BorderRadius.circular(10),
        child: SizedBox(
          width: 238,
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: _red,
              borderRadius: BorderRadius.circular(10),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(13, 12, 13, 10),
                  child: Row(
                    children: [
                      Container(
                        width: 33,
                        height: 39,
                        decoration: BoxDecoration(
                          color: _deep,
                          borderRadius: BorderRadius.circular(6),
                        ),
                        child: const Icon(
                          Icons.redeem_rounded,
                          color: _gold,
                          size: 20,
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Text(
                          greeting,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            color: _ink,
                            fontSize: 15,
                            fontWeight: FontWeight.w600,
                            height: 1.3,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 13,
                    vertical: 6,
                  ),
                  color: const Color(0xFFA63B1F),
                  child: Text(
                    summary.isEmpty ? label : '$label · $summary',
                    style: const TextStyle(
                      color: Color(0xFFFFEBE0),
                      fontSize: 12,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class SendRedPacketPage extends StatefulWidget {
  const SendRedPacketPage({
    super.key,
    required this.app,
    this.groupId = '',
    this.recipientId = '',
  });
  final AppController app;
  final String groupId, recipientId;
  @override
  State<SendRedPacketPage> createState() => _SendRedPacketPageState();
}

class _SendRedPacketPageState extends State<SendRedPacketPage> {
  late String kind = widget.groupId.isEmpty ? 'single' : 'random';
  final amount = TextEditingController();
  final shares = TextEditingController();
  final greeting = TextEditingController();
  String? balance, error;
  bool busy = false;
  Json? pending;

  bool get group => widget.groupId.isNotEmpty;
  bool get editable => !busy && pending == null;
  OrdinaryPackets get packets => OrdinaryPackets(widget.app.api);

  @override
  void initState() {
    super.initState();
    if (!group) shares.text = '1';
    _loadBalance();
  }

  @override
  void dispose() {
    amount.dispose();
    shares.dispose();
    greeting.dispose();
    super.dispose();
  }

  Future<void> _loadBalance() async {
    try {
      final data = await packets.balance();
      if (mounted) setState(() => balance = '${data['balance'] ?? '0.00'}');
    } catch (_) {
      if (mounted) setState(() => balance = null);
    }
  }

  int get count => int.tryParse(shares.text.trim()) ?? 0;
  int get total => packetTotalMinor(
    kind: kind,
    amount: amount.text.trim(),
    shares: group ? count : 1,
  );

  String? get validation => packetSendError(
    kind: kind,
    amount: amount.text.trim(),
    shares: group ? count : 1,
    group: group,
  );

  Future<void> _send() async {
    if (busy || (pending == null && validation != null)) return;
    setState(() {
      busy = true;
      error = null;
    });
    try {
      pending ??= {
        'kind': kind,
        'shares': group ? count : 1,
        'amount': (packetMinorUnits(amount.text.trim()) / 100).toStringAsFixed(
          2,
        ),
        'greeting': greeting.text.trim(),
        'group_id': widget.groupId,
        'recipient_id': group ? '' : widget.recipientId,
        'request_id': ordinaryPacketRequestId(),
      };
      final value = await packets.send(pending!);
      final status = '${value['status'] ?? ''}';
      if ([
        'publishing',
        'publish_unknown',
        'publish_failed',
      ].contains(status)) {
        throw ApiError(packetStatusText(value));
      }
      if (status == 'cancelled') {
        pending = null;
        throw ApiError(packetStatusText(value));
      }
      if (mounted) Navigator.pop(context);
    } catch (e) {
      if ('$e'.contains('红包参数无效') || (e is ApiError && e.code == 1001)) {
        pending = null;
      }
      if (mounted) setState(() => error = friendlyError(e));
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final deduct = (total / 100).toStringAsFixed(2);
    return Scaffold(
      backgroundColor: const Color(0xFFF7EFE8),
      appBar: AppBar(
        backgroundColor: _red,
        foregroundColor: _ink,
        title: Text(group ? '发群红包' : '发红包'),
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(20, 20, 20, 40),
        children: [
          if (group)
            Padding(
              padding: const EdgeInsets.only(bottom: 16),
              child: Row(
                children: [
                  for (final item in ['random', 'equal'])
                    Expanded(
                      child: Padding(
                        padding: EdgeInsets.only(
                          right: item == 'random' ? 8 : 0,
                          left: item == 'equal' ? 8 : 0,
                        ),
                        child: ChoiceChip(
                          label: Text(ordinaryPacketKinds[item]!),
                          selected: kind == item,
                          onSelected: editable
                              ? (_) => setState(() => kind = item)
                              : null,
                        ),
                      ),
                    ),
                ],
              ),
            ),
          TextField(
            controller: amount,
            enabled: editable,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            inputFormatters: [
              FilteringTextInputFormatter.allow(RegExp(r'[0-9.]')),
            ],
            onChanged: (_) => setState(() {}),
            decoration: InputDecoration(
              labelText: switch (kind) {
                'equal' => '单个金额（USDT）',
                'random' => '总金额（USDT）',
                _ => '红包金额（USDT）',
              },
              filled: true,
              fillColor: Colors.white,
            ),
          ),
          if (group) ...[
            const SizedBox(height: 14),
            TextField(
              controller: shares,
              enabled: editable,
              keyboardType: TextInputType.number,
              inputFormatters: [FilteringTextInputFormatter.digitsOnly],
              onChanged: (_) => setState(() {}),
              decoration: const InputDecoration(
                labelText: '红包个数',
                hintText: '最多 100 个',
                filled: true,
                fillColor: Colors.white,
              ),
            ),
          ],
          const SizedBox(height: 14),
          TextField(
            controller: greeting,
            enabled: editable,
            maxLength: 30,
            decoration: const InputDecoration(
              labelText: '祝福语',
              hintText: '恭喜发财，大吉大利',
              filled: true,
              fillColor: Colors.white,
            ),
          ),
          const SizedBox(height: 18),
          Text(
            '将扣除 $deduct USDT',
            style: const TextStyle(
              fontSize: 22,
              fontWeight: FontWeight.w700,
              color: _deep,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            '可用 ${balance ?? '—'} USDT',
            style: const TextStyle(color: LinkxTheme.muted),
          ),
          const SizedBox(height: 24),
          FilledButton(
            onPressed: busy || (pending == null && validation != null)
                ? null
                : _send,
            style: FilledButton.styleFrom(
              backgroundColor: _red,
              foregroundColor: Colors.white,
              minimumSize: const Size.fromHeight(48),
            ),
            child: Text(busy ? '发送中' : (pending == null ? '发红包' : '重试确认发送')),
          ),
          if (error != null)
            Padding(
              padding: const EdgeInsets.only(top: 14),
              child: Text(error!, style: const TextStyle(color: _deep)),
            ),
        ],
      ),
    );
  }
}

class RedPacketSheet extends StatefulWidget {
  const RedPacketSheet({
    super.key,
    required this.app,
    required this.packetId,
    this.onStatus,
  });
  final AppController app;
  final String packetId;
  final ValueChanged<Json>? onStatus;
  @override
  State<RedPacketSheet> createState() => _RedPacketSheetState();
}

class _RedPacketSheetState extends State<RedPacketSheet> {
  Json? packet;
  String? error;
  bool busy = false;
  bool viewDetails = false;

  OrdinaryPackets get packets => OrdinaryPackets(widget.app.api);

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load({String? claimError}) async {
    try {
      final data = await packets.detail(widget.packetId);
      if (mounted) {
        widget.onStatus?.call(data);
        setState(() {
          packet = data;
          error = data['can_open'] == true ? claimError : null;
        });
      }
    } catch (e) {
      if (mounted && packet == null) setState(() => error = friendlyError(e));
    }
  }

  Future<void> _claim() async {
    if (busy) return;
    setState(() {
      busy = true;
      error = null;
    });
    try {
      final data = await packets.claim(widget.packetId);
      if (mounted) {
        widget.onStatus?.call(data);
        setState(() => packet = data);
      }
    } catch (e) {
      if (mounted) {
        setState(() => error = friendlyError(e));
        await _load(claimError: friendlyError(e));
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final data = packet;
    final open = data?['can_open'] == true && !viewDetails;
    return Center(
      child: Material(
        color: Colors.transparent,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 360, maxHeight: 640),
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: open ? _red : Colors.white,
              borderRadius: BorderRadius.circular(18),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(8, 8, 8, 0),
                  child: Row(
                    children: [
                      const SizedBox(width: 40),
                      Expanded(
                        child: Text(
                          open ? '拆红包' : '红包详情',
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            color: open ? _ink : LinkxTheme.ink,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                      IconButton(
                        tooltip: '关闭',
                        onPressed: () => Navigator.pop(context),
                        icon: Icon(
                          Icons.close,
                          color: open ? _ink : LinkxTheme.muted,
                        ),
                      ),
                    ],
                  ),
                ),
                if (data == null)
                  Padding(
                    padding: const EdgeInsets.all(28),
                    child: error == null
                        ? const CircularProgressIndicator()
                        : Text(error!, style: const TextStyle(color: _deep)),
                  )
                else if (open)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(24, 8, 24, 36),
                    child: Column(
                      children: [
                        Text(
                          '${data['sender_name'] ?? ''}的红包',
                          style: const TextStyle(color: Color(0xFFFFE0BD)),
                        ),
                        const SizedBox(height: 10),
                        Text(
                          '${data['greeting'] ?? ''}',
                          textAlign: TextAlign.center,
                          style: const TextStyle(
                            color: _ink,
                            fontSize: 22,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        const SizedBox(height: 22),
                        Material(
                          color: _gold,
                          shape: const CircleBorder(),
                          child: InkWell(
                            customBorder: const CircleBorder(),
                            onTap: busy ? null : _claim,
                            child: SizedBox(
                              width: 74,
                              height: 74,
                              child: Center(
                                child: Text(
                                  busy ? '…' : '开',
                                  style: const TextStyle(
                                    color: Color(0xFF602D1C),
                                    fontSize: 26,
                                    fontWeight: FontWeight.w800,
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                        if (data['is_sender'] == true &&
                            data['kind'] != 'single')
                          TextButton(
                            onPressed: busy
                                ? null
                                : () => setState(() => viewDetails = true),
                            style: TextButton.styleFrom(foregroundColor: _ink),
                            child: const Text('查看领取详情'),
                          ),
                        if (error != null)
                          Padding(
                            padding: const EdgeInsets.only(top: 16),
                            child: Text(
                              error!,
                              style: const TextStyle(color: _ink),
                            ),
                          ),
                      ],
                    ),
                  )
                else
                  Flexible(
                    child: ListView(
                      padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
                      shrinkWrap: true,
                      children: [
                        Text(
                          '${data['sender_name'] ?? ''}的红包',
                          textAlign: TextAlign.center,
                          style: const TextStyle(color: Color(0xFF683A30)),
                        ),
                        const SizedBox(height: 8),
                        Text(
                          '${data['greeting'] ?? ''}',
                          textAlign: TextAlign.center,
                          style: const TextStyle(
                            fontSize: 20,
                            fontWeight: FontWeight.w600,
                            color: _deep,
                          ),
                        ),
                        if ('${data['my_amount'] ?? ''}'.isNotEmpty) ...[
                          const SizedBox(height: 10),
                          Text(
                            '${data['my_amount']} USDT',
                            textAlign: TextAlign.center,
                            style: const TextStyle(
                              fontSize: 34,
                              fontWeight: FontWeight.w700,
                              color: _deep,
                            ),
                          ),
                          const Text(
                            '已存入我的 USDT 钱包',
                            textAlign: TextAlign.center,
                            style: TextStyle(color: Color(0xFF76544C)),
                          ),
                        ] else
                          Padding(
                            padding: const EdgeInsets.only(top: 10),
                            child: Text(
                              packetStatusText(data),
                              textAlign: TextAlign.center,
                              style: const TextStyle(color: Color(0xFF76544C)),
                            ),
                          ),
                        const SizedBox(height: 8),
                        Text(
                          '${ordinaryPacketKinds['${data['kind']}'] ?? ''} · ${data['claimed']}/${data['shares']} 个',
                          textAlign: TextAlign.center,
                          style: const TextStyle(color: LinkxTheme.muted),
                        ),
                        if (viewDetails && data['can_open'] == true)
                          TextButton(
                            onPressed: () =>
                                setState(() => viewDetails = false),
                            child: const Text('返回拆红包'),
                          ),
                        if ('${data['amount'] ?? ''}'.isNotEmpty)
                          Padding(
                            padding: const EdgeInsets.only(top: 14),
                            child: Text('发出金额 ${data['amount']} USDT'),
                          ),
                        const SizedBox(height: 16),
                        for (final row
                            in (data['claims'] as List? ?? []).whereType<Map>())
                          ListTile(
                            contentPadding: EdgeInsets.zero,
                            leading: UserAvatar(
                              name: '${row['nickname'] ?? ''}',
                              url: widget.app.api.origins.mediaUrl(
                                '${row['avatar'] ?? ''}',
                              ),
                              radius: 18,
                            ),
                            title: Text('${row['nickname'] ?? ''}'),
                            subtitle: Text('${row['created_at'] ?? ''}'),
                            trailing: Column(
                              mainAxisAlignment: MainAxisAlignment.center,
                              crossAxisAlignment: CrossAxisAlignment.end,
                              children: [
                                Text('${row['amount']} USDT'),
                                if (row['id'] == data['best_claim_id'])
                                  const Text(
                                    '手气最佳',
                                    style: TextStyle(color: _red, fontSize: 12),
                                  ),
                              ],
                            ),
                          ),
                        for (final event
                            in (data['feedback'] as List? ?? [])
                                .whereType<Map>()
                                .where(
                                  (row) => '${row['id']}'.startsWith('refund:'),
                                ))
                          Padding(
                            padding: const EdgeInsets.only(top: 8),
                            child: Text('${event['text']}'),
                          ),
                        if (error != null)
                          Padding(
                            padding: const EdgeInsets.only(top: 12),
                            child: Text(
                              error!,
                              style: const TextStyle(color: _deep),
                            ),
                          ),
                      ],
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
