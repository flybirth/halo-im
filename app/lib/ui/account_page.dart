import 'dart:io';

import 'package:flutter/material.dart';

import '../app_controller.dart';
import '../core/business_api.dart';
import '../core/attachment_cache.dart';
import '../core/received_media_cache.dart';
import '../core/api_error.dart';
import '../core/app_version.dart';
import '../theme.dart';
import 'about_version_tile.dart';
import 'shared.dart';
import 'favorites_page.dart';
import 'social_pages.dart';
import 'call_page.dart';
import 'profile_editor.dart';
import 'notifications_page.dart';
import 'live_pages.dart';
import 'meeting_pages.dart';
import 'wallet_page.dart';

class AccountPage extends StatefulWidget {
  const AccountPage({super.key, required this.app});
  final AppController app;
  @override
  State<AccountPage> createState() => _AccountPageState();
}

class _AccountPageState extends State<AccountPage> {
  Json profile = {};
  String? error;
  AttachmentCacheStats cacheStats = const AttachmentCacheStats();
  bool cacheBusy = false;
  bool confirming = false;
  int profileRequest = 0;
  @override
  void initState() {
    super.initState();
    profile = widget.app.vault.session?.profile ?? {};
    _load();
    _loadCache();
  }

  Future<void> _loadCache() async {
    final userId = widget.app.im.userId;
    if (userId.isEmpty) return;
    try {
      final stats = await AttachmentCache.forUser(userId).stats();
      final media = await ReceivedMediaCache.forUser(userId).stats();
      if (mounted && widget.app.im.userId == userId) {
        setState(
          () => cacheStats = AttachmentCacheStats(
            fileCount: stats.fileCount + media.fileCount,
            totalBytes: stats.totalBytes + media.totalBytes,
            pendingCount: stats.pendingCount,
          ),
        );
      }
    } catch (_) {
      /* Optional cache statistics must not block account access. */
    }
  }

  Future<bool> _confirmCurrentAccount(String title, String body) async {
    if (confirming || cacheBusy || widget.app.busy) return false;
    final app = widget.app;
    final generation = app.vault.generation;
    final userId = app.vault.session?.userId;
    setState(() => confirming = true);
    try {
      final accepted = await confirmAction(context, title, body);
      return accepted &&
          mounted &&
          app.vault.generation == generation &&
          app.vault.session?.userId == userId &&
          !app.busy;
    } finally {
      if (mounted) setState(() => confirming = false);
    }
  }

  Future<void> _logout() async {
    if (!await _confirmCurrentAccount('退出登录', '确认退出当前账号？')) return;
    await widget.app.logout();
  }

  Future<void> _clearCache({bool logout = false}) async {
    if (confirming || cacheBusy || widget.app.busy) return;
    final app = widget.app, userId = widget.app.im.userId;
    final generation = app.vault.generation;
    if (userId.isEmpty) return;
    if (logout && (app.calls.active || app.meetingActive)) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('请先结束当前通话或会议')));
      return;
    }
    if (!await _confirmCurrentAccount(
      logout ? '清除本地数据' : '清理聊天附件',
      logout
          ? '将退出当前账号，清除本机浏览记录、已缓存的图片语音视频文件，以及本 App 生成的附件副本（包括未发送录音）。聊天记录、相册与下载原文件不会删除。'
          : '清理当前账号已上传的附件，以及已缓存的图片、语音、视频和文件。聊天记录还在，这些内容可以按消息重新获取。未发送或发送失败的附件、相册和已经保存到手机的文件都会保留。',
    )) {
      return;
    }
    if (!mounted ||
        app.vault.generation != generation ||
        app.im.userId != userId) {
      return;
    }
    if (logout && (app.calls.active || app.meetingActive)) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('请先结束当前通话或会议')));
      return;
    }
    setState(() => cacheBusy = true);
    final cache = AttachmentCache.forUser(userId);
    try {
      if (logout) {
        await app.logout();
        if (app.authenticated || app.vault.session != null) {
          throw ApiError(app.error ?? '退出尚未完成，未清除本地数据');
        }
      }
      final removed = await cache.clear(includePending: logout);
      final media = await ReceivedMediaCache.forUser(userId).clear();
      if (logout) await app.vault.store.delete('browser_recent_$userId');
      // In-memory images are also recoverable; never touch public media files.
      PaintingBinding.instance.imageCache.clear();
      PaintingBinding.instance.imageCache.clearLiveImages();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              logout
                  ? '已退出并清除当前账号本地数据'
                  : '已清理 ${removed.fileCount + media.fileCount} 个附件，释放 ${attachmentCacheSize(removed.totalBytes + media.totalBytes)}',
            ),
          ),
        );
        await _loadCache();
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(friendlyError(e))));
      }
    } finally {
      if (mounted) setState(() => cacheBusy = false);
    }
  }

  bool _feature(String key) {
    final raw = profile['features'];
    if (raw is Map) {
      final value = raw[key];
      return value == true || value == 1 || value == '1';
    }
    return false;
  }

  Future<void> _load() async {
    final current = ++profileRequest;
    final generation = widget.app.vault.generation;
    final userId = widget.app.vault.session?.userId;
    bool currentRequest() =>
        mounted &&
        current == profileRequest &&
        widget.app.vault.generation == generation &&
        widget.app.vault.session?.userId == userId;
    try {
      final data = await widget.app.api.get('/front/api/user/profile');
      if (data is Map && currentRequest()) {
        setState(() {
          profile = Map<String, dynamic>.from(data);
          error = null;
        });
      }
    } catch (e) {
      if (currentRequest()) setState(() => error = friendlyError(e));
    }
  }

  Future<void> _form(
    String title,
    String route,
    List<FormFieldSpec> fields, {
    Json extra = const {},
  }) async {
    await Navigator.push(
      context,
      MaterialPageRoute<void>(
        builder: (_) => ApiFormPage(
          app: widget.app,
          title: title,
          route: route,
          fields: fields,
          extra: extra,
        ),
      ),
    );
    if (mounted) await _load();
  }

  Future<void> _editProfile() async {
    await openPage(context, ProfileEditor(app: widget.app, profile: profile));
    if (mounted) await _load();
  }

  @override
  Widget build(BuildContext context) {
    final name = (profile['nickname'] ?? profile['username'] ?? '我的账号')
        .toString();
    return RefreshIndicator(
      onRefresh: _load,
      child: ListView(
        key: const PageStorageKey('account-scroll'),
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 28),
        children: [
          Material(
            color: Colors.white,
            borderRadius: BorderRadius.circular(22),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              onTap: _editProfile,
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 20,
                  vertical: 24,
                ),
                child: Row(
                  children: [
                    UserAvatar(
                      name: name,
                      url: widget.app.api.origins.mediaUrl(
                        profile['avatar']?.toString() ?? '',
                      ),
                      radius: 30,
                    ),
                    const SizedBox(width: 16),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            name,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: Theme.of(context).textTheme.titleLarge,
                          ),
                          const SizedBox(height: 6),
                          Text(
                            'Halo号：${profile['registration_no'] ?? profile['registration_no_masked'] ?? '—'}',
                            style: Theme.of(context).textTheme.bodySmall,
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 8),
                    const Icon(
                      Icons.chevron_right_rounded,
                      color: LinkxTheme.muted,
                      size: 20,
                    ),
                  ],
                ),
              ),
            ),
          ),
          if (error != null)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: Row(
                children: [
                  const Icon(
                    Icons.cloud_off_outlined,
                    color: LinkxTheme.muted,
                    size: 18,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      '资料暂未更新，已保留本机信息',
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ),
                  TextButton(onPressed: _load, child: const Text('重试')),
                ],
              ),
            ),
          _AccountSection(
            title: '钱包',
            children: [
              ListTile(
                leading: const Icon(Icons.account_balance_wallet_outlined),
                title: const Text('USDT钱包'),
                subtitle: const Text('发红包、收款与明细'),
                trailing: const Icon(Icons.chevron_right_rounded, size: 18),
                onTap: () =>
                    openPage(context, UsdtWalletPage(app: widget.app)),
              ),
            ],
          ),
          if (_feature('meeting') || _feature('live') || _feature('video_call'))
            _AccountSection(
              title: '会议与通话',
              children: [
                if (_feature('meeting'))
                  ListTile(
                    leading: const Icon(Icons.groups_outlined),
                    title: const Text('会议中心'),
                    subtitle: const Text('预约会议与加入讨论'),
                    trailing: const Icon(Icons.chevron_right_rounded, size: 18),
                    onTap: () => openPage(
                      context,
                      MeetingCenterPage(app: widget.app),
                    ),
                  ),
                if (_feature('live'))
                  ListTile(
                    leading: const Icon(Icons.live_tv),
                    title: const Text('直播中心'),
                    trailing: const Icon(Icons.chevron_right_rounded, size: 18),
                    onTap: () =>
                        openPage(context, LiveCenterPage(app: widget.app)),
                  ),
                if (_feature('video_call'))
                  ListTile(
                    leading: const Icon(Icons.history),
                    title: const Text('通话记录'),
                    trailing: const Icon(Icons.chevron_right_rounded, size: 18),
                    onTap: () =>
                        openPage(context, CallRecordsPage(app: widget.app)),
                  ),
              ],
            ),
          _AccountSection(
            title: '我的内容',
            children: [
              ListTile(
                leading: const Icon(Icons.star_outline),
                title: const Text('我的收藏'),
                trailing: const Icon(Icons.chevron_right_rounded, size: 18),
                onTap: () => openPage(context, FavoritesPage(app: widget.app)),
              ),
              ListTile(
                leading: const Icon(Icons.person_add_alt),
                title: const Text('邀请好友'),
                trailing: const Icon(Icons.chevron_right_rounded, size: 18),
                onTap: () => openPage(context, InvitePage(app: widget.app)),
              ),
              ListTile(
                leading: const Icon(Icons.person_outline),
                title: const Text('编辑资料'),
                trailing: const Icon(Icons.chevron_right),
                onTap: _editProfile,
              ),
            ],
          ),
          _AccountSection(
            title: '账号与安全',
            children: [
              ListTile(
                leading: const Icon(Icons.lock_outline),
                title: const Text('修改密码'),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => _form('修改密码', '/front/api/user/change_password', [
                  const FormFieldSpec('old_password', '当前密码', secret: true),
                  const FormFieldSpec(
                    'new_password',
                    '新密码',
                    secret: true,
                    minLength: 6,
                    confirm: true,
                  ),
                ]),
              ),
              ListTile(
                leading: const Icon(Icons.shield_outlined),
                title: const Text('隐私管理'),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => Navigator.push(
                  context,
                  MaterialPageRoute<void>(
                    builder: (_) => PrivacyPage(app: widget.app),
                  ),
                ),
              ),
              ListTile(
                leading: const Icon(Icons.notifications_outlined),
                title: const Text('消息通知'),
                trailing: const Icon(Icons.chevron_right_rounded, size: 18),
                onTap: () =>
                    openPage(context, NotificationsPage(app: widget.app)),
              ),
              ListTile(
                leading: const Icon(Icons.block_outlined),
                title: const Text('黑名单'),
                trailing: const Icon(Icons.chevron_right_rounded, size: 18),
                onTap: () => openPage(context, BlacklistPage(app: widget.app)),
              ),
            ],
          ),
          _AccountSection(
            title: '通用与支持',
            children: [
              ListTile(
                leading: const Icon(Icons.feedback_outlined),
                title: const Text('帮助与反馈'),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => _form(
                  '提交反馈',
                  '/front/api/user/feedback',
                  [
                    const FormFieldSpec(
                      'content',
                      '请描述你遇到的问题或建议',
                      maxLength: 500,
                      multiline: true,
                    ),
                  ],
                  extra: {
                    'app_version': AppVersion.reporting,
                    'device_info':
                        '${Platform.operatingSystem} ${Platform.operatingSystemVersion}',
                  },
                ),
              ),
              ListTile(
                leading: const Icon(Icons.cleaning_services_outlined),
                title: const Text('聊天附件缓存'),
                subtitle: Text(
                  '${cacheStats.fileCount} 个可清理附件 · ${attachmentCacheSize(cacheStats.totalBytes)}'
                  '${cacheStats.pendingCount > 0 ? '\n${cacheStats.pendingCount} 个未上传附件保留用于重试' : ''}',
                ),
                trailing: Text(
                  cacheBusy ? '处理中' : '清理',
                  style: const TextStyle(color: LinkxTheme.blue, fontSize: 13),
                ),
                onTap: confirming || cacheBusy || widget.app.busy
                    ? null
                    : () => _clearCache(),
              ),
              ListTile(
                leading: const Icon(Icons.delete_sweep_outlined),
                title: const Text('清除本地数据'),
                subtitle: const Text('退出当前账号，清理本机附件副本与浏览记录'),
                trailing: const Icon(Icons.chevron_right_rounded, size: 18),
                onTap: confirming || cacheBusy || widget.app.busy
                    ? null
                    : () => _clearCache(logout: true),
              ),
              AboutVersionTile(
                versionLabel: AppVersion.label,
                currentOrigin: () => widget.app.api.origins.current,
              ),
            ],
          ),
          const SizedBox(height: 24),
          OutlinedButton(
            onPressed: confirming || cacheBusy || widget.app.busy
                ? null
                : _logout,
            child: const Text('退出登录'),
          ),
          if (widget.app.error != null)
            Padding(
              padding: const EdgeInsets.all(12),
              child: Text(
                widget.app.error!,
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            ),
        ],
      ),
    );
  }
}

class _AccountSection extends StatelessWidget {
  const _AccountSection({required this.title, required this.children});
  final String title;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 24),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(4, 0, 4, 10),
          child: Text(
            title,
            style: const TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w500,
              color: LinkxTheme.muted,
            ),
          ),
        ),
        Material(
          color: Colors.white,
          borderRadius: BorderRadius.circular(18),
          clipBehavior: Clip.antiAlias,
          child: ListTileTheme(
            data: ListTileThemeData(
              contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 3),
              minLeadingWidth: 24,
              iconColor: LinkxTheme.muted,
              titleTextStyle: TextStyle(
                fontFamily: 'Geist Sans',
                fontFamilyFallback: linkxHanFallback,
                color: LinkxTheme.ink,
                fontSize: 15,
                fontWeight: FontWeight.w500,
              ),
              subtitleTextStyle: TextStyle(
                fontFamily: 'Geist Sans',
                fontFamilyFallback: linkxHanFallback,
                color: LinkxTheme.muted,
                fontSize: 12,
                height: 1.6,
              ),
            ),
            child: Column(
              children: [
                for (var index = 0; index < children.length; index++) ...[
                  children[index],
                  if (index < children.length - 1)
                    const Divider(height: 1, indent: 56, endIndent: 16),
                ],
              ],
            ),
          ),
        ),
      ],
    ),
  );
}

class FormFieldSpec {
  const FormFieldSpec(
    this.key,
    this.label, {
    this.initial = '',
    this.required = true,
    this.secret = false,
    this.confirm = false,
    this.minLength = 0,
    this.maxLength,
    this.multiline = false,
  });
  final String key, label, initial;
  final bool required, secret, confirm, multiline;
  final int minLength;
  final int? maxLength;
}

class ApiFormPage extends StatefulWidget {
  const ApiFormPage({
    super.key,
    required this.app,
    required this.title,
    required this.route,
    required this.fields,
    this.extra = const {},
  });
  final AppController app;
  final String title, route;
  final List<FormFieldSpec> fields;
  final Json extra;
  @override
  State<ApiFormPage> createState() => _ApiFormPageState();
}

class _ApiFormPageState extends State<ApiFormPage> {
  final form = GlobalKey<FormState>();
  late final controllers = {
    for (final field in widget.fields)
      field.key: TextEditingController(text: field.initial),
  };
  bool busy = false;
  String? error;
  @override
  void dispose() {
    for (final controller in controllers.values) {
      controller.dispose();
    }
    super.dispose();
  }

  Future<void> _save() async {
    if (busy || !form.currentState!.validate()) return;
    setState(() {
      busy = true;
      error = null;
    });
    try {
      await widget.app.api.post(widget.route, {
        ...widget.extra,
        for (final field in widget.fields)
          field.key: field.secret
              ? controllers[field.key]!.text
              : controllers[field.key]!.text.trim(),
      });
      if (mounted) Navigator.pop(context);
    } catch (e) {
      if (mounted) setState(() => error = friendlyError(e));
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text(widget.title)),
    body: Form(
      key: form,
      child: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          for (final field in widget.fields) ...[
            Padding(
              padding: const EdgeInsets.only(bottom: 16),
              child: TextFormField(
                controller: controllers[field.key],
                enabled: !busy,
                obscureText: field.secret,
                autocorrect: !field.secret,
                enableSuggestions: !field.secret,
                minLines: field.multiline ? 4 : 1,
                maxLines: field.multiline ? 6 : 1,
                maxLength: field.maxLength,
                decoration: InputDecoration(labelText: field.label),
                validator: (value) =>
                    field.required && (value ?? '').trim().isEmpty
                    ? '请填写${field.label}'
                    : (value ?? '').length < field.minLength
                    ? '至少 ${field.minLength} 位字符'
                    : null,
              ),
            ),
            if (field.confirm)
              Padding(
                padding: const EdgeInsets.only(bottom: 16),
                child: TextFormField(
                  obscureText: true,
                  enabled: !busy,
                  decoration: const InputDecoration(labelText: '再次输入新密码'),
                  validator: (value) =>
                      value == controllers[field.key]!.text ? null : '两次密码不一致',
                ),
              ),
          ],
          if (error != null)
            Padding(
              padding: const EdgeInsets.only(bottom: 16),
              child: Text(error!, style: const TextStyle(color: Colors.red)),
            ),
          FilledButton(
            onPressed: busy ? null : _save,
            child: Text(busy ? '提交中…' : '保存'),
          ),
        ],
      ),
    ),
  );
}

class PrivacyPage extends StatefulWidget {
  const PrivacyPage({super.key, required this.app});
  final AppController app;
  @override
  State<PrivacyPage> createState() => _PrivacyPageState();
}

class _PrivacyPageState extends State<PrivacyPage> {
  Json? privacy;
  String? error;
  bool saving = false;
  late final String owner;
  late final int ownerGeneration;
  bool get ownsPage =>
      mounted &&
      owner.isNotEmpty &&
      widget.app.vault.generation == ownerGeneration &&
      widget.app.vault.session?.userId == owner;
  @override
  void initState() {
    super.initState();
    owner = widget.app.vault.session?.userId ?? '';
    ownerGeneration = widget.app.vault.generation;
    _load();
  }

  Future<void> _load() async {
    if (!ownsPage) return;
    try {
      final data = await widget.app.api.get('/front/api/user/privacy');
      if (ownsPage) {
        setState(() {
          privacy = Map<String, dynamic>.from(data as Map);
          error = null;
        });
      }
    } catch (e) {
      if (ownsPage) setState(() => error = friendlyError(e));
    }
  }

  Future<void> _save(String key, dynamic value) async {
    if (!ownsPage || saving || privacy == null) return;
    setState(() => saving = true);
    try {
      final result = await widget.app.api.post('/front/api/user/privacy', {
        key: value,
      });
      if (ownsPage) {
        setState(() {
          privacy = {
            ...privacy!,
            key: value,
            if (result is Map) ...Map<String, dynamic>.from(result),
          };
        });
      }
    } catch (failure) {
      if (mounted && ownsPage) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(friendlyError(failure))));
      }
    } finally {
      if (ownsPage) setState(() => saving = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('隐私管理')),
    body: error != null
        ? StateMessage(error!, retry: _load)
        : privacy == null
        ? const Center(child: CircularProgressIndicator())
        : ListView(
            children: [
              for (final entry in {
                'online_visibility': '在线状态可见性',
                'group_invite_permission': '谁能邀请我进群',
              }.entries)
                ListTile(
                  title: Text(entry.value),
                  trailing: DropdownButton<int>(
                    value:
                        (int.tryParse('${privacy![entry.key]}') ??
                                (entry.key == 'group_invite_permission'
                                    ? 1
                                    : 0))
                            .clamp(0, 2),
                    items: const [
                      DropdownMenuItem(value: 0, child: Text('所有人')),
                      DropdownMenuItem(value: 1, child: Text('好友')),
                      DropdownMenuItem(value: 2, child: Text('没有人')),
                    ],
                    onChanged: saving
                        ? null
                        : (value) {
                            if (value != null) _save(entry.key, value);
                          },
                  ),
                ),
              SwitchListTile(
                title: const Text('允许群聊中发起好友添加'),
                subtitle: const Text('精准搜索仍可申请'),
                value: [
                  true,
                  1,
                  '1',
                ].contains(privacy!['allow_group_friend_add']),
                onChanged: saving
                    ? null
                    : (value) => _save('allow_group_friend_add', value),
              ),
            ],
          ),
  );
}
