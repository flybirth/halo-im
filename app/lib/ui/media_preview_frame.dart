import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/received_media_cache.dart';
import 'chat_media_save.dart';
import 'shared.dart';

/// Local dark chrome for media; the rest of the app keeps its light theme.
class MediaPreviewFrame extends StatelessWidget {
  const MediaPreviewFrame({
    super.key,
    required this.title,
    required this.child,
    this.fullscreen = false,
    this.actions = const [],
  });

  final String title;
  final Widget child;
  final bool fullscreen;
  final List<Widget> actions;

  static const overlay = SystemUiOverlayStyle(
    statusBarColor: Colors.transparent,
    statusBarIconBrightness: Brightness.light,
    statusBarBrightness: Brightness.dark,
    systemNavigationBarColor: Colors.black,
    systemNavigationBarIconBrightness: Brightness.light,
    systemNavigationBarDividerColor: Colors.transparent,
  );

  @override
  Widget build(BuildContext context) => AnnotatedRegion<SystemUiOverlayStyle>(
    value: overlay,
    child: Scaffold(
      backgroundColor: Colors.black,
      appBar: fullscreen
          ? null
          : AppBar(
              title: Text(title),
              backgroundColor: Colors.black,
              foregroundColor: Colors.white,
              // foregroundColor does not override the explicit ink color in
              // the global titleTextStyle. Keep the brand font, replace color.
              titleTextStyle: Theme.of(context).appBarTheme.titleTextStyle
                  ?.copyWith(color: Colors.white),
              iconTheme: const IconThemeData(color: Colors.white),
              actionsIconTheme: const IconThemeData(color: Colors.white),
              systemOverlayStyle: overlay,
              surfaceTintColor: Colors.transparent,
              elevation: 0,
              scrolledUnderElevation: 0,
              actions: actions,
            ),
      body: SafeArea(
        child: DefaultTextStyle.merge(
          style: const TextStyle(color: Colors.white),
          child: IconTheme(
            data: const IconThemeData(color: Colors.white),
            child: child,
          ),
        ),
      ),
    ),
  );
}

class ImageMessagePage extends StatelessWidget {
  const ImageMessagePage({super.key, required this.url, this.userId});
  final String url;
  final String? userId;

  @override
  Widget build(BuildContext context) => MediaPreviewFrame(
    title: '图片',
    actions: [
      if ((userId ?? '').isNotEmpty)
        IconButton(
          tooltip: '保存到手机',
          onPressed: () => runAction(
            context,
            () => saveChatMedia(
              context,
              userId: userId!,
              url: url,
              name: 'image.jpg',
              kind: 'image',
            ),
          ),
          icon: const Icon(Icons.download_outlined),
        ),
    ],
    child: Center(
      child: InteractiveViewer(
        child: CachedMediaView(
          url: url,
          userId: userId,
          error: const Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.broken_image_outlined, size: 32),
              SizedBox(height: 12),
              Text('图片加载失败，请返回重试'),
            ],
          ),
        ),
      ),
    ),
  );
}

/// Shows a cached file when this phone already has the bytes, otherwise the
/// network image, and keeps a copy for the next open.
class CachedMediaView extends StatefulWidget {
  const CachedMediaView({
    super.key,
    required this.url,
    this.userId,
    this.width,
    this.height,
    this.fit = BoxFit.contain,
    this.cacheWidth,
    this.error = const SizedBox.shrink(),
  });

  final String url;
  final String? userId;
  final double? width, height;
  final BoxFit fit;
  final int? cacheWidth;
  final Widget error;

  @override
  State<CachedMediaView> createState() => _CachedMediaViewState();
}

class _CachedMediaViewState extends State<CachedMediaView> {
  File? _file;
  var _ready = false;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  @override
  void didUpdateWidget(CachedMediaView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.url != widget.url || oldWidget.userId != widget.userId) {
      _ready = false;
      _file = null;
      unawaited(_load());
    }
  }

  Future<void> _load() async {
    final userId = widget.userId ?? '';
    final url = widget.url;
    if (kIsWeb || userId.isEmpty) {
      if (mounted) setState(() => _ready = true);
      return;
    }
    final cache = ReceivedMediaCache.forUser(userId);
    final existing = await cache.existing(url);
    if (!mounted || url != widget.url) return;
    if (existing != null) {
      setState(() {
        _file = existing;
        _ready = true;
      });
      return;
    }
    setState(() => _ready = true);
    final stored = await cache.store(url);
    if (!mounted || url != widget.url || stored == null) return;
    setState(() => _file = stored);
  }

  @override
  Widget build(BuildContext context) {
    if (!_ready) {
      return const CircularProgressIndicator(color: Colors.white);
    }
    if (_file != null) {
      return Image.file(
        _file!,
        width: widget.width,
        height: widget.height,
        fit: widget.fit,
        cacheWidth: widget.cacheWidth,
        errorBuilder: (_, _, _) => widget.error,
      );
    }
    if (widget.url.isEmpty) return widget.error;
    return Image.network(
      widget.url,
      width: widget.width,
      height: widget.height,
      fit: widget.fit,
      cacheWidth: widget.cacheWidth,
      gaplessPlayback: true,
      webHtmlElementStrategy: WebHtmlElementStrategy.fallback,
      loadingBuilder: (_, image, progress) => progress == null
          ? image
          : const CircularProgressIndicator(color: Colors.white),
      errorBuilder: (_, _, _) => widget.error,
    );
  }
}
