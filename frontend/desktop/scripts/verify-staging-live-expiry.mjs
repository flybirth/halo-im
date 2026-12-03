import assert from 'node:assert/strict'
import { execFileSync } from 'node:child_process'
import { mkdirSync, writeFileSync } from 'node:fs'
import { fileURLToPath } from 'node:url'
import path from 'node:path'
import { performance } from 'node:perf_hooks'
import { assertOwnedRoom, safeCloudEvidence, safeFailure } from './staging-live-expiry-contract.mjs'

// An actual-clock, actual-cloud acceptance test. Creates one dedicated test
// account's starting room through its normal API, then makes NO live HTTP calls
// for six minutes. Read-only SSH evidence precedes all API cleanup/list calls.
assert.equal(process.env.LINKX_REAL_STAGING_TEST, '1')
const origin = 'https://test.linkx.buzz'
const run = new Date().toISOString().replace(/[:.]/g, '-')
const title = `LINKX EXPIRY QA ${run}`
const directory = fileURLToPath(new URL('../../dist/staging-release-verification/', import.meta.url))
mkdirSync(directory, { recursive: true })
const evidence = path.join(directory, `independent-expiry-${run}.json`)
const report = { run, title, origin, realClock: true, realCloud: true, realMysql: true,
  directDatabaseWrites: false, heartbeatBackdating: false, pageVisitsDuringWait: false,
  testsStartingWithoutPublisher: true, status: 'RUNNING', events: [] }
const emit = (event, values = {}) => { const row = { at: new Date().toISOString(), event, ...values }; report.events.push(row); writeFileSync(evidence, JSON.stringify(report, null, 2)); console.log(JSON.stringify(row)) }
let local = {}, token = '', stream = '', stage = 'local-test-identity', apiContext = null
async function api(route, body) {
  assert.ok(['/front/api/login', '/front/api/live/access', '/front/api/live/start', '/front/api/live/stop'].includes(route)
    || route === `/front/api/live/status?stream_id=${stream}`)
  apiContext = { route: route.split('?')[0], httpStatus: null, businessCode: null }
  const response = await fetch(origin + route, { method: body === undefined ? 'GET' : 'POST', redirect: 'error', signal: AbortSignal.timeout(20000), headers: { 'Content-Type': 'application/json', ...(token ? { Authorization: `Bearer ${token}` } : {}) }, ...(body === undefined ? {} : { body: JSON.stringify(body) }) })
  apiContext.httpStatus = response.status
  assert.equal(response.status, 200)
  const value = await response.json()
  apiContext.businessCode = Number.isSafeInteger(value.code) ? value.code : null
  assert.equal(value.code, 0)
  apiContext = null
  return value.data
}
function readOnlyEvidence() {
  assert.match(stream, /^live_[a-f0-9]{20}$/)
  const raw = execFileSync('ssh.exe', ['-i', local.sshKey, '-o', 'BatchMode=yes', '-o', 'StrictHostKeyChecking=yes', 'nongchang-test', `sudo docker exec imstack-php-backend-1 php tests/verify_live_cloud_status.php --stream-id=${stream}`], { encoding: 'utf8', windowsHide: true, timeout: 25000, stdio: ['ignore', 'pipe', 'pipe'] })
  return safeCloudEvidence(JSON.parse(raw), stream)
}
try {
  // Keep acquisition inside the sanitized error boundary; child-process error
  // stdout/stderr and credential-bearing JSON must never reach a raw stack dump.
  local = JSON.parse(execFileSync('powershell.exe', ['-NoProfile', '-NonInteractive', '-Command', "$ErrorActionPreference='Stop'; $a=@(Import-Clixml -LiteralPath (Join-Path $env:LOCALAPPDATA 'linkx-tools\\test-accounts-0312\\accounts.clixml')) | Where-Object {$_.Account -eq 'flutter-test-0312-b' -and $_.Created}; $k=@(Get-ChildItem -LiteralPath (Join-Path $env:LOCALAPPDATA 'linkx-tools') -Directory -Filter 'ssh-test-*' | ForEach-Object { Get-Item -LiteralPath (Join-Path $_.FullName 'test.pem') -ErrorAction SilentlyContinue }); if(@($a).Count -ne 1 -or $k.Count -ne 1){throw 'Ambiguous test identity'}; @{account=$a.Account;userID=$a.UserId;password=$a.Credential.GetNetworkCredential().Password;sshKey=$k[0].FullName}|ConvertTo-Json -Compress"], { encoding: 'utf8', windowsHide: true, stdio: ['ignore', 'pipe', 'pipe'] }))
  assert.equal(local.account, 'flutter-test-0312-b')
  assert.ok(typeof local.userID === 'string' && local.userID.length > 0)
  stage = 'login'
  const login = await api('/front/api/login', { account: local.account, password: local.password, platform_id: 5 })
  assert.equal(login.user_id, local.userID)
  assert.ok(typeof login.token === 'string' && login.token.length > 0)
  token = login.token; local.password = ''
  stage = 'verify-dedicated-account-idle'
  const access = await api('/front/api/live/access'); assert.equal(access.can_start, true); assert.equal(access.active, null)
  stage = 'create-owned-starting-room'
  const created = await api('/front/api/live/start', { title })
  stream = assertOwnedRoom(created, { title, userID: local.userID }); report.streamId = stream
  assert.equal(created.status, 'starting')
  emit('owned-starting-room-created', { streamId: stream })
  const before = readOnlyEvidence(); assert.equal(before.record.status, 'starting')
  emit('before-wait-readonly', before)
  stage = 'six-minute-no-http-wait'
  const started = performance.now()
  for (let tick = 0; tick < 12; tick++) {
    await new Promise(resolve => setTimeout(resolve, 30000))
    emit('no-http-wait', { elapsedSeconds: Math.round((performance.now() - started) / 1000) })
  }
  assert.ok(performance.now() - started >= 360000)
  stage = 'independent-worker-readonly-result'
  const after = readOnlyEvidence(); emit('after-wait-readonly-before-any-api', after)
  assert.equal(after.record.status, 'stopped', 'Independent worker must stop an abandoned starting room')
  assert.ok(after.record.stopped_at); assert.equal(after.record.host_last_seen_at, before.record.host_last_seen_at)
  assert.equal(after.verified_inactive, true)
  const final = await api('/front/api/live/access'); assert.equal(final.active, null)
  report.status = 'PASS'; report.apiCleanupNeeded = false
} catch (error) {
  report.status = 'FAIL'; report.failure = safeFailure(error, stage, apiContext)
  process.exitCode = 1
} finally {
  if (stream && token && report.status !== 'PASS') {
    try {
      const access = await api('/front/api/live/access')
      if (access.active) {
        assertOwnedRoom(access.active, { stream, title, userID: local.userID })
        const stopped = await api('/front/api/live/stop', { stream_id: stream })
        assertOwnedRoom(stopped, { stream, title, userID: local.userID }); assert.equal(stopped.status, 'stopped')
      } else {
        const terminal = await api(`/front/api/live/status?stream_id=${stream}`)
        assertOwnedRoom(terminal, { stream, title, userID: local.userID }); assert.equal(terminal.status, 'stopped')
      }
      report.cleanup = 'exact-owned-room-stopped-or-already-terminal'
    } catch (error) { report.cleanup = 'unconfirmed'; report.cleanupFailure = safeFailure(error, 'cleanup-owned-room', apiContext) }
  }
  token = ''; local.password = ''; emit('finished', { status: report.status, evidence })
}
