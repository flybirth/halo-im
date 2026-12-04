import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:webview_flutter/webview_flutter.dart';

import '../app_controller.dart';
import '../core/api_error.dart';
import '../core/business_api.dart';
import 'shared.dart';

Uri browserTarget(String input) {
  final value = input.trim();
  if (value.isEmpty) throw const ApiError('请输入网址或搜索内容');
  if (RegExp(r'^[a-z][a-z0-9+.-]*:', caseSensitive: false).hasMatch(value)) {
    final uri = Uri.tryParse(value);
    if (uri == null ||
        !['http', 'https'].contains(uri.scheme) ||
        uri.host.isEmpty ||
        uri.userInfo.isNotEmpty) {
      throw const ApiError('仅支持不包含登录凭据的 HTTP/HTTPS 网页');
    }
    return uri;
  }
  if (RegExp(
    r'^(?:[\w-]+\.)+[a-z]{2,}(?::\d+)?(?:[/?#].*)?$',
    caseSensitive: false,
  ).hasMatch(value)) {
    return Uri.parse('https://$value');
  }
  return Uri.https('www.bing.com', '/search', {'q': value});
}

class BrowserPage extends StatefulWidget {
  const BrowserPage({super.key, required this.app, this.target = ''});
  final AppController app;
  final String target;
  @override
  State<BrowserPage> createState() => _BrowserPageState();
}

class _BrowserPageState extends State<BrowserPage> {
  final address = TextEditingController();
  late final WebViewController web;
  String current = '', title = '', error = '';
  int progress = 100;
  bool back = false, forward = false;
  List<String> recent = [];
  late final String owner;
  late final int ownerGeneration;
  late final String storageKey;
  int navigation = 0, historyRevision = 0;
  Future<void> historyWrites = Future<void>.value();

  bool get ownsPage =>
      mounted &&
      owner.isNotEmpty &&
      widget.app.vault.generation == ownerGeneration &&
      widget.app.vault.session?.userId == owner;

  void _notice(String message) {
    if (!ownsPage) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _moveHistory({bool next = false}) async {
    if (!ownsPage) return;
    try {
      if (next) {
        await web.goForward();
      } else {
        await web.goBack();
      }
    } catch (_) {
      _notice(next ? '暂时无法前进，请重试' : '暂时无法后退，请重试或关闭浏览器');
    }
  }

  Future<void> _historyOperation(Future<void> Function() action) {
    final next = historyWrites.then((_) => action());
    historyWrites = next.then<void>(
      (_) {},
      onError: (Object _, StackTrace _) {},
    );
    return next;
  }

  Future<void> _finished(String url) async {
    final page = navigation, revision = historyRevision;
    bool currentPage() => ownsPage && page == navigation && url == current;
    if (!currentPage()) return;
    try {
      final canBack = await web.canGoBack();
      if (!currentPage()) return;
      final canForward = await web.canGoForward();
      if (!currentPage()) return;
      final pageTitle = await web.getTitle();
      if (!currentPage()) return;
      setState(() {
        back = canBack;
        forward = canForward;
        title = pageTitle ?? '';
        progress = 100;
      });
      if (error.isEmpty && current.isNotEmpty) {
        try {
          await _historyOperation(() async {
            if (!currentPage() || revision != historyRevision) return;
            final next = [
              url,
              ...recent.where((entry) => entry != url),
            ].take(8).toList();
            await widget.app.vault.store.write(storageKey, jsonEncode(next));
            if (currentPage() && revision == historyRevision) {
              setState(() => recent = next);
            }
          });
        } catch (_) {
          if (currentPage()) _notice('网页已打开，但最近访问暂时无法保存');
        }
      }
    } catch (_) {
      if (currentPage()) {
        setState(() => progress = 100);
        _notice('网页状态暂时无法更新，请重试');
      }
    }
  }

  @override
  void initState() {
    super.initState();
    owner = widget.app.vault.session?.userId ?? '';
    ownerGeneration = widget.app.vault.generation;
    storageKey = 'browser_recent_$owner';
    // A standalone browser: no business tokens, cookies, JS bridges or
    // injected credentials are copied into arbitrary third-party pages.
    web = WebViewController()
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..setNavigationDelegate(
        NavigationDelegate(
          onNavigationRequest: (request) {
            if (!ownsPage) return NavigationDecision.prevent;
            final uri = Uri.tryParse(request.url);
            if (uri?.scheme != 'https' || uri!.userInfo.isNotEmpty) {
              if (request.isMainFrame && mounted) {
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(content: Text('已阻止非安全网页跳转，可复制链接在外部浏览器处理')),
                );
              }
              return NavigationDecision.prevent;
            }
            return NavigationDecision.navigate;
          },
          onProgress: (value) {
            if (ownsPage) setState(() => progress = value);
          },
          onPageStarted: (value) {
            if (ownsPage) {
              navigation++;
              setState(() {
                current = value;
                address.text = value;
                error = '';
              });
            }
          },
          onPageFinished: _finished,
          onWebResourceError: (failure) {
            if (failure.isForMainFrame == true && ownsPage) {
              setState(() {
                error = '网页加载失败，请重试或在外部浏览器打开';
                progress = 100;
              });
            }
          },
        ),
      );
    _loadRecent();
    if (widget.target.isNotEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _open(widget.target);
      });
    }
  }

  Future<void> _loadRecent() async {
    final revision = historyRevision;
    try {
      final stored = jsonDecode(
        await widget.app.vault.store.read(storageKey) ?? '[]',
      );
      if (stored is List && ownsPage && revision == historyRevision) {
        setState(() => recent = stored.whereType<String>().take(8).toList());
      }
    } catch (_) {
      /* An invalid optional history cannot block browsing. */
    }
  }

  Future<void> _open(String value) => runAction(context, () async {
    if (!ownsPage) return;
    final uri = browserTarget(value);
    if (uri.scheme == 'http') {
      if (await confirmAction(
        context,
        '未加密网页',
        '此地址使用 HTTP，内容可能被窃听或修改。是否在系统浏览器打开？',
      )) {
        if (!ownsPage) return;
        if (!await launchUrl(uri, mode: LaunchMode.externalApplication)) {
          throw const ApiError('无法打开此链接');
        }
      }
      return;
    }
    await web.loadRequest(uri);
    if (ownsPage) {
      setState(() {
        current = '$uri';
        address.text = current;
        error = '';
      });
    }
  });
  @override
  void dispose() {
    navigation++;
    historyRevision++;
    address.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !back,
    onPopInvokedWithResult: (didPop, _) {
      if (!didPop) _moveHistory();
    },
    child: Scaffold(
      appBar: AppBar(
        title: Text(
          title.isEmpty ? 'Halo 浏览器' : title,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
        leading: IconButton(
          tooltip: '关闭浏览器',
          onPressed: () => Navigator.pop(context),
          icon: const Icon(Icons.close),
        ),
        actions: [
          PopupMenuButton<String>(
            onSelected: (value) => runAction(context, () async {
              if (value == 'copy') {
                await copyWithFeedback(
                  context,
                  current,
                  successMessage: '链接已复制',
                );
              }
              if (value == 'external' && current.isNotEmpty) {
                await launchUrl(
                  Uri.parse(current),
                  mode: LaunchMode.externalApplication,
                );
              }
              if (value == 'clear') {
                if (!ownsPage) return;
                historyRevision++;
                await _historyOperation(() async {
                  if (!ownsPage) return;
                  await widget.app.vault.store.delete(storageKey);
                  if (ownsPage) setState(() => recent = []);
                });
              }
            }),
            itemBuilder: (_) => [
              PopupMenuItem(
                value: 'copy',
                enabled: current.isNotEmpty,
                child: const Text('复制链接'),
              ),
              PopupMenuItem(
                value: 'external',
                enabled: current.isNotEmpty,
                child: const Text('外部浏览器打开'),
              ),
              const PopupMenuItem(value: 'clear', child: Text('清除最近访问')),
            ],
          ),
        ],
      ),
      body: SafeArea(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
              child: TextField(
                controller: address,
                keyboardType: TextInputType.url,
                textInputAction: TextInputAction.go,
                onSubmitted: _open,
                decoration: InputDecoration(
                  hintText: '搜索或输入网址',
                  prefixIcon: const Icon(Icons.public),
                  suffixIcon: IconButton(
                    tooltip: '前往',
                    onPressed: () => _open(address.text),
                    icon: const Icon(Icons.arrow_forward),
                  ),
                ),
              ),
            ),
            if (progress < 100) LinearProgressIndicator(value: progress / 100),
            Expanded(
              child: current.isEmpty
                  ? ListView(
                      children: [
                        const Padding(
                          padding: EdgeInsets.all(24),
                          child: Text('最近访问'),
                        ),
                        for (final url in recent)
                          ListTile(
                            title: Text(Uri.tryParse(url)?.host ?? url),
                            subtitle: Text(
                              url,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                            onTap: () => _open(url),
                          ),
                      ],
                    )
                  : Stack(
                      children: [
                        WebViewWidget(controller: web),
                        if (error.isNotEmpty)
                          ColoredBox(
                            color: Theme.of(context).scaffoldBackgroundColor,
                            child: StateMessage(
                              error,
                              retry: () => _open(current),
                            ),
                          ),
                      ],
                    ),
            ),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceEvenly,
              children: [
                IconButton(
                  tooltip: '后退',
                  onPressed: back ? () => _moveHistory() : null,
                  icon: const Icon(Icons.arrow_back),
                ),
                IconButton(
                  tooltip: '前进',
                  onPressed: forward ? () => _moveHistory(next: true) : null,
                  icon: const Icon(Icons.arrow_forward),
                ),
                IconButton(
                  tooltip: '刷新',
                  onPressed: current.isEmpty ? null : () => _open(current),
                  icon: const Icon(Icons.refresh),
                ),
              ],
            ),
          ],
        ),
      ),
    ),
  );
}

class ArticlePage extends StatelessWidget {
  const ArticlePage({super.key, required this.article});
  final Json article;
  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Halo 资讯')),
    body: SelectionArea(
      child: ListView(
        padding: const EdgeInsets.all(24),
        children: [
          Text(
            '${article['category'] ?? ''}',
            style: TextStyle(color: Theme.of(context).colorScheme.primary),
          ),
          const SizedBox(height: 12),
          Text(
            '${article['title'] ?? ''}',
            style: Theme.of(context).textTheme.headlineSmall,
          ),
          const SizedBox(height: 12),
          Text('${article['date'] ?? ''} · ${article['readTime'] ?? ''}'),
          const SizedBox(height: 24),
          Text(
            '${article['summary'] ?? ''}',
            style: Theme.of(context).textTheme.titleMedium,
          ),
          for (final paragraph in article['paragraphs'] as List? ?? [])
            Padding(
              padding: const EdgeInsets.only(top: 20),
              child: Text('$paragraph', style: const TextStyle(height: 1.8)),
            ),
          const SizedBox(height: 32),
          const Text('Halo 官方资讯 · 功能说明请以实际服务状态为准'),
        ],
      ),
    ),
  );
}
