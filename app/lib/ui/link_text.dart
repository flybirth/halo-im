import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../theme.dart';

final _messageLink = RegExp(r'https?://[^\s<>\[\]{}]+', caseSensitive: false);
const _trailingLinkPunctuation = '.,;:!?)]}\'"”’》';

/// http(s) links inside a chat string. Trailing punctuation stays outside the link.
List<({int start, int end, String url})> messageLinks(String text) {
  final found = <({int start, int end, String url})>[];
  for (final match in _messageLink.allMatches(text)) {
    final raw = match.group(0)!;
    var end = raw.length;
    while (end > 0 && _trailingLinkPunctuation.contains(raw[end - 1])) {
      end--;
    }
    final target = raw.substring(0, end);
    final uri = Uri.tryParse(target);
    if (uri == null ||
        uri.host.isEmpty ||
        (uri.scheme != 'http' && uri.scheme != 'https')) {
      continue;
    }
    found.add((
      start: match.start,
      end: match.start + end,
      url: target,
    ));
  }
  return found;
}

Future<bool> openMessageLink(Uri uri) {
  if (uri.scheme != 'http' && uri.scheme != 'https') return Future.value(false);
  return launchUrl(uri, mode: LaunchMode.externalApplication);
}

/// Plain text when there is no link, so existing bubbles keep the same widget.
class LinkText extends StatefulWidget {
  const LinkText(
    this.text, {
    super.key,
    this.style,
    this.textAlign,
    this.maxLines,
    this.overflow,
    this.open,
  });

  final String text;
  final TextStyle? style;
  final TextAlign? textAlign;
  final int? maxLines;
  final TextOverflow? overflow;
  final Future<bool> Function(Uri uri)? open;

  @override
  State<LinkText> createState() => _LinkTextState();
}

class _LinkTextState extends State<LinkText> {
  final List<TapGestureRecognizer> _recognizers = [];
  String? _builtFor;

  @override
  void dispose() {
    _release();
    super.dispose();
  }

  void _release() {
    for (final recognizer in _recognizers) {
      recognizer.dispose();
    }
    _recognizers.clear();
    _builtFor = null;
  }

  Future<void> _open(String url) async {
    final uri = Uri.tryParse(url);
    if (uri == null) return;
    final opened = await (widget.open ?? openMessageLink)(uri);
    if (!opened && mounted) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('链接暂时无法打开')));
    }
  }

  @override
  Widget build(BuildContext context) {
    final links = messageLinks(widget.text);
    if (links.isEmpty) {
      _release();
      return Text(
        widget.text,
        style: widget.style,
        textAlign: widget.textAlign,
        maxLines: widget.maxLines,
        overflow: widget.overflow,
      );
    }
    if (_builtFor != widget.text) {
      _release();
      _builtFor = widget.text;
    }
    if (_recognizers.length != links.length) {
      _release();
      _builtFor = widget.text;
      for (final link in links) {
        _recognizers.add(TapGestureRecognizer()..onTap = () => _open(link.url));
      }
    }
    final style = widget.style ?? DefaultTextStyle.of(context).style;
    final spans = <InlineSpan>[];
    var cursor = 0;
    for (var i = 0; i < links.length; i++) {
      final link = links[i];
      if (link.start > cursor) {
        spans.add(TextSpan(text: widget.text.substring(cursor, link.start)));
      }
      spans.add(
        TextSpan(
          text: widget.text.substring(link.start, link.end),
          style: style.copyWith(color: LinkxTheme.blue),
          recognizer: _recognizers[i],
        ),
      );
      cursor = link.end;
    }
    if (cursor < widget.text.length) {
      spans.add(TextSpan(text: widget.text.substring(cursor)));
    }
    return Text.rich(
      TextSpan(style: style, children: spans),
      textAlign: widget.textAlign ?? TextAlign.start,
      maxLines: widget.maxLines,
      overflow: widget.overflow ?? TextOverflow.clip,
    );
  }
}
