import 'package:integration_test/integration_test_driver.dart';

Future<void> main() => integrationDriver(
  timeout: const Duration(minutes: 5),
  writeResponseOnFailure: true,
  responseDataCallback: (data) async {
    // Only synthetic fixture metadata, frame times and Flutter VM trace events.
    // No account credentials, chat contents or production responses are read.
    await writeResponseData(
      data,
      destinationDirectory: 'build/preview',
      testOutputFilename: 'smoothness-profile',
    );
    if (data == null) return;
    for (final entry in data.entries) {
      if (entry.key.endsWith('_timeline') && entry.value is Map) {
        await writeResponseData(
          Map<String, dynamic>.from(entry.value as Map),
          destinationDirectory: 'build/preview',
          testOutputFilename: entry.key,
        );
      }
    }
  },
);
