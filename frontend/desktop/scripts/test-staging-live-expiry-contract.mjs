import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import test from 'node:test'
import { assertOwnedRoom, safeCloudEvidence, safeFailure } from './staging-live-expiry-contract.mjs'

const stream = 'live_' + 'a'.repeat(20)
const owner = { stream, title: 'LINKX EXPIRY QA synthetic', userID: 'synthetic-host' }
const room = () => ({ stream_id: stream, title: owner.title, creator_id: owner.userID, status: 'starting' })
const evidence = () => ({ read_only: true, mutation_performed: false, verified_inactive: true,
  record: { stream_id: stream, status: 'stopped', host_last_seen_at: '2026-10-20 08:00:00', started_at: null, stopped_at: '2026-10-20 08:04:00' },
  cloud: { state: 'inactive', request_id: '00000000-0000-0000-0000-000000000000' } })

test('cleanup identity requires exact stream, title AND dedicated creator', () => {
  assert.equal(assertOwnedRoom(room(), owner), stream)
  for (const change of [{ stream_id: 'live_' + 'b'.repeat(20) }, { title: 'another room' }, { creator_id: 'other-host' }, { stream_id: '../unsafe' }]) {
    assert.throws(() => assertOwnedRoom({ ...room(), ...change }, owner))
  }
})
test('new room still requires exact generated title and verified creator', () => {
  assert.equal(assertOwnedRoom(room(), { title: owner.title, userID: owner.userID }), stream)
  assert.throws(() => assertOwnedRoom(room(), { title: 'different', userID: owner.userID }))
})
test('cloud evidence only copies reviewed fields', () => {
  const raw = evidence()
  raw.token = 'synthetic-token'; raw.record.creator_phone = 'synthetic-phone'
  raw.cloud.signed_url = 'synthetic-signed-url'; raw.cloud.reason = 'synthetic-private-exception'
  const safe = safeCloudEvidence(raw, stream)
  for (const secret of ['synthetic-token', 'synthetic-phone', 'synthetic-signed-url', 'synthetic-private-exception']) {
    assert.ok(!JSON.stringify(safe).includes(secret))
  }
  assert.equal(safe.cloud.request_id, raw.cloud.request_id)
})
test('cloud evidence rejects mutation, wrong stream and contradictory inactivity', () => {
  for (const mutate of [raw => raw.mutation_performed = true, raw => raw.read_only = false,
    raw => raw.record.stream_id = 'live_' + 'b'.repeat(20), raw => raw.cloud.state = 'active',
    raw => raw.record.stopped_at = 'synthetic-private-data']) {
    const raw = evidence(); mutate(raw); assert.throws(() => safeCloudEvidence(raw, stream))
  }
})
test('failure details never copy exception messages, stdout, stderr or actual values', () => {
  const error = Object.assign(new Error('synthetic-private-message'), { stdout: 'secret-json', stderr: 'secret-key', actual: 'private-token' })
  assert.deepEqual(safeFailure(error, 'login', { route: '/front/api/login', httpStatus: 401, businessCode: 401 }),
    { stage: 'login', errorName: 'Error', api: { route: '/front/api/login', httpStatus: 401, businessCode: 401 } })
  assert.equal(safeFailure({ name: 'private-secret' }, 'test').errorName, 'Error')
})
test('source contract: six-minute wait contains no HTTP/SSH invocation', () => {
  const source = readFileSync(new URL('./verify-staging-live-expiry.mjs', import.meta.url), 'utf8')
  const wait = source.slice(source.indexOf("stage = 'six-minute-no-http-wait'"), source.indexOf("stage = 'independent-worker-readonly-result'"))
  assert.match(wait, /tick < 12/); assert.match(wait, /setTimeout\(resolve, 30000\)/)
  assert.match(wait, /performance\.now\(\) - started >= 360000/)
  for (const call of ['api(', 'fetch(', 'readOnlyEvidence(', 'execFileSync(']) assert.ok(!wait.includes(call))
  assert.ok(source.indexOf("emit('after-wait-readonly-before-any-api'") < source.indexOf('const final = await api'))
})
test('source contract: PHP probe only selects record and queries state; never expires', () => {
  const source = readFileSync(new URL('../../../backend/tests/verify_live_cloud_status.php', import.meta.url), 'utf8')
  assert.match(source, /->where\('stream_id', \$streamId\)/)
  assert.match(source, /->queryStreamState\(\$streamId\)/)
  for (const forbidden of ['LiveExpiryService', 'expireStale', 'touchHost', '->update(', '->delete(', '->run(']) assert.ok(!source.includes(forbidden))
})
test('source contract: credential acquisition is inside sanitized catch boundary', () => {
  const source = readFileSync(new URL('./verify-staging-live-expiry.mjs', import.meta.url), 'utf8')
  assert.ok(source.indexOf('try {\n  // Keep acquisition') < source.indexOf("local = JSON.parse(execFileSync('powershell.exe'"))
  assert.match(source, /platform_id: 5/)
  assert.match(source, /report\.failure = safeFailure\(error, stage, apiContext\)/)
})
