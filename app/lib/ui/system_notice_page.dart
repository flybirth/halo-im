import 'package:flutter/material.dart';

import '../app_controller.dart';
import '../core/business_api.dart';
import '../im/social_service.dart';
import '../theme.dart';
import 'live_pages.dart';
import 'shared.dart';
import 'social_pages.dart';

class SystemNoticeListPage extends StatelessWidget {
  const SystemNoticeListPage({super.key, required this.app});
  final AppController app;

  Future<Json> _load() async {
    final value = await app.api.get('/front/api/system/notices');
    return value is Map ? Map<String, dynamic>.from(value) : <String, dynamic>{};
  }

  List<Json> _items(Json data) {
    final rows = data['items'];
    if (rows is! List) return const [];
    return [
      for (final row in rows)
        if (row is Map) Map<String, dynamic>.from(row),
    ];
  }

  String _source(Json item) {
    final source = '${item['source'] ?? ''}';
    if (source == 'platform') return '平台';
    if (source == 'project') return '项目';
    return '直播';
  }

  String _when(Json item) {
    final raw = '${item['created_at'] ?? ''}'.trim();
    if (raw.isEmpty) return '';
    final stamp = DateTime.tryParse(raw.replaceFirst(' ', 'T'));
    if (stamp == null) return raw;
    final local = stamp.toLocal();
    two(int n) => n.toString().padLeft(2, '0');
    return '${local.month}/${local.day} ${two(local.hour)}:${two(local.minute)}';
  }

  Future<void> _openItem(
    BuildContext context,
    Json item,
    DataPageState<Json> state,
  ) async {
    final kind = '${item['kind'] ?? ''}';
    final phase = '${item['phase'] ?? ''}';
    final streamId = '${item['stream_id'] ?? ''}'.trim();
    if (kind == 'announcement') {
      final id = intValue(item['id']);
      if (id > 0) {
        try {
          await app.api.post('/front/api/system/notices/read', {'id': id});
        } catch (_) {}
      }
    }
    if ((phase == 'live' || phase == 'ended') &&
        RegExp(r'^[A-Za-z0-9_.:-]{1,160}$').hasMatch(streamId)) {
      await openPage(context, LiveWatchPage(app: app, streamId: streamId));
      if (state.mounted) await state.reload();
      return;
    }
    if (phase == 'scheduled' || phase == 'cancelled' || phase == 'expired') {
      await openPage(context, LiveCenterPage(app: app));
      if (state.mounted) await state.reload();
      return;
    }
    if (!context.mounted) return;
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (context) => Padding(
        padding: const EdgeInsets.fromLTRB(20, 8, 20, 28),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              '${item['title'] ?? '系统通知'}',
              style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w600),
            ),
            const SizedBox(height: 6),
            Text(
              '${_source(item)}${_when(item).isEmpty ? '' : ' · ${_when(item)}'}',
              style: const TextStyle(color: LinkxTheme.muted, fontSize: 13),
            ),
            const SizedBox(height: 14),
            Text(
              '${item['body'] ?? ''}',
              style: const TextStyle(fontSize: 15, height: 1.5),
            ),
          ],
        ),
      ),
    );
    if (state.mounted) await state.reload();
  }

  @override
  Widget build(BuildContext context) => DataPage<Json>(
    title: '系统通知',
    load: _load,
    actions: [
      Builder(
        builder: (context) {
          final state = context.findAncestorStateOfType<DataPageState<Json>>();
          return TextButton(
            onPressed: state == null || state.busy
                ? null
                : () async {
                    final ids = [
                      for (final item in _items(state.data ?? const {}))
                        if ('${item['kind']}' == 'announcement' &&
                            item['unread'] == true)
                          intValue(item['id']),
                    ].where((id) => id > 0).toList();
                    if (ids.isEmpty) return;
                    await state.mutate(
                      () => app.api.post('/front/api/system/notices/read', {
                        'ids': ids,
                      }),
                    );
                  },
            child: const Text('全部已读'),
          );
        },
      ),
    ],
    content: (context, data, state) {
      final items = _items(data);
      if (items.isEmpty) {
        return const StateMessage('暂无通知');
      }
      return ListView.separated(
        itemCount: items.length,
        separatorBuilder: (_, _) => const Divider(height: 1),
        itemBuilder: (context, index) {
          final item = items[index];
          final unread = item['unread'] == true;
          return ListTile(
            onTap: () => _openItem(context, item, state),
            leading: CircleAvatar(
              backgroundColor: unread
                  ? const Color(0xFFE8F0FF)
                  : const Color(0xFFF3F5F8),
              child: Icon(
                '${item['kind']}' == 'announcement'
                    ? Icons.campaign_outlined
                    : Icons.live_tv_outlined,
                color: unread ? LinkxTheme.blue : LinkxTheme.muted,
              ),
            ),
            title: Text(
              '${item['title'] ?? '系统通知'}',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontWeight: unread ? FontWeight.w700 : FontWeight.w600,
              ),
            ),
            subtitle: Text(
              '${item['body'] ?? ''}',
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
            trailing: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Text(
                  _source(item),
                  style: const TextStyle(color: LinkxTheme.muted, fontSize: 12),
                ),
                if (_when(item).isNotEmpty)
                  Text(
                    _when(item),
                    style: const TextStyle(
                      color: LinkxTheme.muted,
                      fontSize: 11,
                    ),
                  ),
                if (unread)
                  Container(
                    margin: const EdgeInsets.only(top: 6),
                    width: 8,
                    height: 8,
                    decoration: const BoxDecoration(
                      color: LinkxTheme.blue,
                      shape: BoxShape.circle,
                    ),
                  ),
              ],
            ),
          );
        },
      );
    },
  );
}
