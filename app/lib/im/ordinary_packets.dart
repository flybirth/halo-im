import 'dart:math';

import 'package:flutter_openim_sdk/flutter_openim_sdk.dart';

import '../core/api_error.dart';
import '../core/business_api.dart';
import 'custom_messages.dart';
import 'social_service.dart';

const ordinaryPacketKinds = {
  'single': '单聊红包',
  'random': '拼手气红包',
  'equal': '等额红包',
};

const ordinaryPacketStatuses = {
  'publishing': '发送中',
  'publish_unknown': '发送结果核对中',
  'publish_failed': '发送失败，退款处理中',
  'cancelled': '发送失败，已退款',
  'open': '可领取',
  'filled': '已领完',
  'expired': '已过期',
  'refund_pending': '已过期',
};

const ordinaryLedgerKinds = {
  'ordinary_send': '发出红包',
  'ordinary_receive': '领取红包',
  'ordinary_refund': '红包退回',
  'ordinary_publish_refund': '发送失败退回',
  'adjust': '后台调账',
  'adjust_reversal': '调账冲回',
  'send': '发出红包',
  'receive': '领取红包',
  'expiry_refund': '过期退回',
  'publish_refund': '发送失败退回',
};

final _packetId = RegExp(r'^[a-f0-9]{32}$');
final _amount = RegExp(r'^(0|[1-9]\d*)(\.\d{1,2})?$');

Json? ordinaryPacketCard(Message message) {
  final data = customData(message);
  final id = '${data['packet_id'] ?? ''}';
  if (data['type'] != 'ordinary_red_packet' || !_packetId.hasMatch(id)) {
    return null;
  }
  return data;
}

String ordinaryPacketRequestId() {
  final bytes = List<int>.generate(16, (_) => Random.secure().nextInt(256));
  return bytes.map((value) => value.toRadixString(16).padLeft(2, '0')).join();
}

int packetMinorUnits(String amount) {
  final value = amount.trim();
  if (!_amount.hasMatch(value)) return 0;
  final parts = value.split('.');
  final fraction = (parts.length == 1 ? '' : parts[1]).padRight(2, '0');
  final whole = int.tryParse(parts[0]);
  if (whole == null || whole > 20000) return 0;
  return whole * 100 + int.parse(fraction);
}

int packetTotalMinor({
  required String kind,
  required String amount,
  required int shares,
}) {
  final minor = packetMinorUnits(amount);
  return kind == 'equal' ? minor * shares : minor;
}

String? packetSendError({
  required String kind,
  required String amount,
  required int shares,
  required bool group,
}) {
  if (!['single', 'random', 'equal'].contains(kind)) return '红包参数无效';
  if (group ? kind == 'single' : kind != 'single') return '红包会话无效';
  if (shares < 1 || shares > 100) return '红包份数须在 1 到 100 之间';
  final total = packetTotalMinor(kind: kind, amount: amount, shares: shares);
  if (total < shares || total > shares * 20000) {
    return '金额须在 0.01 到 200.00 USDT 之间';
  }
  return null;
}

String packetStatusText(Json packet) {
  final status = '${packet['status'] ?? ''}';
  final mine = packet['my_amount'] != null && packet['my_amount'] != '';
  if (status == 'refund_pending' && packet['is_sender'] == true) {
    return '已过期，退款处理中';
  }
  if (status == 'expired' && packet['is_sender'] == true) return '已过期，已退款';
  if (mine && ['open', 'filled'].contains(status)) return '已领取';
  return ordinaryPacketStatuses[status] ?? 'USDT红包';
}

String ledgerKindText(String kind) => ordinaryLedgerKinds[kind] ?? kind;

class OrdinaryPackets {
  OrdinaryPackets(this.api);
  final BusinessApi api;

  Future<Json> balance() async =>
      objectMap(await api.get('/front/api/ordinary-packets/balance'));

  Future<Json> detail(String id, {bool summary = false}) async {
    if (!_packetId.hasMatch(id)) throw const ApiError('红包不存在');
    return objectMap(
      await api.get('/front/api/ordinary-packets/detail', {
        'packet_id': id,
        'summary': summary ? 1 : 0,
      }),
    );
  }

  Future<Json> send(Json body) async =>
      objectMap(await api.post('/front/api/ordinary-packets/send', body));

  Future<Json> claim(String id) async {
    if (!_packetId.hasMatch(id)) throw const ApiError('红包不存在');
    return objectMap(
      await api.post('/front/api/ordinary-packets/claim', {'packet_id': id}),
    );
  }

  Future<Json> history({int page = 1}) async => objectMap(
    await api.get('/front/api/mines/history', {'page': page}),
  );

  Future<List<Json>> notices() async {
    final data = await api.get('/front/api/ordinary-packets/notices');
    if (data is! List) return const [];
    return [for (final row in data) if (row is Map) objectMap(row)];
  }
}
