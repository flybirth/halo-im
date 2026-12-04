import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// Static safety contract: prevents a future Gradle edit from silently merging
/// a drive probe into the normal client's Android identity. This does not
/// replace inspecting the application ID in a built diagnostic APK.
void main() {
  final gradle = File('android/app/build.gradle.kts').readAsStringSync();
  final normalized = gradle.replaceAll(RegExp(r'\s+'), ' ');

  test('live probe flag is explicit and rejected outside test routing', () {
    expect(
      normalized,
      contains('when (linkxDefines["LINKX_LIVE_PROBE"] ?: "false")'),
    );
    expect(normalized, contains('"true" -> true "false" -> false'));
    expect(
      normalized,
      contains(
        'throw GradleException("LINKX_LIVE_PROBE must be true or false")',
      ),
    );
    expect(
      normalized,
      contains(
        'if (linkxLiveProbe) { if (linkxEnvironment != "test") { '
        'throw GradleException("Live diagnostics require LINKX_ENVIRONMENT=test")',
      ),
    );
    expect(
      normalized,
      contains('"test" -> if (linkxTestOrigin != "https://test.linkx.buzz")'),
    );
  });

  test('only the canonical live probe entrypoint accepts the probe flag', () {
    expect(normalized, contains('providers.gradleProperty("target")'));
    expect(
      normalized,
      contains(
        'val linkxIsLiveProbeTarget = linkxTargetFile == '
        'linkxFlutterRoot.resolve( "integration_test/live_webrtc_probe_test.dart" '
        ').canonicalFile',
      ),
    );
    expect(
      normalized,
      contains('if (!linkxIsLiveProbeTarget) { throw GradleException('),
    );
    expect(
      normalized,
      contains('else if (linkxIsLiveProbeTarget) { throw GradleException('),
    );
    expect(
      normalized,
      contains('The live WebRTC probe target requires LINKX_LIVE_PROBE=true'),
    );
  });

  test('probe, normal test and production each retain distinct identities', () {
    expect(
      normalized,
      contains(
        'val linkxApplicationId = when { '
        'linkxProductionRelease -> "top.haloim.app" '
        'linkxLiveProbe -> "top.haloim.app.liveprobe" '
        'linkxEnvironment == "test" -> "top.haloim.app.test" '
        'else -> "top.haloim.app.debug" }',
      ),
    );
    expect(normalized, contains('applicationId = linkxApplicationId'));
    expect(RegExp(r'\bapplicationId\s*=').allMatches(gradle), hasLength(1));
  });
}
