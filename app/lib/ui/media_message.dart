import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_openim_sdk/flutter_openim_sdk.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:video_player/video_player.dart';

import '../app_controller.dart';
import '../core/api_error.dart';
import '../core/received_media_cache.dart';
import '../im/chat_controller.dart';
import '../theme.dart';
import 'chat_media_save.dart';
import 'link_text.dart';
import 'media_preview_frame.dart';
import 'shared.dart';
import 'social_pages.dart';
import 'voice_message_tile.dart';

export 'voice_message_tile.dart' show VoiceMessageTile;

class VideoMessagePage extends StatefulWidget {
  const VideoMessagePage({
    super.key,
    required this.url,
    this.app,
    this.userId,
    this.localPath,
  });
  final String url;
  final AppController? app;
  final String? userId;
  final String? localPath;
  @override
  State<VideoMessagePage> createState() => _VideoMessagePageState();
}

class _VideoMessagePageState extends State<VideoMessagePage>
    with WidgetsBindingObserver {
  VideoPlayerController? player;
  String? error;
  bool fullscreen = false;
  bool _foreground = true;
  bool _visible = true;
  bool _autoPlay = true;
  int _loadGeneration = 0;
  Completer<void>? _initializing;
  Timer? _loadTimer;

  bool get _canPlay =>
      mounted &&
      _foreground &&
      _visible &&
      widget.app?.calls.active != true &&
      widget.app?.meetingActive != true;

  @override
  void initState() {
    super.initState();
    _foreground =
        WidgetsBinding.instance.lifecycleState == null ||
        WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed;
    WidgetsBinding.instance.addObserver(this);
    widget.app?.calls.addListener(_callChanged);
    unawaited(_load());
  }

  Future<void> _load() async {
    final generation = ++_loadGeneration;
    _cancelInitialization();
    final previous = player;
    player = null;
    previous?.removeListener(_playerChanged);
    if (previous != null) unawaited(_disposePlayer(previous));
    if (mounted) setState(() => error = null);
    try {
      final uri = Uri.tryParse(widget.url);
      if (uri == null || uri.scheme != 'https' || uri.host.isEmpty) {
        throw const ApiError('视频地址无效');
      }
      final userId = widget.userId ?? '';
      File? cached;
      if (userId.isNotEmpty) {
        cached = await ReceivedMediaCache.forUser(userId).existing(widget.url);
      }
      final current = cached != null
          ? VideoPlayerController.file(cached)
          : VideoPlayerController.networkUrl(uri);
      if (cached == null && userId.isNotEmpty) {
        unawaited(ReceivedMediaCache.forUser(userId).store(widget.url));
      }
      player = current;
      current.addListener(_playerChanged);
      final ready = _initializing = Completer<void>();
      final timer = _loadTimer = Timer(const Duration(seconds: 20), () {
        if (!ready.isCompleted) {
          ready.completeError(const ApiError('视频加载超时，请检查网络后重试'));
        }
      });
      unawaited(
        current.initialize().then(
          (_) {
            if (!ready.isCompleted) ready.complete();
          },
          onError: (Object error, StackTrace stack) {
            if (!ready.isCompleted) ready.completeError(error, stack);
          },
        ),
      );
      try {
        await ready.future;
      } finally {
        timer.cancel();
        if (identical(_initializing, ready)) {
          _initializing = null;
          _loadTimer = null;
        }
      }
      if (!mounted || generation != _loadGeneration) return;
      setState(() => error = null);
      if (_autoPlay && _canPlay) await _play(current);
    } catch (e) {
      if (mounted && generation == _loadGeneration) {
        setState(() => error = friendlyError(e));
        final failed = player;
        player = null;
        failed?.removeListener(_playerChanged);
        if (failed != null) unawaited(_disposePlayer(failed));
      }
    }
  }

  void _cancelInitialization() {
    _loadTimer?.cancel();
    _loadTimer = null;
    final ready = _initializing;
    _initializing = null;
    if (ready != null && !ready.isCompleted) ready.complete();
  }

  static Future<void> _disposePlayer(VideoPlayerController current) async {
    try {
      await current.dispose();
    } catch (_) {
      // A native decoder already released by the OS must not crash navigation.
    }
  }

  void _playerChanged() {
    if (!_canPlay && player?.value.isPlaying == true) {
      // Also covers a native auto-resume or a seek gesture finishing after an
      // incoming call disabled the player controls.
      _interrupt();
      return;
    }
    if (player?.value.hasError == true && mounted && error == null) {
      setState(() => error = '视频暂时无法播放，请重试或选择其他视频');
      _interrupt();
    }
  }

  Future<void> _pause() async {
    try {
      await player?.pause();
    } catch (_) {
      if (mounted) setState(() => error = '视频播放已中断，请重试');
    }
  }

  void _interrupt() {
    // Returning from a phone call/background never unexpectedly resumes sound,
    // including when decoding was still initializing at the interruption.
    _autoPlay = false;
    unawaited(_pause());
  }

  void _callChanged() {
    if (!_canPlay) _interrupt();
    if (mounted) setState(() {});
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _visible =
        (ModalRoute.isCurrentOf(context) ?? true) &&
        TickerMode.valuesOf(context).enabled;
    if (!_visible) _interrupt();
  }

  Future<void> _play(VideoPlayerController current) async {
    if (!_canPlay || current != player) return;
    try {
      await VoiceMessageTile.pauseActive();
      if (!_canPlay || current != player) return;
      await current.play();
      if (!_canPlay && current == player) await _pause();
    } catch (e) {
      if (mounted && current == player) {
        setState(() => error = friendlyError(e));
      }
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _foreground = state == AppLifecycleState.resumed;
    if (!_foreground) _interrupt();
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    widget.app?.calls.removeListener(_callChanged);
    _loadGeneration++;
    _cancelInitialization();
    final current = player;
    player = null;
    current?.removeListener(_playerChanged);
    if (current != null) unawaited(_disposePlayer(current));
    if (fullscreen) {
      unawaited(SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge));
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => MediaPreviewFrame(
    title: '视频',
    fullscreen: fullscreen,
    actions: [
      if (!fullscreen && (widget.userId ?? '').isNotEmpty)
        IconButton(
          tooltip: '保存到手机',
          onPressed: () => runAction(
            context,
            () => saveChatMedia(
              context,
              userId: widget.userId!,
              url: widget.url,
              localPath: widget.localPath,
              name: 'video.mp4',
              kind: 'video',
            ),
          ),
          icon: const Icon(Icons.download_outlined),
        ),
    ],
    child: error != null
        ? Center(
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    error!,
                    textAlign: TextAlign.center,
                    style: const TextStyle(color: Colors.white),
                  ),
                  const SizedBox(height: 16),
                  TextButton.icon(
                    style: TextButton.styleFrom(
                      foregroundColor: Colors.white,
                      backgroundColor: Colors.white12,
                    ),
                    onPressed: () {
                      _autoPlay = true;
                      unawaited(_load());
                    },
                    icon: const Icon(Icons.refresh),
                    label: const Text('重新加载'),
                  ),
                ],
              ),
            ),
          )
        : player?.value.isInitialized != true
        ? const Center(child: CircularProgressIndicator(color: Colors.white))
        : Column(
            children: [
              Expanded(
                child: Center(
                  child: AspectRatio(
                    aspectRatio: player!.value.aspectRatio,
                    child: VideoPlayer(player!),
                  ),
                ),
              ),
              VideoProgressIndicator(
                player!,
                allowScrubbing: _canPlay,
                colors: const VideoProgressColors(
                  playedColor: LinkxTheme.blue,
                  bufferedColor: Color(0xFF8C919B),
                  backgroundColor: Color(0xFF343842),
                ),
              ),
              Row(
                children: [
                  ValueListenableBuilder(
                    valueListenable: player!,
                    builder: (_, value, _) => IconButton(
                      color: Colors.white,
                      tooltip: value.isPlaying ? '暂停' : '播放',
                      onPressed: !_canPlay
                          ? null
                          : () => value.isPlaying ? _pause() : _play(player!),
                      icon: Icon(
                        value.isPlaying ? Icons.pause : Icons.play_arrow,
                      ),
                    ),
                  ),
                  ValueListenableBuilder(
                    valueListenable: player!,
                    builder: (_, value, _) => Text(
                      '${_time(value.position)} / ${_time(value.duration)}',
                      style: const TextStyle(color: Colors.white, fontSize: 13),
                    ),
                  ),
                  const Spacer(),
                  IconButton(
                    color: Colors.white,
                    tooltip: fullscreen ? '退出全屏' : '全屏',
                    onPressed: () {
                      setState(() => fullscreen = !fullscreen);
                      SystemChrome.setEnabledSystemUIMode(
                        fullscreen
                            ? SystemUiMode.immersiveSticky
                            : SystemUiMode.edgeToEdge,
                      );
                    },
                    icon: Icon(
                      fullscreen ? Icons.fullscreen_exit : Icons.fullscreen,
                    ),
                  ),
                ],
              ),
            ],
          ),
  );

  static String _time(Duration duration) {
    final minutes = duration.inMinutes.toString().padLeft(2, '0');
    final seconds = (duration.inSeconds % 60).toString().padLeft(2, '0');
    return '$minutes:$seconds';
  }
}

Widget? mediaMessage(
  AppController app,
  Message message,
  BuildContext context, {
  bool voiceEnabled = true,
}) {
  if (message.contentType == 103) {
    return ListenableBuilder(
      listenable: app.calls,
      builder: (context, _) => VoiceMessageTile(
        url: app.api.origins.mediaUrl(message.soundElem?.sourceUrl ?? ''),
        seconds: message.soundElem?.duration ?? 0,
        mine: message.sendID == app.im.userId,
        enabled: voiceEnabled && !app.calls.active && !app.meetingActive,
        resolveLocal: (url) async {
          final cache = ReceivedMediaCache.forUser(app.im.userId);
          final path = message.soundElem?.soundPath;
          if (path != null && path.startsWith('/')) {
            final local = File(path);
            if (await local.exists()) {
              return (await cache.adopt(
                local,
                url.isEmpty ? 'local:$path' : url,
              ))?.path;
            }
          }
          return (await cache.store(url))?.path;
        },
      ),
    );
  }
  if (message.contentType == 104) {
    return InkWell(
      onTap: () => openPage(
        context,
        VideoMessagePage(
          url: app.api.origins.mediaUrl(message.videoElem?.videoUrl ?? ''),
          app: app,
          userId: app.im.userId,
          localPath: message.videoElem?.videoPath,
        ),
      ),
      child: SizedBox(
        width: 210,
        height: 150,
        child: Stack(
          alignment: Alignment.center,
          children: [
            if ((message.videoElem?.snapshotUrl ?? '').isNotEmpty)
              Positioned.fill(
                child: CachedMediaView(
                  url: app.api.origins.mediaUrl(message.videoElem!.snapshotUrl!),
                  userId: app.im.userId,
                  fit: BoxFit.cover,
                  cacheWidth: (210 * MediaQuery.devicePixelRatioOf(context))
                      .ceil(),
                  error: const ColoredBox(color: Colors.black12),
                ),
              ),
            const CircleAvatar(
              backgroundColor: Colors.black54,
              child: Icon(Icons.play_arrow, color: Colors.white),
            ),
          ],
        ),
      ),
    );
  }
  if (message.contentType == 105) {
    final name = message.fileElem?.fileName ?? '文件';
    final url = app.api.origins.mediaUrl(message.fileElem?.sourceUrl ?? '');
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Flexible(
          child: TextButton.icon(
            icon: const Icon(Icons.insert_drive_file_outlined),
            label: Text(name, overflow: TextOverflow.ellipsis),
            onPressed: () => runAction(context, () async {
              final cached = await ReceivedMediaCache.forUser(
                app.im.userId,
              ).existing(url);
              if (cached != null) {
                try {
                  final opened = await launchUrl(
                    Uri.file(cached.path),
                    mode: LaunchMode.externalApplication,
                  );
                  if (opened) return;
                } catch (_) {
                  // A missing file association still opens the remote copy.
                }
              }
              final uri = Uri.tryParse(url);
              if (uri == null ||
                  uri.scheme != 'https' ||
                  uri.host.isEmpty ||
                  !await launchUrl(uri, mode: LaunchMode.externalApplication)) {
                throw const ApiError('文件暂时无法打开');
              }
            }),
          ),
        ),
        TextButton(
          onPressed: () => runAction(
            context,
            () => saveChatMedia(
              context,
              userId: app.im.userId,
              url: url,
              localPath: message.fileElem?.filePath,
              name: name,
              kind: 'file',
            ),
          ),
          child: const Text('保存'),
        ),
      ],
    );
  }
  if (message.contentType == 114) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        LinkText(message.quoteElem?.text ?? ''),
        const Divider(),
        Text(
          '引用：${messageSummary(message.quoteElem?.quoteMessage)}',
          maxLines: 3,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(fontSize: 12, color: Colors.blueGrey),
        ),
      ],
    );
  }
  return null;
}
