# LINKX Flutter client

Halo Flutter Web, Android WebView shell and iOS client.

## Non-negotiable compatibility boundaries

- No backend, database, OpenIM protocol, call signaling or existing client changes as part of this migration, except separately authorized test-server fixes explicitly documented below.
- Use existing business endpoints and payloads; never put TRTC signing keys or server credentials in this app.
- Production runtime domains come from the same remote configuration contract. No production domains are embedded as fallback. The explicitly authorized Android test build is isolated as described below.
- Android/iOS platform IDs remain the existing OpenIM IDs. A separate app does **not** imply the server permits simultaneous same-platform sessions.
- Halo iOS identity is `top.haloim.app` / `top.haloim.app.ScreenShare` /
  `group.top.haloim.app`. Do not reuse LINKX bundle IDs, profiles, or APNs topic.
- Existing uni-app `.wgt` updates are NOT Flutter updates. Never install an old-client update in this client.
- UI uses locally bundled Geist Sans, Chakra Petch and Noto Sans SC, plus the existing official LINKX logo.

## Verification

This mobile-only publication does not include the pending PC/legacy-client
changes or the local cross-client inventory/preview scripts that depend on
them. Cross-client compatibility verification remains an **OPEN release gate**;
it is not replaced by the checks below. Historical results later in this file
describe local runs, not successful runs of this clean checkout or Codemagic.

Run commands from this directory:

```powershell
flutter pub get --enforce-lockfile
flutter analyze --no-pub
flutter test --no-pub
```

After those checks, an isolated Android test APK can be built with:

```powershell
flutter build apk --profile --no-pub --target-platform android-arm64 --dart-define-from-file=config/test-routing.json
```

The output is `build/app/outputs/flutter-apk/app-profile.apk`, using the
isolated `buzz.linkx.linkx_flutter.test` identity and test-server routing. It is
**development/debug-signed, not a production release**. Building does not install
the APK or prove physical-device behavior; use only designated test accounts.

The config URL is a build-time value, not an editable arbitrary login-server field. Do not paste account passwords or signing secrets into build defines.

### Android production signing

The owner selected the legacy production application ID `com.linkx.im`.
It is enabled only by `config/android-production.json` in a normal
`lib/main.dart` release build. Test, live-probe and development-preview
identities remain separate. This config retains the existing production remote
routing document; it is not a test-server package.

Provide `LINKX_ANDROID_KEYSTORE` (absolute path), `LINKX_ANDROID_KEY_ALIAS`,
`LINKX_ANDROID_STORE_PASSWORD`, and `LINKX_ANDROID_KEY_PASSWORD` through the
local build process environment. Never commit their values, copy the keystore
into the repository, or place signing passwords in Dart defines.

```powershell
./tool/build-shell.ps1 apk --release --target-platform android-arm64 --dart-define-from-file=config/android-production.json
```

Do not run Flutter tests concurrently with this build. Keep the default pub
step: the pinned Flutter tool regenerates the Android plugin registrant for
release only when pub is enabled; `--no-pub` after tests can retain the
development-only integration-test registrant.

The historical manifest is `1.0.5+107`; keep subsequent Android version codes
increasing. The release uses R8 and resource shrinking. Direct-download APKs
compress native libraries; Android extracts these at installation, so the
installed footprint exceeds the download size. No native SDK is removed.
The application ProGuard rules retain Tencent's JNI/reflection classes;
without them R8 removes `com.tencent.liteav.base.JNIUtils` and LiteAV aborts
during startup. OpenIM and WebRTC supply their own consumer keep rules.
Always cold-start the actual minified release and check its process/logs after
installation; a successful build, signature check, or `am start` is not proof
that startup succeeded.
Retain the generated
Dart symbols and Android mapping files privately for crash diagnosis.
Validate the APK's actual application ID, version, ABIs and signing certificate
before distribution. Matching the owner's supplied key does not by itself
prove that a third-party-repackaged installation has the same certificate or
package name. Legacy login/local-data migration and production business-flow
acceptance are separate from successful signing and installation.

### Codemagic iOS checks and unsigned IPA

After this source and the repository-root `codemagic.yaml` are pushed:

1. Open the `linkx-im` application in Codemagic and choose **Switch to YAML
   configuration**. Use the committed root `codemagic.yaml`, not the default
   visual-editor workflow.
2. Select branch **`main`**. For the owner's existing external signing service,
   choose **`linkx-ios-unsigned-ipa`** (display name: `LINKX iOS QA and unsigned
   IPA`). To run checks without packaging, choose **`linkx-ios-compile-check`**
   (`LINKX iOS automated tests and compile`). Both explicitly use
   `frontend/flutter`; no platform selection or scripts need to be pasted.
3. Start the build manually after checking the account's available build minutes
   and billing. Checks are limited to 45 minutes; unsigned packaging to 60.
   Neither workflow has automatic triggers, publishing or Apple credentials.
4. The workflow runs source checks, locked dependency resolution, static
   analysis, all unit/widget tests, a real iOS simulator compile, and offline UI
   interactions on a newly created disposable simulator. Failures stop the job;
   there is no continue-on-error or test filter. Unit/widget results appear in
   the build's test report, with coverage and logs as downloadable artifacts.
5. Inspect the actual build result and collected `ios-readiness.json`,
   `flutter-tests.json`, `analyze.log`, `compile.log`, `result.json` and generated `Podfile.lock`.
   A failed step is a failed build; the committed configuration alone is not
   evidence that the job ran. The first CocoaPods resolution is not locked until
   its resulting lockfile has been reviewed.

The offline UI stage uses `integration_test/smoothness_test.dart`, not the
authenticated application entrypoint. It scrolls synthetic conversations and
contacts, switches tabs, opens chat, exercises the composer and attachment
panel, and checks for Flutter exceptions. Business HTTP and OpenIM calls are
intercepted. It never reads real login credentials or messages. The simulator
is created for this run only, and only that simulator is shut down/deleted.
This debug-mode check is **not** real-phone performance, production cold start,
login, APNs/CallKit, media or backend acceptance. The real `lib/main.dart` iOS
test-routing guard is not removed. The compile-only workflow exports no app.

The unsigned IPA workflow then compiles the **iPhone release target** using
`config/legacy-routing.json`, preserving `top.haloim.app`,
`top.haloim.app.ScreenShare` and `group.top.haloim.app`. It packages the application
as `Payload/Runner.app` inside `Halo-unsigned.ipa` with a SHA-256 manifest.
This is an input to the owner's signing provider, **not directly installable**.
It is not a simulator app renamed to `.ipa`, a signed release or an automatic
upload. The provider must sign embedded frameworks and the ScreenShare
extension as well as the main app, with compatible App Group, APNs and PushKit
capabilities. Signing under unrelated identities can break push/screen sharing;
a download link alone does not establish those services work.

The two native `PrivacyInfo.xcprivacy` resources declare only our own
UserDefaults usage: app-local defaults and the app's shared screen-share group.
They do not assert a completed SDK privacy audit or invent data-collection
declarations. Review the resolved native dependency lock and packaged SDK
manifests before distribution.

These workflows are prepared automation, not proof of their successful cloud
execution. The user's green `49fcd84` build covered the earlier compile-only
workflow. The new steps need a fresh build from the new commit. After signing,
iPhone notification/background/call/screen-share/live and cross-client checks
remain necessary; production backend fixes are a separate release scope.

### Low-latency live playback (0.3.18)

The audience controller reads the existing backend `playback_url` WebRTC
field and does not silently fall back to HLS/FLV. The user requires variable
Android package names, so a package-bound Tencent native player License is
not an acceptable dependency. The playback adapter must use a standard
WebRTC receive-only connection instead. Existing TRTC/LiveKit providers and
meeting/call signaling APIs remain unchanged. A shared audio-session coordinator
waits for local live playback cleanup before handing audio to a call, so delayed
live cleanup cannot deactivate the new call. Normal chat video attachments retain
their original player. Watching does not invoke camera/microphone capture.

The signaling contract follows the installed official `trtc-sdk-v5@5.19.1` LEB
plugin: HTTPS scheduler, `webrtc/v1/pullstream`, and best-effort `stopstream`.
It is not a WHEP/SRS endpoint. Signed playback URLs come only from the backend;
cloud API keys and Tencent native-player License credentials are not required by
this adapter. Pause/resume releases local media without waiting for remote HTTP.

Production signing and real Android/iOS first-frame, end-to-end delay,
cross-border network, background/foreground and interruption verification
remain release gates; compilation alone does not prove low latency.

The opt-in `integration_test/live_webrtc_probe_test.dart` receives only the
explicit test stream, never reads the login vault, and emits allowlisted numeric
statistics without signed URLs or SDP. Keep the short-lived source URL in an
ignored `*.local.json` file, never in application source or release defines.
**Flutter `drive` uninstalls its application by default on completion. Never run
it against a user's logged-in package.** Live probes use the isolated Android
identity `buzz.linkx.linkx_flutter.liveprobe`; additionally pass
`--keep-app-running` when driving a prebuilt diagnostic APK. Restore/leave the
normal app untouched and remove the temporary diagnostic package afterward.

2026-10-19 verification: 744 unit/widget tests passed, one existing
platform-limited test skipped, and analyzer clean. After the user started the
Tencent console test publisher, the Android x64 native receive-only probe
received real H264 frames and Opus packets, then passed pause, fresh-session
resume, and final local/remote teardown. Sanitized evidence is in
`build/preview/live-webrtc-probe-safe-events.json`. First-frame startup was
3.726 seconds; this is **not** a glass-to-glass delay measurement. The sampled
source audio was silent, so audible output and real-device latency remain
unverified. Three additional build-contract tests cover diagnostic isolation.

0.3.18 adds bounded transport recovery (1/2/4 seconds, at most three automatic
attempts per watch session), fresh backend authorization before reconnection,
and native receive/decode progress monitoring. Manual pause, covered routes,
backgrounding, calls, account changes and live termination cancel recovery.
Authentication, certificate, malformed-response and configuration failures are
not automatically retried. Network errors are typed; business writes are never
automatically replayed. Media-audio ownership survives a native cleanup timeout
until the underlying operation really settles; failed stops can be retried
without allowing stale cleanup to deactivate a newer session.

The viewer now exposes retry after a failed foreground authorization refresh,
removes stale native views while suspended, and keeps recovery controls visible
on short landscape screens and above the keyboard. Verification: 853 unit/widget
tests passed, one platform-limited skip, analyzer clean; legacy contract checks
still cover 39 pages, 104 HTTP operations and 61 SDK facade operations.

The expanded isolated native probe uses an in-memory business-status fixture
and a real Tencent WebRTC connection. It does not claim to test a logged-in
backend session, actual call signaling, or measured glass-to-glass latency.
Failed attempts are retained separately from successful evidence.

2026-10-19 extended native verification (isolated Android x64 profile build):
60 seconds of received video in an early run (1,307 decoded frames, zero
reported packet loss/freeze), foreground restoration after a real Home/app
switch in attempt 4, and a complete attempt 5 passing forced native-peer loss
with automatic recovery, one fresh status-fixture read, audio-session handoff
to a simulated call and back, three further pause/resume cycles, and teardown.
Attempt 5 first-frame startup was 2.694 seconds, not end-to-end latency. Native
media tests ran before the final two watchdog edge-case corrections; those
corrections additionally pass 39 adapter regressions. No real call was placed.

Do not mark full audio/production acceptance complete: received audio remained
zero-energy (with no concealed/lost samples). An earlier repeated-connect trial
received service code 104; it stopped safely and the next full run passed, but
the cause of that rejection is not established. Physical-device Android/iOS,
audible output, real backend-session recovery and glass-to-glass latency remain
release gates. Evidence: `build/preview/live-webrtc-stability-safe-events.json`
and separately retained `live-webrtc-stability-attempt*-safe-events.json`.

0.3.18+21 ARM64 and x86_64 test Profile APKs were built and APK-signature verified.
The x86_64 build was installed with `adb install -r`; the normal test app's
original install timestamp remained unchanged, startup reached the login page
without an observed native crash, and no account login/messages were attempted.
The isolated liveprobe application and temporary signed-URL config/APKs were
removed; sanitized test evidence was retained. The ARM64 handoff copy is on the
workstation desktop. Production was not deployed.

`config/legacy-routing.json` contains the public routing document URL recovered
from the existing online LINKX client. It uses the **existing backend and third-party
services**, not a new environment. On this Windows workstation `tool/flutter.ps1`
also finds the locally installed Flutter SDK without a global PATH change.

The locally recorded test preview handoff target was
`build/preview/linkx-0.3.18-test-android-arm64.apk` (Android 7.0+, ARM64; development-signed Profile build).
That historical handoff and its local preview wrapper are not included in this
publication. For the clean-checkout command and output, use Verification above.
Use designated test accounts: installing alongside the old app does not guarantee
the backend allows the same account to log in to both Android apps simultaneously.

### Isolated Android test environment (0.3.13; introduced in 0.3.12)

The user authorized test-server debugging on 2026-10-19. Build with
`config/test-routing.json` (`LINKX_ENVIRONMENT=test`,
`LINKX_TEST_ORIGIN=https://test.linkx.buzz`):

```powershell
flutter build apk --profile --no-pub --target-platform android-arm64 --dart-define-from-file=config/test-routing.json
.\tool\flutter.ps1 run --device-id=emulator-5554 --dart-define-from-file=config/test-routing.json
```

Run the dependency/analyzer/test checks above first. This profile APK is
debug-signed, not a formal distribution package. The `run` command operates the
chosen emulator and is not part of the read-only or cloud compile checks.

Gradle selects `buzz.linkx.linkx_flutter.test` from the same compiler defines;
the display name remains `linkx`. This is a separate installation with separate
native data and scoped secure storage. It never imports the production session,
route document, route cache or push gateway. The existing production-route
Flutter app and legacy app remain untouched. Test iOS startup is intentionally
blocked until a separate signed test identity is defined; the selected original
iOS bundle/APNs configuration has not been changed.

The existing **test backend** TRTC AppID/key were updated at the user's request.
The key remains server-side; it is not in Dart defines or APKs. The user later
separately authorized complete matching for the three existing test-backend
meeting schedule routes, fixing prefix shadowing of update/cancel. API addresses,
payloads, controllers and schema remain unchanged; production was not modified.
Existing third-party services/storage are not a newly isolated cloud account.
See `MIGRATION.md` for evidence and unresolved production first-send/live-media
acceptance boundaries.

The 0.3.13 meeting/live design pass separates the meeting agenda from history and
administration, unifies invitation choices, adds host entry preparation, and keeps
the native meeting stage mounted while discussion is resized or collapsed. Live
audience viewing retains its existing player and desktop-only hosting boundary.
APIs, server configuration and media providers were not changed in this pass.
Portable layout/interaction tests are not real-stream or physical-device acceptance.

The 0.3.1 design pass covers authentication, navigation, conversations/chat,
contacts, discovery and account sections. Shared fonts, color, controls and
loading/error states are consistent; attachments use a keyboard-aware bottom
sheet. Layout/interaction checks include small screens, large text, draft/reply
preservation and failed-refresh recovery. APK-size work is intentionally deferred.

The 0.3.2 responsiveness pass avoids repeated route-config fetching, merges
refresh event bursts, renders long discovery lists lazily, and preserves loaded
content while refreshing. The local historical `build-preview.ps1` wrapper used
an AOT `profile` preview for phone performance checks; that cross-client wrapper
is not included in this mobile-only publication. Use the direct test-profile
build command above, or `flutter run` with test routing for debug/hot reload.
These packages still use the development identity and are not store releases. Emulator
timings, fixture scrolling and debug-mode frame rates are not phone benchmarks.

Offline on-device interaction measurements (no production config/login):

```powershell
.\tool\flutter.ps1 drive --profile --no-dds --target integration_test/smoothness_test.dart --driver test_driver/integration_test.dart --device-id emulator-5554
```

This temporarily installs the isolated fixture entrypoint. After measurement,
restore the normal test app with `flutter run --profile --device-id emulator-5554
--dart-define-from-file=config/test-routing.json`. Do not distribute the fixture
APK. Reports go to `build/preview/smoothness-profile.json`; they record synthetic
text-list rendering only, not server latency, media decoding or physical-device
acceptance. The production HTTP adapter and session store are not used by it.

Local Android debugging (with the `LINKX_API35` emulator already running):

```powershell
.\tool\flutter.ps1 run --device-id=emulator-5554 --dart-define-from-file=config/test-routing.json
```

Use `r` for hot reload. Use the long `--device-id` spelling with the PowerShell
wrapper (`-d` can be consumed as PowerShell's Debug parameter). Emulator checks
do not replace physical-device calls, push delivery or cross-client acceptance.

Implemented code now includes authentication/session/routing, native OpenIM
chat/media/custom cards/mentions, contacts and group administration, favorites,
profile/discovery/browser, TRTC calls and server-approved CN2 compatibility,
meeting and live pages, group read details/moderation, Android self-hosted
notifications, iOS APNs/PushKit/CallKit, and both providers' screen-capture
authorization/cleanup. Call/meeting media reservations, native foreground
ringtone, audio interruption/hold state and stale invitation handling are covered
by portable tests. **Not production-accepted:** native iOS compilation/signing,
notification delivery, device audio routes and old/new interoperability still
require real devices. See the explicit checklist in `MIGRATION.md`.
Do not distribute this development preview to normal customers as a replacement.

For iOS use Halo Ad Hoc profiles `halo-im-main` and `halo-im-main-screen-share`
for `top.haloim.app`. Debug/sandbox APNs tokens are deliberately not written to
the production APNs slot. Run `flutter pub get`, then
`flutter build ipa --release --target=lib/remote_shell.dart --dart-define-from-file=config/legacy-routing.json`
on a Mac with Xcode and Halo signing. Do not upload APNs `.p8` keys into the
client repository; those stay on the Halo backend.

The default iOS entry point starts the remote H5 shell and selects its HTTPS
entry from `ga.json`. Deploy the matching Flutter Web build before distributing
the IPA so the page can bind APNs and handle CallKit actions. The iOS archive
retains the existing native signing targets and ReplayKit extension.

The iOS project includes the `top.haloim.app.ScreenShare` extension and
`group.top.haloim.app` App Group. Provision both targets with team 9S9BC278HN.
Run CocoaPods dependency resolution on that Mac before archiving; the
ReplayKit SDK version is pinned to the same native Tencent version as the App.
The extension contains no backend tokens or signing secrets, and rejects stale
capture consent after meeting cancellation/revocation.

See `MIGRATION.md` for scope and actual verification status. This repository must not describe a partially migrated client as feature-complete or production-ready.

## Remote Android shell preview

Build the Flutter Web assets from this directory and include the pinned Tencent
RTC browser SDK before packaging the site:

```powershell
flutter build web --no-web-resources-cdn --base-href /
node tool/copy-web-trtc.mjs
npm ci --prefix tool/openim-web
npm run build --prefix tool/openim-web
```

Build the ARM64 shell preview with `./tool/build-shell.ps1`. The script stages
the shared Android sources, the shell entry point, and its own Flutter
dependencies. The APK is written under `build/preview`.

The shell selects a line from `LINKX_REMOTE_CONFIG_URL` and opens that
origin's homepage in WebView. Preview builds use `top.haloim.app.webshell`.
The gateway image serves `app/build/web` at the app origin's homepage.
