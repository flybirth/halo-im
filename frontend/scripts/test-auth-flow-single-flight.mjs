import assert from 'node:assert/strict'
import { authInProgress, authSource, startAuthFlow } from '../composables/useAuthFlow.js'

let releaseStartup
let startupRuns = 0
let quickLoginRuns = 0

const startup = startAuthFlow('startup', async () => {
  startupRuns += 1
  await new Promise((resolve) => {
    releaseStartup = resolve
  })
  return 'restored'
})
const quickLogin = startAuthFlow('manual', async () => {
  quickLoginRuns += 1
  return 'manual-login'
})

assert.equal(startup.started, true, 'startup login must acquire the auth flow')
assert.equal(quickLogin.started, false, 'quick login must not start during startup login')
assert.strictEqual(quickLogin.promise, startup.promise, 'concurrent callers must observe the active auth task')
assert.equal(authInProgress.value, true, 'login controls must stay disabled while startup login is pending')
assert.equal(authSource.value, 'startup', 'the active login source must remain stable')

await Promise.resolve()
assert.equal(startupRuns, 1, 'startup login must execute exactly once')
assert.equal(quickLoginRuns, 0, 'blocked quick login must never execute its task')
releaseStartup()
assert.equal(await startup.promise, 'restored')
assert.equal(authInProgress.value, false, 'the auth lock must release after success')

const failed = startAuthFlow('manual', async () => {
  throw new Error('expected failure')
})
await assert.rejects(failed.promise, /expected failure/)
assert.equal(authInProgress.value, false, 'the auth lock must release after failure')

const retry = startAuthFlow('manual', async () => 'retry-ok')
assert.equal(retry.started, true, 'a new login must be allowed after failure cleanup')
assert.equal(await retry.promise, 'retry-ok')

console.log('Auth flow single-flight contract: PASS')
