#!/usr/bin/env bash
# Manual preparation for an authorized external signing provider. No signing,
# provider upload, installation or launch. Default --check is read-only.
set -euo pipefail
mode="${1:---check}"
if [[ "$#" -gt 1 ]]; then
  printf '%s\n' 'Usage: bash tool/qa/build-ios-unsigned-ipa.sh [--check|--build|--help]' >&2
  exit 64
fi
case "$mode" in
  --help)
    printf '%s\n' \
      'Default --check: read-only macOS/Xcode and production-source preflight.' \
      '--build: compile an unsigned iPhone release and package Payload/Runner.app.' \
      'The IPA is NOT installable until an authorized provider re-signs it.' \
      'Provider must sign the app, ScreenShare extension and nested frameworks,' \
      'preserving original Bundle IDs, App Group and production APNs capabilities.' \
      'Does not sign, upload, install, launch or claim runtime acceptance.'
    exit 0 ;;
  --check|--build) ;;
  *) printf '%s\n' 'Unsupported mode; use --check or --build.' >&2; exit 64 ;;
esac
if [[ "$(uname -s)" != Darwin ]]; then
  printf '%s\n' 'BLOCKED: macOS/Xcode required; no build or package action performed.' >&2
  exit 2
fi
qa_script_dir="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)"
qa_client_root="$(cd -- "$qa_script_dir/../.." && pwd -P)"
qa_repo_root="$(git -C "$qa_client_root" rev-parse --show-toplevel)"
qa_repo_root="$(cd -- "$qa_repo_root" && pwd -P)"
for qa_tool in node xcodebuild xcrun flutter pod ditto unzip shasum; do
  if ! command -v "$qa_tool" >/dev/null 2>&1; then
    printf 'BLOCKED: required tool not on PATH: %s\n' "$qa_tool" >&2
    exit 2
  fi
done
qa_origin="$(git -C "$qa_repo_root" remote get-url origin)"
printf '%s' "$qa_origin" | node "$qa_script_dir/checkout-origin.mjs"
unset qa_origin
if [[ "$qa_client_root" != "$qa_repo_root/frontend/flutter" ]]; then
  printf '%s\n' 'BLOCKED: run only from the canonical frontend/flutter checkout.' >&2
  exit 2
fi
cd -- "$qa_client_root"
for qa_file in pubspec.lock ios/Podfile ios/Runner.xcodeproj/project.pbxproj config/legacy-routing.json; do
  if [[ ! -f "$qa_file" ]]; then
    printf 'BLOCKED: missing project file: %s\n' "$qa_file" >&2
    exit 2
  fi
done
node "$qa_script_dir/validate-ios-unsigned-ipa.mjs" --source
xcodebuild -version
xcrun --sdk iphoneos --show-sdk-version
xcrun --find lipo >/dev/null
xcrun --find vtool >/dev/null
pod --version
printf '%s\n' 'Preflight passed. Distribution signing, server reachability and device behavior are NOT verified.'
if [[ "$mode" == --check ]]; then exit 0; fi

# Reject redirected output roots before creating or moving generated artifacts.
for qa_path in build build/ios build/ios/iphoneos build/ios/iphoneos/Runner.app; do
  if [[ -L "$qa_path" || ( -e "$qa_path" && ! -d "$qa_path" ) ]]; then
    printf '%s\n' 'BLOCKED: expected build directories must not be symlinks or files.' >&2
    exit 2
  fi
done
mkdir -p build
qa_run_dir="$(mktemp -d "$qa_client_root/build/ios-unsigned.XXXXXX")"
qa_started_utc="$(date -u '+%Y-%m-%dT%H:%M:%SZ')"
qa_status=failed
qa_sha256=''
qa_ipa_json=null
finish() {
  qa_exit=$?
  if [[ "$qa_exit" -ne 0 ]]; then qa_status=failed; qa_sha256=''; qa_ipa_json=null; fi
  printf '{"scope":"ios-device-unsigned-release-package","startedUtc":"%s","status":"%s","exitCode":%s,"ipaFile":%s,"sha256":"%s","unsigned":true,"notInstallableUntilResigned":true,"runtimeVerified":false,"signedIpa":false,"installed":false,"uploaded":false,"requiredSigning":{"mainBundleId":"top.haloim.app","extensionBundleId":"top.haloim.app.ScreenShare","appGroup":"group.top.haloim.app","apnsEnvironment":"production","providerMustSignNestedComponents":true,"entitlementsVerifiedInSignedPackage":false}}\n' \
    "$qa_started_utc" "$qa_status" "$qa_exit" "$qa_ipa_json" "$qa_sha256" > "$qa_run_dir/result.json"
  printf 'Evidence directory: %s\n' "$qa_run_dir"
}
trap finish EXIT

# Preserve, but never accept, any app from an earlier run. No recursive delete.
qa_device_app="$qa_client_root/build/ios/iphoneos/Runner.app"
if [[ -d "$qa_device_app" ]]; then
  mv -- "$qa_device_app" "$qa_run_dir/prior-device-Runner.app"
fi
flutter pub get --enforce-lockfile 2>&1 | tee "$qa_run_dir/dependencies.log"
flutter build ios --release --no-codesign --no-pub \
  --target=lib/remote_shell.dart \
  --dart-define-from-file=config/legacy-routing.json \
  2>&1 | tee "$qa_run_dir/compile.log"
node "$qa_script_dir/validate-ios-unsigned-ipa.mjs" --app

qa_stage_dir="$qa_run_dir/package"
mkdir -p "$qa_stage_dir/Payload"
ditto "$qa_device_app" "$qa_stage_dir/Payload/Runner.app"
ditto -c -k --keepParent "$qa_stage_dir/Payload" "$qa_run_dir/LINKX-unsigned.incomplete"
unzip -tq "$qa_run_dir/LINKX-unsigned.incomplete"
qa_sha256="$(shasum -a 256 "$qa_run_dir/LINKX-unsigned.incomplete" | awk '{print $1}')"
if [[ ! "$qa_sha256" =~ ^[a-f0-9]{64}$ ]]; then
  printf '%s\n' 'BLOCKED: package SHA-256 calculation failed.' >&2
  exit 2
fi
mv -- "$qa_run_dir/LINKX-unsigned.incomplete" "$qa_run_dir/LINKX-unsigned.ipa"
qa_ipa_json='"LINKX-unsigned.ipa"'
qa_status=packaged_unsigned_not_runtime_tested
printf '%s\n' 'Unsigned iPhone IPA prepared. Provider re-signing and real-device verification remain required.'
