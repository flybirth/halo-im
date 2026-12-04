import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../app_controller.dart';
import '../core/business_api.dart';
import '../theme.dart';
import 'shared.dart';
import 'browser_page.dart';
import 'social_pages.dart';

class DiscoverPage extends StatefulWidget {
  const DiscoverPage({super.key, required this.app});
  final AppController app;
  @override
  State<DiscoverPage> createState() => _DiscoverPageState();
}

class _DiscoverPageState extends State<DiscoverPage> {
  List<Json> apps = [], news = [], ads = [];
  List<Json> articles = [];
  final query = TextEditingController();
  bool loading = true;
  String? error;
  int request = 0;
  Future<void>? pendingLoad;
  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    request++;
    query.dispose();
    super.dispose();
  }

  Future<void> _load() {
    if (pendingLoad != null) return pendingLoad!;
    final operation = _fetch();
    pendingLoad = operation;
    return operation.whenComplete(() => pendingLoad = null);
  }

  Future<void> _fetch() async {
    final current = ++request;
    final generation = widget.app.vault.generation;
    final userId = widget.app.vault.session?.userId;
    bool currentRequest() =>
        mounted &&
        current == request &&
        widget.app.vault.generation == generation &&
        widget.app.vault.session?.userId == userId;
    if (!widget.app.enabled('discover_enabled')) {
      setState(() => loading = false);
      return;
    }
    setState(() {
      loading = true;
      error = null;
    });
    List<Json> rows(dynamic data) => data is List
        ? data
              .whereType<Map>()
              .map((row) => Map<String, dynamic>.from(row))
              .toList()
        : [];

    Future<void> loadSection(
      String section,
      void Function(List<Json>) apply,
    ) async {
      if (!widget.app.enabled('discover_${section}_enabled')) return;
      try {
        final data = rows(
          await widget.app.api.get('/front/api/discover/$section'),
        );
        if (currentRequest()) setState(() => apply(data));
      } catch (e) {
        // A failed optional section must not hide or erase another section's
        // successful response (or its previously loaded content).
        if (currentRequest()) setState(() => error = friendlyError(e));
      }
    }

    Future<void> loadNews() async {
      await loadSection('news', (data) {
        news = data;
        articles = [];
      });
      if (!currentRequest() ||
          news.isNotEmpty ||
          !widget.app.enabled('discover_news_enabled') ||
          !widget.app.enabled('discover_fallback_enabled')) {
        return;
      }
      try {
        final data = rows(
          jsonDecode(
            await rootBundle.loadString('assets/content/discover.json'),
          ),
        );
        if (currentRequest()) setState(() => articles = data);
      } catch (e) {
        if (currentRequest()) setState(() => error = friendlyError(e));
      }
    }

    // Publish each independent section as soon as it arrives. A slow ad
    // endpoint no longer delays the first useful content on the page.
    await Future.wait([
      loadSection('apps', (data) => apps = data),
      loadNews(),
      loadSection('ads', (data) => ads = data.take(3).toList()),
    ]);
    if (currentRequest()) setState(() => loading = false);
  }

  Future<void> _open(Json item) async {
    final target = item['target_url']?.toString() ?? '';
    final article = RegExp(r'^linkx://article/([A-Za-z0-9_-]{1,100})$')
        .firstMatch(target);
    if (article != null) {
      final bundled = (jsonDecode(
        await rootBundle.loadString('assets/content/discover.json'),
      ) as List).whereType<Map>();
      final match = bundled.where((value) => value['id'] == article.group(1));
      if (mounted && match.isNotEmpty) {
        await openPage(
          context,
          ArticlePage(article: Map<String, dynamic>.from(match.first)),
        );
      }
      return;
    }
    final uri = Uri.tryParse(target);
    if (uri == null ||
        !['https', 'http'].contains(uri.scheme) ||
        uri.host.isEmpty ||
        uri.userInfo.isNotEmpty) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('该内容尚未配置有效网页链接')));
      return;
    }
    await openPage(context, BrowserPage(app: widget.app, target: '$uri'));
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.app.enabled('discover_enabled')) {
      return const StateMessage('发现页暂未开放');
    }
    return RefreshIndicator(
      onRefresh: _load,
      child: CustomScrollView(
        key: const PageStorageKey('discover-scroll'),
        physics: const AlwaysScrollableScrollPhysics(),
        keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
        slivers: [
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 28),
            sliver: SliverMainAxisGroup(
              slivers: [
                SliverToBoxAdapter(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (widget.app.enabled('discover_browser_enabled'))
                        Padding(
                          padding: const EdgeInsets.only(bottom: 24),
                          child: TextField(
                            controller: query,
                            textInputAction: TextInputAction.go,
                            onSubmitted: (value) {
                              if (value.trim().isNotEmpty) {
                                openPage(
                                  context,
                                  BrowserPage(app: widget.app, target: value),
                                );
                              }
                            },
                            decoration: InputDecoration(
                              hintText: '搜索或输入网址',
                              prefixIcon: const Icon(
                                Icons.public_rounded,
                                size: 21,
                              ),
                              suffixIcon: IconButton(
                                tooltip: '前往',
                                icon: const Icon(Icons.arrow_forward),
                                onPressed: () {
                                  if (query.text.trim().isNotEmpty) {
                                    openPage(
                                      context,
                                      BrowserPage(
                                        app: widget.app,
                                        target: query.text,
                                      ),
                                    );
                                  }
                                },
                              ),
                            ),
                          ),
                        ),
                      if (apps.isNotEmpty)
                        _DiscoverHeading(
                          title: '应用与服务',
                          detail: '${apps.length} 个服务',
                        ),
                      if (loading)
                        const Padding(
                          padding: EdgeInsets.only(bottom: 16),
                          child: LinearProgressIndicator(minHeight: 2),
                        ),
                      if (error != null)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 16),
                          child: Material(
                            color: Colors.white,
                            borderRadius: BorderRadius.circular(16),
                            child: Padding(
                              padding: const EdgeInsets.all(16),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  const Text(
                                    '内容暂时无法更新',
                                    style: TextStyle(
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                  const SizedBox(height: 6),
                                  Text(
                                    error!,
                                    style: Theme.of(context)
                                        .textTheme
                                        .bodySmall,
                                  ),
                                  TextButton.icon(
                                    onPressed: loading ? null : _load,
                                    icon: const Icon(
                                      Icons.refresh_rounded,
                                      size: 18,
                                    ),
                                    label: const Text('重新加载'),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
                SliverList.builder(
                  itemCount: apps.length,
                  itemBuilder: (context, index) {
                    final item = apps[index];
                    return Padding(
                      padding: const EdgeInsets.only(bottom: 10),
                      child: _DiscoverCard(
                        title: '${item['name'] ?? '应用服务'}',
                        subtitle: '${item['description'] ?? ''}',
                        icon: Icons.widgets_outlined,
                        image: widget.app.api.origins.mediaUrl(
                          '${item['icon'] ?? item['icon_url'] ?? ''}',
                        ),
                        onTap: () => _open(item),
                      ),
                    );
                  },
                ),
                if (ads.isNotEmpty) ...[
                  const SliverToBoxAdapter(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        SizedBox(height: 16),
                        _DiscoverHeading(title: '推荐内容', detail: '推广'),
                      ],
                    ),
                  ),
                  SliverList.builder(
                    itemCount: ads.length,
                    itemBuilder: (context, index) {
                      final item = ads[index];
                      return Padding(
                        padding: const EdgeInsets.only(bottom: 10),
                        child: _DiscoverCard(
                          title: '${item['title'] ?? '推荐内容'}',
                          subtitle:
                              '${item['subtitle'] ?? item['source'] ?? ''}',
                          icon: Icons.campaign_outlined,
                          onTap: () => _open(item),
                        ),
                      );
                    },
                  ),
                ],
                if (news.isNotEmpty || articles.isNotEmpty) ...[
                  SliverToBoxAdapter(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        const SizedBox(height: 16),
                        _DiscoverHeading(
                          title: '最新资讯',
                          detail: '${news.length + articles.length} 篇内容',
                        ),
                      ],
                    ),
                  ),
                  SliverList.builder(
                    itemCount: news.length + articles.length,
                    itemBuilder: (context, index) => Material(
                      color: Colors.white,
                      borderRadius: BorderRadius.vertical(
                        top: index == 0
                            ? const Radius.circular(18)
                            : Radius.zero,
                        bottom: index == news.length + articles.length - 1
                            ? const Radius.circular(18)
                            : Radius.zero,
                      ),
                      clipBehavior: Clip.antiAlias,
                      child: Column(
                        children: [
                          Builder(
                            builder: (context) {
                              final bundled = index >= news.length;
                              final item = bundled
                                  ? articles[index - news.length]
                                  : news[index];
                              final metadata = bundled
                                  ? [
                                          item['category'],
                                          item['date'],
                                          item['readTime'],
                                        ]
                                        .where(
                                          (value) =>
                                              value != null &&
                                              '$value'.isNotEmpty,
                                        )
                                        .join(' · ')
                                  : '${item['source'] ?? item['subtitle'] ?? ''}';
                              return InkWell(
                                onTap: () => bundled
                                    ? openPage(
                                        context,
                                        ArticlePage(article: item),
                                      )
                                    : _open(item),
                                child: Padding(
                                  padding: const EdgeInsets.all(18),
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      if (metadata.isNotEmpty)
                                        Padding(
                                          padding: const EdgeInsets.only(
                                            bottom: 7,
                                          ),
                                          child: Text(
                                            metadata,
                                            style: const TextStyle(
                                              fontSize: 11,
                                              color: LinkxTheme.muted,
                                              height: 1.5,
                                            ),
                                          ),
                                        ),
                                      Row(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                          Expanded(
                                            child: Text(
                                              '${item['title'] ?? ''}',
                                              style: const TextStyle(
                                                fontSize: 16,
                                                fontWeight: FontWeight.w600,
                                                height: 1.5,
                                              ),
                                            ),
                                          ),
                                          const SizedBox(width: 12),
                                          Icon(
                                            bundled
                                                ? Icons.chevron_right_rounded
                                                : Icons.arrow_outward_rounded,
                                            color: LinkxTheme.muted,
                                            size: 18,
                                          ),
                                        ],
                                      ),
                                      if ('${item['summary'] ?? ''}'.isNotEmpty)
                                        Padding(
                                          padding: const EdgeInsets.only(
                                            top: 7,
                                          ),
                                          child: Text(
                                            '${item['summary']}',
                                            maxLines: 2,
                                            overflow: TextOverflow.ellipsis,
                                            style: Theme.of(context)
                                                .textTheme
                                                .bodySmall,
                                          ),
                                        ),
                                    ],
                                  ),
                                ),
                              );
                            },
                          ),
                          if (index < news.length + articles.length - 1)
                            const Divider(height: 1, indent: 18, endIndent: 18),
                        ],
                      ),
                    ),
                  ),
                ],
                SliverToBoxAdapter(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (!loading &&
                          error == null &&
                          apps.isEmpty &&
                          news.isEmpty &&
                          ads.isEmpty &&
                          articles.isEmpty)
                        const Padding(
                          padding: EdgeInsets.symmetric(vertical: 32),
                          child: StateMessage('暂时没有新内容\n下拉即可刷新'),
                        ),
                      Padding(
                        padding: const EdgeInsets.fromLTRB(8, 24, 8, 0),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Icon(
                              Icons.verified_user_outlined,
                              color: LinkxTheme.muted,
                              size: 16,
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                '保护好你的账号：不要向任何人提供验证码、密码或账户验证信息。',
                                style: Theme.of(context).textTheme.bodySmall,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _DiscoverHeading extends StatelessWidget {
  const _DiscoverHeading({required this.title, required this.detail});
  final String title, detail;
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 12),
    child: Wrap(
      alignment: WrapAlignment.spaceBetween,
      crossAxisAlignment: WrapCrossAlignment.center,
      spacing: 12,
      runSpacing: 4,
      children: [
        Text(title, style: Theme.of(context).textTheme.titleMedium),
        Text(detail, style: Theme.of(context).textTheme.bodySmall),
      ],
    ),
  );
}

class _DiscoverCard extends StatelessWidget {
  const _DiscoverCard({
    required this.title,
    required this.subtitle,
    required this.icon,
    required this.onTap,
    this.image = '',
  });
  final String title, subtitle, image;
  final IconData icon;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) => Material(
    color: Colors.white,
    borderRadius: BorderRadius.circular(18),
    clipBehavior: Clip.antiAlias,
    child: InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Row(
          children: [
            if (image.isNotEmpty)
              UserAvatar(name: title, url: image, radius: 24)
            else
              Container(
                width: 48,
                height: 48,
                decoration: BoxDecoration(
                  color: const Color(0xFFEDF2FF),
                  borderRadius: BorderRadius.circular(15),
                ),
                child: Icon(icon, color: LinkxTheme.blue, size: 23),
              ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  if (subtitle.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(top: 5),
                      child: Text(
                        subtitle,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                    ),
                ],
              ),
            ),
            const SizedBox(width: 10),
            const Icon(
              Icons.arrow_outward_rounded,
              color: LinkxTheme.muted,
              size: 18,
            ),
          ],
        ),
      ),
    ),
  );
}
