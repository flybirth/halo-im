import 'package:integration_test/integration_test_driver.dart';

Future<void> main() => integrationDriver(
  timeout: const Duration(minutes: 14),
  writeResponseOnFailure: true,
  responseDataCallback: (data) async {
    // The probe emits only a fixed schema of safe labels, numbers and booleans.
    await writeResponseData(
      data,
      destinationDirectory: 'build/preview',
      testOutputFilename: 'group-readonly-probe-safe-events',
    );
  },
);
