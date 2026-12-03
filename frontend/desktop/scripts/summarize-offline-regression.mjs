import assert from 'node:assert/strict'
import { createHash } from 'node:crypto'
import { execFileSync } from 'node:child_process'
import { readFileSync, readdirSync, writeFileSync } from 'node:fs'
import path from 'node:path'
import { fileURLToPath } from 'node:url'

const frontend = fileURLToPath(new URL('../../', import.meta.url))
const artifacts = path.join(frontend, 'dist/desktop-verification')
const json = file => JSON.parse(readFileSync(file, 'utf8'))
const latest = mode => {
  const directory = readdirSync(artifacts, { withFileTypes: true }).filter(item => item.isDirectory() && item.name.startsWith(`offline-${mode}-`)).map(item => item.name).sort().at(-1)
  assert.ok(directory, `Missing ${mode} run`)
  const file = path.join(artifacts, directory, 'summary.json')
  const result = json(file)
  assert.ok(result.finishedAt && result.counts.executed === result.counts.total, `Incomplete ${mode}`)
  return { evidence: path.relative(frontend, file).replaceAll('\\', '/'), ...result }
}
const runs = Object.fromEntries(['whitebox', 'build', 'browser'].map(mode => [mode, latest(mode)]))
const retained = [
  { script: 'scripts/test-apns-push-contract.mjs', classification: 'legacy-uni-native-release-contract', explanation: 'Requires uni manifest versionCode 121; current unchanged manifest is 107. Not the Flutter app manifest and not a desktop browser APNs build. Version was not bumped just to pass; later assertions in this script are not accepted after its early failure.' },
  { script: 'scripts/verify-frozen-boundaries.mjs', classification: 'release-review-required', explanation: 'Frozen full-file hash differs starting at api/auth.js. That file is unchanged locally; HEAD email-verification implementation also differs after LF normalization. Baseline was not rewritten. Shared auth is relevant to desktop, so this remains a release-review gap.' },
  { script: 'scripts/verify-release-boundary-changes.mjs', classification: 'release-review-required', explanation: 'Current auth hash differs from previously reviewed hash. Do not substitute a successful build for renewed boundary review.' },
  { script: 'scripts/verify-mobile-h5-touch-layout.mjs', classification: 'legacy-mobile-h5-and-frozen-contract', explanation: '33 assertions fail: six frozen Vue scripts, obsolete class names/exact dimensions and obsolete chat geometry. Independently confirmed old-H5 32px chat actions, 40px card retry actions and two contact actions were fixed to 44px and covered by a new focused test. The obsolete/frozen aggregate remains unmodified and failing pending review; do not accept the whole old mobile UI as verified. New desktop and Flutter use separate layouts.' },
]
assert.deepEqual(runs.whitebox.results.filter(item => item.status === 'FAIL').map(item => item.script).sort(), retained.map(item => item.script).sort(), 'Unexpected failures need a fresh review')
assert.equal(runs.build.counts.failed, 0)
assert.equal(runs.browser.counts.failed, 0)
const sha = value => createHash('sha256').update(value).digest('hex')
const auth = readFileSync(path.join(frontend, 'api/auth.js'), 'utf8')
const git = args => execFileSync('git', args, { cwd: frontend, encoding: 'utf8', windowsHide: true }).trim()
const releaseManifest = json(path.join(frontend, 'dist/staging-release-verification/staging-dist-manifest.json'))
const report = {
  generatedAt: new Date().toISOString(), status: 'OFFLINE_PC_VERIFIED_WITH_RETAINED_RELEASE_GAPS', releaseReady: false,
  scope: 'Canonical frontend source tests, isolated synthetic browser fixtures, fresh H5 build and offline release-origin/privacy checks. No real backend acceptance in this report.',
  repository: { head: git(['rev-parse', 'HEAD']), origin: git(['remote', 'get-url', 'origin']) },
  counts: Object.fromEntries(Object.entries(runs).map(([mode, run]) => [mode, run.counts])),
  evidence: Object.fromEntries(Object.entries(runs).map(([mode, run]) => [mode, run.evidence])),
  retainedFailures: retained,
  hashEvidence: { file: 'api/auth.js', workingTreeHasDiff: git(['diff', '--name-only', '--', 'api/auth.js']) !== '', raw: sha(auth), normalizedLF: sha(auth.replaceAll('\r\n', '\n')), head: sha(execFileSync('git', ['show', 'HEAD:frontend/api/auth.js'], { cwd: frontend })), lastCommit: git(['log', '-1', '--format=%h %s', '--', 'api/auth.js']) },
  fixes: ['Captured-conversation/account preflight tests and actual fallback execution', 'Restored incoming/outgoing ringtone behavior with CallKit ownership cases', 'Native Android/iOS timing forwarding and H5 rejection', 'Native numeric meeting input sanitization and adaptive iOS tile contract', 'Conversation clear minSeq contract with retained cache/render clearing assertions', '44px group-member removal, portrait/landscape contact confirmation, legacy H5 chat actions and card retries', 'First attachment failure classification with only numeric code; malicious SDK token/URL/file metadata cannot enter the added diagnostic'],
  browserCoverage: ['built desktop login and native controls', 'contacts', 'meetings', 'messages', 'voice UI', 'account lifecycle', 'media controls with fixture transports', 'content', 'call layout', 'actual Uni live studio/watch at 1440/1024, idle/live/error, title v-model and no horizontal overflow'],
  accountHandshakeReview: { evidence: 'dist/desktop-verification/auth-handshake-independent-review.json', actualSdkCases: 'dist/desktop-verification/actual-sdk-wrapper-handshake-regression.json', scope: 'Actual installed SDK with inert transport; normal delayed handshake, logout during handshake, real 8s deadline and late success; not real test-server login.' },
  browserRerunLimitations: 'dist/desktop-verification/offline-browser-rerun-scope.json',
  artifact: { directory: 'dist/build/h5', manifest: 'dist/staging-release-verification/staging-dist-manifest.json', files: releaseManifest.manifest.length, entry: releaseManifest.entry, entryScript: releaseManifest.entryScript, configEvidence: releaseManifest.configEvidence },
  exclusions: ['real test account login or business writes', 'cloud credentials', 'real camera/microphone/streaming/cohost', 'Android OEM and iOS real-device behavior', 'deployment and public hashes for this new artifact', 'formal reviewed-boundary release approval'],
}
const destination = path.join(artifacts, 'offline-full-regression-summary.json')
writeFileSync(destination, JSON.stringify(report, null, 2))
console.log(JSON.stringify({ evidence: destination, status: report.status, counts: report.counts, artifact: report.artifact }, null, 2))
