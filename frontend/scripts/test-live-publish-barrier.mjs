import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
const { createLivePublishBarrier } = await import(`data:text/javascript;base64,${Buffer.from(readFileSync(new URL('../utils/livePublishBarrier.js', import.meta.url), 'utf8')).toString('base64')}`)
function fixture() {
  const listeners = new Set()
  const publisher = { on: (_, fn) => listeners.add(fn), off: (_, fn) => listeners.delete(fn) }
  const barrier = createLivePublishBarrier(publisher, 'publish')
  return { barrier, listeners, event: value => [...listeners].forEach(fn => fn(value)) }
}
let checks = 0
async function test(name, fn) { await fn(); checks++; console.log(`PASS ${name}`) }
await test('early confirmations are retained, irrelevant media never releases waiting video', async () => {
  const f = fixture(); let finished = false
  f.event({ mediaType: 'audio', state: 'started' })
  const waiting = f.barrier.wait(['audio', 'video']).then(() => { finished = true })
  f.event({ mediaType: 'screen', state: 'started' }); await Promise.resolve()
  assert.equal(finished, false)
  f.event({ mediaType: 'video', state: 'started' }); await waiting
  assert.equal(finished, true); f.barrier.dispose(); assert.equal(f.listeners.size, 0)
})
await test('a later stopped state invalidates an earlier successful confirmation', async () => {
  const f = fixture()
  f.event({ mediaType: 'audio', state: 'started' })
  f.event({ mediaType: 'audio', state: 'stopped', reason: 'timeout' })
  await assert.rejects(f.barrier.wait(['audio'], 5), { name: 'TimeoutError' })
  f.barrier.dispose()
})
await test('fatal publication error fails promptly without exposing raw payload', async () => {
  const f = fixture(); const waiting = f.barrier.wait(['audio'])
  f.event({ mediaType: 'audio', state: 'stopped', reason: 'error', error: { code: 1234, message: 'userSig=secret' } })
  await assert.rejects(waiting, error => error.code === 1234 && !/secret/.test(error.message))
  f.barrier.dispose()
})
await test('dispose rejects outstanding wait, removes listener and is idempotent', async () => {
  const f = fixture(); const waiting = f.barrier.wait(['audio'])
  f.barrier.dispose(); f.barrier.dispose()
  await assert.rejects(waiting, error => error.liveStartCancelled && error.name === 'AbortError')
  await assert.rejects(f.barrier.wait(['audio']), { name: 'AbortError' })
  assert.equal(f.listeners.size, 0)
})
await test('invalid types and parallel waits cannot release the first waiter', async () => {
  const f = fixture()
  await assert.rejects(f.barrier.wait([]), TypeError)
  await assert.rejects(f.barrier.wait(['invalid']), TypeError)
  const waiting = f.barrier.wait(['audio'])
  await assert.rejects(f.barrier.wait(['video']))
  f.event({ mediaType: 'audio', state: 'started' }); await waiting
  f.barrier.dispose()
})
console.log(`Live publish barrier: PASS (${checks} regression groups)`)
