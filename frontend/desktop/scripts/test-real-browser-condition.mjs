import assert from 'node:assert/strict'
import { setTimeout as delay } from 'node:timers/promises'
import { waitForRealBrowserCondition } from './wait-real-browser-condition.mjs'

let calls = 0
await waitForRealBrowserCondition({
  evaluate: async (predicate, arg) => { calls++; return predicate(arg) },
}, async arg => { await delay(1); return arg === 'synthetic' && calls >= 3 }, 'synthetic', { timeout: 500, polling: 1 })
assert.equal(calls, 3, 'An unresolved or false Promise must never satisfy the condition')
for (const value of [false, {}, 'true']) {
  await assert.rejects(waitForRealBrowserCondition({ evaluate: async () => value },
    () => false, null, { timeout: 10, polling: 1 }), /timed out/)
}
await assert.rejects(waitForRealBrowserCondition({ evaluate: () => new Promise(() => {}) },
  () => true, null, { timeout: 10 }), /timed out/)
await assert.rejects(waitForRealBrowserCondition({ evaluate: async () => { throw Error('synthetic failure') } },
  () => true), /synthetic failure/)
await assert.rejects(waitForRealBrowserCondition({ evaluate: async () => true },
  () => true, null, { timeout: 0 }), /Invalid/)
console.log('PASS real-browser async condition: 7 checks, inert fixtures only')
