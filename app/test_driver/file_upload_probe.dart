import 'package:integration_test/integration_test_driver.dart';

Future<void> main() => integrationDriver(
  timeout: const Duration(minutes: 112),
  writeResponseOnFailure: true,
  responseDataCallback: (data) async {
    // Only the bounded, fixed diagnostic facts created by the probe. No SDK
    // responses, URLs, identifiers, credentials, names or exception strings.
    await writeResponseData(
      data,
      destinationDirectory: 'build/preview',
      testOutputFilename: 'file-upload-probe-safe-events',
    );
  },
);
