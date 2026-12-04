import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:linkx_flutter/theme.dart';
import 'package:linkx_flutter/ui/media_message.dart';
import 'package:linkx_flutter/ui/media_preview_frame.dart';
import 'package:video_player_platform_interface/video_player_platform_interface.dart';

import 'support/preview_video_platform.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late VideoPlayerPlatform original;
  late PreviewVideoPlatform platform;
  setUp(() {
    original = VideoPlayerPlatform.instance;
    platform = PreviewVideoPlatform();
    VideoPlayerPlatform.instance = platform;
  });
  tearDown(() => VideoPlayerPlatform.instance = original);
  setUpAll(() async {
    for (final font in {
      'MaterialIcons': 'fonts/MaterialIcons-Regular.otf',
      'Geist Sans': 'assets/fonts/Geist.ttf',
      'Noto Sans SC': 'assets/fonts/NotoSansSC.ttf',
      'Chakra Petch': 'assets/fonts/ChakraPetch-Medium.ttf',
    }.entries) {
      await (FontLoader(font.key)..addFont(rootBundle.load(font.value))).load();
    }
  });

  void checkHeader(WidgetTester tester, String title) {
    final bar = tester.widget<AppBar>(find.byType(AppBar));
    final titleContext = tester.element(find.text(title));
    expect(DefaultTextStyle.of(titleContext).style.color, Colors.white);
    expect(bar.titleTextStyle?.fontFamily, 'Chakra Petch');
    expect(bar.titleTextStyle?.fontFamilyFallback, contains('Noto Sans SC'));
    expect(bar.iconTheme?.color, Colors.white);
    expect(bar.backgroundColor, Colors.black);
    expect(bar.systemOverlayStyle?.statusBarIconBrightness, Brightness.light);
    expect(bar.systemOverlayStyle?.statusBarBrightness, Brightness.dark);
    expect(
      bar.systemOverlayStyle?.systemNavigationBarIconBrightness,
      Brightness.light,
    );
  }

  for (final size in [const Size(390, 844), const Size(844, 390)]) {
    testWidgets('video readable on black with bright media at $size', (
      tester,
    ) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final navigator = GlobalKey<NavigatorState>();
      await tester.pumpWidget(
        RepaintBoundary(
          key: const ValueKey('media-preview'),
          child: MaterialApp(
            debugShowCheckedModeBanner: false,
            theme: LinkxTheme.light,
            navigatorKey: navigator,
            home: Scaffold(appBar: AppBar(title: const Text('聊天'))),
          ),
        ),
      );
      navigator.currentState!.push(
        MaterialPageRoute<void>(
          builder: (_) => const VideoMessagePage(
            url: 'https://media.example.test/video.mp4',
          ),
        ),
      );
      await tester.pumpAndSettle();
      checkHeader(tester, '视频');
      expect(find.byType(BackButton), findsOneWidget);
      expect(find.text('00:00 / 01:22'), findsOneWidget);
      expect(
        DefaultTextStyle.of(tester.element(find.text('00:00 / 01:22')))
            .style
            .color,
        Colors.white,
      );
      for (final button in tester.widgetList<IconButton>(
        find.byType(IconButton),
      )) {
        if (button.tooltip == '暂停' || button.tooltip == '全屏') {
          expect(button.color, Colors.white);
        }
      }
      expect(tester.takeException(), isNull);
      if (size.width == 390) {
        await expectLater(
          find.byKey(const ValueKey('media-preview')),
          matchesGoldenFile('goldens/video-preview-phone.png'),
        );
      }
      await tester.tap(find.byTooltip('全屏'));
      await tester.pumpAndSettle();
      expect(find.byType(AppBar), findsNothing);
      expect(find.byTooltip('退出全屏'), findsOneWidget);
      expect(platform.created, 1);
      await tester.tap(find.byTooltip('退出全屏'));
      await tester.pumpAndSettle();
      checkHeader(tester, '视频');
      await tester.tap(find.byType(BackButton));
      await tester.pumpAndSettle();
      final lightBar = tester.widget<AppBar>(find.byType(AppBar));
      expect(
        Theme.of(tester.element(find.byWidget(lightBar)))
            .appBarTheme
            .systemOverlayStyle,
        SystemUiOverlayStyle.dark,
      );
      expect(
        DefaultTextStyle.of(tester.element(find.text('聊天'))).style.color,
        LinkxTheme.ink,
      );
      await tester.pumpWidget(const SizedBox());
      await tester.pump();
      // Stream cancellation in the plugin can finish on the real event loop.
      await tester.runAsync(() => Future<void>.delayed(Duration.zero));
      expect(platform.disposed, 1);
    });
  }

  testWidgets('invalid video error stays readable', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: LinkxTheme.light,
        home: const VideoMessagePage(url: 'invalid'),
      ),
    );
    await tester.pumpAndSettle();
    checkHeader(tester, '视频');
    expect(find.text('视频地址无效'), findsOneWidget);
    expect(tester.widget<Text>(find.text('视频地址无效')).style?.color, Colors.white);
    expect(platform.created, 0);
  });

  testWidgets('image preview shares readable title and failure state', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: LinkxTheme.light,
        home: const ImageMessagePage(
          url: 'https://media.example.test/image.jpg',
        ),
      ),
    );
    await tester.pumpAndSettle();
    checkHeader(tester, '图片');
    expect(find.text('图片加载失败，请返回重试'), findsOneWidget);
    expect(
      DefaultTextStyle.of(tester.element(find.text('图片加载失败，请返回重试')))
          .style
          .color,
      Colors.white,
    );
    expect(tester.takeException(), isNull);
  });
}
