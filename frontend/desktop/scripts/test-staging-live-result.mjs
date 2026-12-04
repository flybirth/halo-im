import assert from 'node:assert/strict'
import { recordLiveApiFailure } from './staging-live-result.mjs'

const result = { failures: [] }
assert.equal(recordLiveApiFailure(result, {
  client: 'host', path: '/front/api/live/ready', http: 200, code: 0,
}, 'host-publish'), false)
assert.equal(recordLiveApiFailure(result, {
  client: 'host', path: '/front/api/live/heartbeat', http: 500,
  body: 'private response', token: 'not for evidence',
}, 'host-publish'), true)
assert.equal(recordLiveApiFailure(result, {
  client: 'host', path: '/front/api/live/heartbeat', http: 500,
}, 'host-publish'), false, 'Repeated polling failure must not inflate evidence')
assert.equal(recordLiveApiFailure(result, {
  client: 'cohost', path: '/front/api/live/interaction?token=secret', http: 200, code: 403,
}, 'guest-request'), true)
assert.equal(recordLiveApiFailure(result, {
  client: 'host', path: '/unrelated', http: 500,
}, 'host-publish'), false)
assert.deepEqual(result.failures, [
  { type: 'live-api', client: 'host', path: '/front/api/live/heartbeat', http: 500, code: null, stage: 'host-publish' },
  { type: 'live-api', client: 'cohost', path: '/front/api/live/interaction', http: 200, code: 403, stage: 'guest-request' },
])
assert.ok(!JSON.stringify(result).includes('secret'))
console.log('PASS staging live acceptance records HTTP/business failures without secrets or poll duplicates')
