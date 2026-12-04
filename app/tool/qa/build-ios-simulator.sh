#!/usr/bin/env bash
# Compile-only gate for an authorized Mac/CI checkout. No upload, signing,
# device installation, simulator launch or live account interaction.
# Default --check is read-only. --build resolves locked Dart dependencies and
# compiles the real Runner plus its extension without a distribution identity.
# The first CocoaPods resolution is NOT locked until a verified Podfile.lock
# exists. Keep its generated lockfile as evidence; do not claim reproducibility.
set -euo pipefail

mode="${1:---check}"
if [[ "$#" -gt 1 ]]; then
  printf '%s\n' 'Usage: bash tool/qa/build-ios-simulator.sh [--check|--build|--help]' >&2
  exit 64
fi
case "$mode" in
  --help)
    printf '%s\n' \
      'Default: --check (read-only toolchain preflight).' \
      '--build: resolve locked Dart dependencies and compile the iOS simulator App.' \
      'Requires an authorized macOS checkout with Xcode, Flutter and CocoaPods.' \
      'Does NOT accept licenses, sign an IPA, upload, install or launch an App.' \
      'The current iOS test-routing startup guard remains in place.' \
      'A successful build is compile evidence, NOT login, APNs or device acceptance.'
    exit 0
    ;;
  --check|--build) ;;
  *) printf '%s\n' 'Unsupported mode; use --check or --build.' >&2; exit 64 ;;
esac

if [[ "$(uname -s)" != Darwin ]]; then
  printf '%s\n' 'BLOCKED: macOS/Xcode required; no build or device action performed.' >&2
  exit 2
fi

qa_script_dir="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)"
qa_client_root="$(cd -- "$qa_script_dir/../.." && pwd -P)"
qa_repo_root="$(git -C "$qa_client_root" rev-parse --show-toplevel)"
qa_repo_root="$(cd -- "$qa_repo_root" && pwd -P)"
if ! command -v node >/dev/null 2>&1; then
  printf '%s\n' 'BLOCKED: Node.js is required for credential-safe repository verification.' >&2
  exit 2
fi
qa_origin="$(git -C "$qa_repo_root" remote get-url origin)"
# CI clone URLs may carry transport credentials and omit .git. Validate the
# exact host/owner/repository, not a small set of literal URL spellings.
# Never print origin or pass it as an argument (it may contain an access token).
printf '%s' "$qa_origin" | node "$qa_script_dir/checkout-origin.mjs"
unset qa_origin
if [[ "$qa_client_root" != "$qa_repo_root/frontend/flutter" ]]; then
  printf '%s\n' 'BLOCKED: run only from the canonical frontend/flutter checkout.' >&2
  exit 2
fi
for qa_required_tool in xcodebuild xcrun flutter pod; do
  if ! command -v "$qa_required_tool" >/dev/null 2>&1; then
    printf 'BLOCKED: required tool not on PATH: %s\n' "$qa_required_tool" >&2
    exit 2
  fi
done
cd -- "$qa_client_root"
for qa_required_file in pubspec.lock ios/Podfile ios/Runner.xcodeproj/project.pbxproj config/test-routing.json; do
  if [[ ! -f "$qa_required_file" ]]; then
    printf 'BLOCKED: missing project file: %s\n' "$qa_required_file" >&2
    exit 2
  fi
done
xcodebuild -version
xcrun --sdk iphonesimulator --show-sdk-version
pod --version
printf '%s\n' 'PREFLIGHT ONLY: toolchain found; no native compilation or runtime acceptance claimed.'
if [[ "$mode" == --check ]]; then exit 0; fi

mkdir -p build
qa_run_dir="$(mktemp -d "$qa_client_root/build/qa-ios-simulator.XXXXXX")"
qa_started_utc="$(date -u '+%Y-%m-%dT%H:%M:%SZ')"
# A failed build remains a failed run with its evidence; never report stale .app
# output left by a previous build as a successful result.
qa_status=failed
qa_exit=1
finish() {
  qa_exit=$?
  if [[ "$qa_exit" -ne 0 ]]; then qa_status=failed; fi
  printf '{"scope":"ios-simulator-compile-only","startedUtc":"%s","status":"%s","exitCode":%s,"runtimeVerified":false,"installed":false,"signedIpa":false,"uploaded":false,"testRoutingStartupBlocked":true}\n' \
    "$qa_started_utc" "$qa_status" "$qa_exit" > "$qa_run_dir/result.json"
  printf 'Evidence directory: %s\n' "$qa_run_dir"
}
trap finish EXIT
flutter pub get --enforce-lockfile 2>&1 | tee "$qa_run_dir/dependencies.log"
flutter build ios --simulator --debug --no-codesign --no-pub \
  --dart-define-from-file=config/test-routing.json \
  2>&1 | tee "$qa_run_dir/compile.log"
if [[ ! -d build/ios/iphonesimulator/Runner.app ]]; then
  printf '%s\n' 'Build command succeeded but expected Runner.app is missing.' >&2
  exit 1
fi
qa_status=compiled_not_runtime_tested
qa_exit=0
printf '%s\n' 'Compiled only. Do not install this as an iPhone IPA or declare iOS test login/APNs accepted.'
