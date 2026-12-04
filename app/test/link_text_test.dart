import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:linkx_flutter/ui/link_text.dart';

void main() {
  test('message links keep the address and leave trailing punctuation', () {
    final links = messageLinks(
      '看这个 https://download.linkx.click/ ，还有 http://a.test/b.',
    );
    expect(links.map((link) => link.url), [
      'https://download.linkx.click/',
      'http://a.test/b',
    ]);
    expect(messageLinks('普通文字'), isEmpty);
    expect(messageLinks('javascript:alert(1)'), isEmpty);
  });

  testWidgets('tapping a chat link opens that address', (tester) async {
    Uri? opened;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: LinkText(
            '这个软件已更新 https://download.linkx.click/',
            open: (uri) async {
              opened = uri;
              return true;
            },
          ),
        ),
      ),
    );
    expect(find.textContaining('https://download.linkx.click/'), findsOneWidget);
    await tester.tap(find.textContaining('https://download.linkx.click/'));
    await tester.pump();
    expect(opened.toString(), 'https://download.linkx.click/');
  });
}
