import 'package:flutter_test/flutter_test.dart';
import 'package:linkx_flutter/calls/media_policy.dart';
import 'package:linkx_flutter/core/api_error.dart';

void main() {
  const approved = {
    'mediaProvider': 'cn2',
    'cn2FallbackApproved': true,
    'mediaEpoch': 2,
    'mediaNode': 'existing-node',
    'serverURL': 'wss://rtc.example.test',
    'token': 'signed-by-backend',
  };
  test('CN2 uses exact old credential names and explicit epoch approval', () {
    expect(approvedCn2(approved), true);
    expect(approvedCn2({...approved, 'cn2FallbackApproved': false}), false);
    expect(approvedCn2({...approved, 'mediaEpoch': 1}), false);
    expect(
      approvedCn2({...approved, 'serverURL': 'ws://rtc.example.test'}),
      false,
    );
    expect(
      approvedCn2({
        ...approved,
        'serverURL': 'wss://password@rtc.example.test',
      }),
      false,
    );
    expect(approvedCn2(approved, minimumEpoch: 3), false);
  });
  test('only explicit permanent region failures trigger old fallback gate', () {
    expect(
      regionUnavailable(const ApiError('enter failed', code: -3301)),
      false,
    );
    expect(
      regionUnavailable(const ApiError('gateway', statusCode: 502)),
      false,
    );
    expect(
      regionUnavailable(const ApiError('signature', code: -100013)),
      false,
    );
    expect(regionUnavailable(const ApiError('region', code: -100038)), true);
    expect(
      regionUnavailable(
        const ApiError('services are not available in your region'),
      ),
      true,
    );
  });
}
