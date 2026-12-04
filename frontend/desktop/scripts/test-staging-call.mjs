import assert from 'node:assert/strict'
import { stagingCallTransportDelta, runStagingCall } from './staging-call.mjs'

const sample = offset => [{ id: 'real-pc-1', connectionState: 'connected', stats: [
  { id: 'ia', type: 'inbound-rtp', kind: 'audio', bytesReceived: 100 + offset, packetsReceived: 20 + offset, totalAudioEnergy: 1 + offset / 10 },
  { id: 'iv', type: 'inbound-rtp', kind: 'video', bytesReceived: 100 + offset, packetsReceived: 20 + offset, framesDecoded: 2 + offset },
  { id: 'oa', type: 'outbound-rtp', kind: 'audio', bytesSent: 100 + offset, packetsSent: 20 + offset },
  { id: 'ov', type: 'outbound-rtp', kind: 'video', bytesSent: 100 + offset, packetsSent: 20 + offset, framesEncoded: 2 + offset },
] }]
let count = 0
function test(name, run) { run(); count++; console.log(`PASS ${name}`) }
test('stable real stats identities require bidirectional audio/video bytes, packets and video frame increments', () => {
  const result = stagingCallTransportDelta(sample(0), sample(10))
  assert.equal(result.passed, true); assert.equal(result.samples.length, 4)
  assert.equal(result.samples.find(row => row.kind === 'video').frames, 10)
})
test('UI connected and cumulative totals without new packets never count as transport success', () => {
  assert.equal(stagingCallTransportDelta(sample(0), sample(0)).passed, false)
  assert.equal(stagingCallTransportDelta([], sample(10)).passed, false)
})
test('each missing audio/video direction and static video frames fails independently', () => {
  for (let index = 0; index < 4; index++) {
    const after = sample(10); after[0].stats.splice(index, 1)
    assert.equal(stagingCallTransportDelta(sample(0), after).passed, false)
  }
  for (const [index, key] of [[1, 'framesDecoded'], [3, 'framesEncoded']]) {
    const after = sample(10); after[0].stats[index][key] = 2
    assert.equal(stagingCallTransportDelta(sample(0), after).passed, false)
    delete after[0].stats[index][key]
    assert.equal(stagingCallTransportDelta(sample(0), after).passed, false)
  }
})
test('connection replacement, counter reset, nonconnected and remote reports are not new media evidence', () => {
  const replaced = sample(10); replaced[0].id = 'different-pc'
  assert.equal(stagingCallTransportDelta(sample(0), replaced).passed, false)
  const ids = sample(10); ids[0].stats.forEach(row => { row.id += '-new' })
  assert.equal(stagingCallTransportDelta(sample(0), ids).passed, false)
  assert.equal(stagingCallTransportDelta(sample(10), sample(0)).passed, false)
  const disconnected = sample(10); disconnected[0].connectionState = 'disconnected'
  assert.equal(stagingCallTransportDelta(sample(0), disconnected).passed, false)
  const remote = sample(10); remote[0].stats[0].type = 'remote-inbound-rtp'
  assert.equal(stagingCallTransportDelta(sample(0), remote).passed, false)
})
test('NaN or missing packet counts do not pass, while audio energy is not physical-microphone acceptance', () => {
  const after = sample(10); after[0].stats[0].packetsReceived = NaN
  assert.equal(stagingCallTransportDelta(sample(0), after).passed, false)
  const silent = sample(10); delete silent[0].stats[0].totalAudioEnergy
  const result = stagingCallTransportDelta(sample(0), silent)
  assert.equal(result.passed, true); assert.equal(result.samples[0].audioEnergy, null)
})
const prior = process.env.LINKX_REAL_STAGING_TEST
try {
  delete process.env.LINKX_REAL_STAGING_TEST
  await assert.rejects(() => runStagingCall({}), /Explicit staging acceptance opt-in/)
  process.env.LINKX_REAL_STAGING_TEST = '1'
  await assert.rejects(() => runStagingCall({ a: { record: { account: 'customer' } }, b: { record: { account: 'customer-2' } } }), assert.AssertionError)
  count++; console.log('PASS no explicit opt-in or non-test account fails before browser/network access')
} finally { if (prior === undefined) delete process.env.LINKX_REAL_STAGING_TEST; else process.env.LINKX_REAL_STAGING_TEST = prior }
console.log(`Staging-call helper: ${count} offline measurement/scope groups passed; no browser, login, device or network executed.`)
