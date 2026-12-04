import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'

const source = readFileSync(new URL('../utils/callPendingDeadline.js', import.meta.url), 'utf8')
const { createCallPendingDeadline, CALL_PENDING_TIMEOUT_MS } = await import(`data:text/javascript;base64,${Buffer.from(source).toString('base64')}`)
let passed = 0
function test(name, run) { run(); passed++; console.log(`PASS ${name}`) }
function fixture(initial = 100) {
  let time = initial
  return { timer: createCallPendingDeadline({ now: () => time }), advance(ms) { time += ms }, set(value) { time = value } }
}
const key = 'owner-a/session-a/room-a'
const pair = (remaining, serverNow = 1900000000000) => ({ status: 'ringing', serverNow, expiresAt: serverNow + remaining })

test('default legacy invitation period is exactly 60000 milliseconds', () => {
  assert.equal(CALL_PENDING_TIMEOUT_MS, 60000)
  const f = fixture(); assert.equal(f.timer.start(key), 60000); f.advance(1234); assert.equal(f.timer.remainingMs(key), 58766)
})
test('server-relative restored deadline does not depend on the client wall-clock epoch', () => {
  for (const clientNow of [0, 100, 9000000000000]) {
    const f = fixture(clientNow); assert.equal(f.timer.start(key, pair(7000)), 7000)
    f.advance(4000); assert.equal(f.timer.remainingMs(key), 3000)
  }
})
test('expired server snapshot expires immediately rather than granting a new local minute', () => {
  const f = fixture(); assert.equal(f.timer.start(key, pair(-2000)), 0)
  f.advance(100); assert.equal(f.timer.update(key, pair(60000)), 0)
})
test('repeated pending status polls and repeated start never extend the same invitation', () => {
  const f = fixture(); f.timer.start(key, pair(20000)); f.advance(5000)
  assert.equal(f.timer.update(key, pair(20000)), 15000)
  assert.equal(f.timer.start(key, pair(60000)), 15000)
  f.advance(14999); assert.equal(f.timer.update(key, {}), 1); f.advance(1); assert.equal(f.timer.remainingMs(key), 0)
})
test('a fresher shorter server window can shorten a legacy or server-derived deadline', () => {
  const f = fixture(); f.timer.start(key); f.advance(10000)
  assert.equal(f.timer.update(key, pair(8000)), 8000)
  f.advance(2000); assert.equal(f.timer.update(key, pair(3000)), 3000)
})
test('later missing or malformed timing cannot reset a previously established deadline', () => {
  const f = fixture(); f.timer.start(key, pair(9000)); f.advance(2000)
  for (const timing of [{}, null, { expiresAt: 30000 }, { serverNow: 100 }, { expiresAt: 'oops', serverNow: 100 }, { expiresAt: Infinity, serverNow: 100 }, { expiresAt: -1, serverNow: 100 }]) assert.equal(f.timer.update(key, timing), 7000)
})
test('old-server missing fields fall back once, not again on every status refresh', () => {
  const f = fixture(); f.timer.start(key, { status: 'calling' }); f.advance(45000)
  assert.equal(f.timer.update(key, { status: 'ringing' }), 15000)
  assert.equal(f.timer.start(key, { status: 'ringing' }), 15000)
  f.advance(15000); assert.equal(f.timer.update(key, { status: 'ringing' }), 0)
})
test('accepted zero deadline disables invitation expiry and stale pending cannot revive it', () => {
  const f = fixture(); f.timer.start(key, pair(10000)); f.advance(1000)
  assert.equal(f.timer.update(key, { status: 'in_call', expiresAt: 0, serverNow: 1900000001000 }), null)
  f.advance(120000)
  assert.equal(f.timer.remainingMs(key), null); assert.equal(f.timer.update(key, pair(60000)), null); assert.equal(f.timer.start(key, pair(60000)), null)
})
test('legacy accepted and explicit terminal states disable the pending timer too', () => {
  for (const status of ['accepted', 'in_call', 'connected', 'idle', 'ended', 'cancelled', 'rejected', 'expired', 'timeout', 'no_reply', 'busy']) {
    const f = fixture(); f.timer.start(key); assert.equal(f.timer.update(key, { status }), null)
    assert.equal(f.timer.update(key, pair(60000)), null)
  }
  for (const timing of [{ accepted: true }, { acceptedAt: 1900000000000 }, { expiresAt: 0, serverNow: 1900000000000 }]) {
    const f = fixture(); assert.equal(f.timer.start(key, timing), null)
  }
})
test('zero without a valid server timing pair is not silently treated as acceptance', () => {
  const f = fixture()
  assert.equal(f.timer.start(key, { expiresAt: 0 }), 60000)
  assert.equal(f.timer.update(key, { accepted: 'false', acceptedAt: 'not-a-time' }), 60000)
})
test('different account/session/room poll cannot replace or stop the selected invitation', () => {
  const f = fixture(); f.timer.start(key, pair(15000))
  const other = 'owner-b/session-b/room-a'
  assert.equal(f.timer.update(other, { status: 'accepted', expiresAt: 0, serverNow: 100 }), null)
  assert.equal(f.timer.remainingMs(key), 15000); assert.equal(f.timer.clear(other), false)
  f.timer.start(other, pair(7000)); assert.equal(f.timer.update(key, pair(2000)), null)
  assert.equal(f.timer.remainingMs(other), 7000); assert.equal(f.timer.remainingMs(key), null)
})
test('clear removes the owned timer and late poll cannot recreate it', () => {
  const f = fixture(); f.timer.start(key); assert.equal(f.timer.clear(key), true)
  assert.equal(f.timer.update(key, pair(30000)), null); assert.equal(f.timer.remainingMs(key), null)
  assert.equal(f.timer.clear(), false); assert.equal(f.timer.start('new-session/new-room'), 60000)
})
test('a backward local clock cannot replenish a timer and elapsed time remains bounded', () => {
  const f = fixture(10000); f.timer.start(key, pair(8000)); f.advance(3000)
  assert.equal(f.timer.remainingMs(key), 5000); f.set(500)
  assert.equal(f.timer.remainingMs(key), 5000); assert.equal(f.timer.update(key, pair(60000)), 5000)
  f.set(18000); assert.equal(f.timer.remainingMs(key), 0)
})
test('fractional monotonic milliseconds round up and never schedule a negative timer', () => {
  const f = fixture(1.25); f.timer.start(key, pair(10)); f.advance(9.75)
  assert.equal(f.timer.remainingMs(key), 1); f.advance(0.25); assert.equal(f.timer.remainingMs(key), 0)
})
test('numeric timestamp strings are supported but units and malformed coercions are not invented', () => {
  const f = fixture(); assert.equal(f.timer.start(key, { expiresAt: '1900000007000', serverNow: '1900000000000' }), 7000)
  const g = fixture(); assert.equal(g.timer.start(key, { expiresAt: {}, serverNow: true }), 60000)
})
test('throwing payload getters or clock failures do not crash callback cleanup', () => {
  const f = fixture(); assert.equal(f.timer.start(key, new Proxy({}, { get() { throw new Error('bad data') } })), 60000)
  f.set(NaN); assert.equal(f.timer.remainingMs(key), 60000)
  const throwing = createCallPendingDeadline({ now() { throw new Error('clock unavailable') } }); assert.equal(throwing.start(key), 60000)
})
test('configuration and keys are validated and frozen server snapshots remain unmodified', () => {
  assert.throws(() => createCallPendingDeadline({ now: 1 }), TypeError)
  for (const timeoutMs of [0, -1, Infinity, NaN, '60000', 2147483648]) assert.throws(() => createCallPendingDeadline({ timeoutMs }), TypeError)
  const f = fixture(); for (const invalid of ['', ' ', null, 1]) assert.throws(() => f.timer.start(invalid), TypeError)
  const timing = Object.freeze(pair(6000)); f.timer.start(key, timing); assert.equal(timing.expiresAt - timing.serverNow, 6000)
})

console.log(`Call pending deadline: ${passed} behavioral groups passed (actual helper source; fake monotonic clock only, no server or real calls).`)
