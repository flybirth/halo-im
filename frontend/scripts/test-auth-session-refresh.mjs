import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import vm from 'node:vm'

let source = readFileSync(new URL('../services/auth-session.js', import.meta.url), 'utf8')
  .replace(/import[\s\S]*?from ['"][^'"]+['"]\r?\n/g, '')
  .replace(/export function /g, 'function ')

let requestCount = 0
const savedPayloads = []
const context = {
  config: {
    initializeRuntimeOrigin: () => Promise.resolve(),
    getBusinessUrl: () => 'https://api.test',
  },
  getRefreshToken: () => 'refresh-old',
  getIMUserID: () => 'user-1',
  getAuthSessionID: () => 'session-1',
  getClientDeviceID: () => 'device-1',
  getOpenIMPlatformID: () => 2,
  setAuthSession: () => {},
  setBusinessToken: () => {},
  setIMToken: () => {},
  setIMUserID: () => {},
  setUserID: () => {},
  setUserInfo: () => {},
  uni: {
    request(options) {
      requestCount += 1
      setTimeout(() => options.success({
        statusCode: 200,
        data: {
          code: 0,
          data: {
            token: 'access-new',
            im_token: 'im-new',
            refresh_token: 'refresh-new',
            session_id: 'session-1',
            user_id: 'user-1',
            id: 1,
          },
        },
      }), 5)
    },
  },
  setTimeout,
  Promise,
  Error,
}

context.setAuthSession = (payload) => savedPayloads.push(payload)
vm.createContext(context)
vm.runInContext(`${source}\nthis.refreshSessionUnderTest = refreshSession`, context)

const [first, second, third] = await Promise.all([
  context.refreshSessionUnderTest(),
  context.refreshSessionUnderTest(),
  context.refreshSessionUnderTest(),
])

assert.equal(requestCount, 1, 'parallel refresh calls must issue exactly one HTTP request')
assert.equal(first.refresh_token, 'refresh-new')
assert.equal(second.session_id, first.session_id)
assert.equal(third.token, 'access-new')
assert.equal(savedPayloads.length, 1, 'rotated credentials must be persisted once')
const forceCalls = []
context.uni.request = options => { forceCalls.push(options.data.force_im_token); setTimeout(() => options.success({statusCode:200,data:{code:0,data:{token:'next',user_id:'user-1',refresh_token:'refresh-new',session_id:'session-1'}}}), 1) }
await Promise.all([context.refreshSessionUnderTest(), context.refreshSessionUnderTest({forceIMToken:true})])
assert.deepEqual(forceCalls, [false,true], 'a force-IM-token refresh must upgrade an ordinary refresh after it settles')

console.log('Auth session refresh single-flight test: PASS')
