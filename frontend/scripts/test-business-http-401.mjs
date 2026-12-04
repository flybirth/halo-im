import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import vm from 'node:vm'

let source = readFileSync(new URL('../api/request.js', import.meta.url), 'utf8')
  .replace(/^import .*$/gm, '')
  .replace(/export function /g, 'function ')
  .replace(/export default request\s*$/m, '')

const events = []
const context = {
  config: {
    initializeRuntimeOrigin: () => Promise.resolve(),
    getBusinessUrl: () => 'https://api.test',
  },
  getBusinessToken: () => 'expired-token',
  getIMUserID: () => 'fixture-owner',
  getAuthSessionID: () => 'fixture-session',
  refreshSession: () => {
    const error = new Error('token expired')
    error.authSessionInvalid = true
    return Promise.reject(error)
  },
  logoutSDK: () => {
    events.push('logoutSDK')
    return Promise.resolve()
  },
  exitExpiredSession: (message) => events.push(['exitExpiredSession', message]),
  uni: {
    request: (options) => options.success({
      statusCode: 401,
      data: { code: 401, msg: 'token expired' },
    }),
    showToast: (payload) => events.push(['toast', payload.title]),
    setStorageSync: () => {},
  },
  console: { error: () => {} },
  Error,
  Promise,
  Date,
  Number,
  Array,
  String,
}

vm.createContext(context)
vm.runInContext(`${source}\nthis.requestUnderTest = request`, context)

await assert.rejects(
  context.requestUnderTest({ url: '/front/api/me' }),
  (error) => error.statusCode === 401 && error.message === 'token expired',
)

assert.ok(events.includes('logoutSDK'), 'HTTP 401 must start SDK logout')
assert.ok(
  events.some((event) => Array.isArray(event) && event[0] === 'exitExpiredSession'),
  'HTTP 401 must exit the expired session',
)
assert.ok(
  !events.some((event) => Array.isArray(event) && event[0] === 'toast' && /401/.test(event[1])),
  'HTTP 401 must not be presented as a server exception',
)

console.log('Business HTTP 401 handling: PASS')
