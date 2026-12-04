import 'runtime_origins.dart';

/// Copy of the production S3 line list, packed with the app.
///
/// Source: https://haloim-cfg-1467009550.cos.ap-singapore.myqcloud.com/ga.json
/// A successful fetch of that document still wins. This list is used only
/// when the document cannot be fetched and this install has no saved copy.
class BundledRuntimeOrigins {
  static final List<Uri> production = RuntimeOrigins.parse(document);

  static const document = '''
[
  {"domain":"https://haloim.krghsg.cn","id":1},
  {"domain":"https://haloim.xansbk.cn","id":2},
  {"domain":"https://app.haloim.top","id":3}
]
''';
}
