import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:linkx_flutter/app_controller.dart';
import 'package:linkx_flutter/im/openim_service.dart';
import 'package:linkx_flutter/theme.dart';
import 'package:linkx_flutter/ui/live_pages.dart';
import 'package:linkx_flutter/ui/meeting_pages.dart';

import 'support/fakes.dart';

void main() {
  for (final size in [
    const Size(320, 640),
    const Size(390, 844),
    const Size(844, 390),
  ]) {
    for (final page in ['meeting', 'live']) {
      testWidgets('$page center fits $size without overflow', (tester) async {
        tester.view.physicalSize = size;
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        final fixture = ApiFixture(
          (request) => request.path.endsWith('/config')
              ? ok({
                  'permissions': {
                    'can_start': true,
                    'can_join': true,
                    'can_schedule': true,
                  },
                })
              : ok({'data': [], 'streams': []}),
        );
        fixture.vault.session = session();
        final app = AppController(
          api: fixture.api,
          vault: fixture.vault,
          im: OpenImService(fixture.origins, 2),
        );
        await tester.pumpWidget(
          MaterialApp(
            theme: LinkxTheme.light,
            localizationsDelegates: GlobalMaterialLocalizations.delegates,
            supportedLocales: const [Locale('zh', 'CN')],
            home: page == 'meeting'
                ? MeetingCenterPage(app: app)
                : LiveCenterPage(app: app),
          ),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        if (page == 'meeting') {
          expect(find.text('快速开会'), findsOneWidget);
        }
        await tester.pumpWidget(const SizedBox());
      });
    }
  }
}
