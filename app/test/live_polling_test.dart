import 'package:flutter_test/flutter_test.dart';

import 'live_realtime_test.dart' show LiveRealtimeFixture;

void main() {
  Future<void> flush(WidgetTester tester) async {
    for (var i = 0; i < 12; i++) {
      await tester.pump(const Duration(milliseconds: 1));
    }
  }

  testWidgets(
    'subscribed live uses periodic HTTP safety refresh, not fast polling',
    (tester) async {
      final f = LiveRealtimeFixture();
      var closed = false;
      addTearDown(() {
        if (!closed) f.close();
      });
      f.live.start();
      await flush(tester);
      f.socket.emit({'type': 'ready'});
      await flush(tester);
      f.socket.accept();
      await flush(tester);
      expect(f.realtime.connected, isTrue);
      expect(f.live.live, isTrue);
      expect(f.live.busy, isFalse);
      f.business.adapter.requests.clear();
      for (var tick = 0; tick < 9; tick++) {
        await tester.pump(const Duration(seconds: 3));
        await flush(tester);
      }
      expect(f.business.adapter.requests, isEmpty);
      await tester.pump(const Duration(seconds: 3));
      await flush(tester);
      expect(
        f.business.adapter.requests.where((r) => r.path.endsWith('/status')),
        hasLength(1),
      );
      expect(
        f.business.adapter.requests.where((r) => r.path.endsWith('/chat')),
        isNotEmpty,
      );
      f.close();
      closed = true;
      await flush(tester);
    },
  );

  testWidgets(
    'channel authorization failure restores fast polling despite healthy socket',
    (tester) async {
      final f = LiveRealtimeFixture();
      var closed = false;
      addTearDown(() {
        if (!closed) f.close();
      });
      f.live.start();
      await flush(tester);
      f.socket.emit({'type': 'ready'});
      await flush(tester);
      f.socket.accept();
      await flush(tester);
      f.socket.emit({
        'type': 'error',
        'code': 'forbidden',
        'channel': 'live:stream',
      });
      await flush(tester);
      expect(f.realtime.connected, isTrue);
      f.business.adapter.requests.clear();
      await tester.pump(const Duration(seconds: 3));
      await flush(tester);
      expect(
        f.business.adapter.requests.where((r) => r.path.endsWith('/chat')),
        hasLength(1),
      );
      f.close();
      closed = true;
      await flush(tester);
    },
  );
}
