import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import path from 'node:path'
import { fileURLToPath } from 'node:url'

const root = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..')
const listener = readFileSync(path.join(root, 'composables/useIMListener.js'), 'utf8')
const request = readFileSync(path.join(root, 'api/request.js'), 'utf8')
const exit = readFileSync(path.join(root, 'utils/sessionExit.js'), 'utf8')
const app = readFileSync(path.join(root, 'App.vue'), 'utf8')

assert.match(listener, /OnKickedOffline[\s\S]*?exitExpiredSession\(/, 'kicked-offline events must use the shared session exit')
assert.match(listener, /recoverExpiredToken[\s\S]*?authSessionInvalid[\s\S]*?exitExpiredSession\(/, 'expired IM tokens must exit only after the durable refresh session is explicitly rejected')
assert.match(listener, /OnUserTokenExpired[\s\S]*?recoverExpiredToken\(\)/, 'expired IM tokens must attempt durable session recovery')
assert.match(listener, /OnUserTokenInvalid[\s\S]*?recoverExpiredToken\(\)/, 'invalid IM tokens must attempt durable session recovery')
assert.match(request, /data\.code === 401[\s\S]*?void logoutSDK\(\)[\s\S]*?exitExpiredSession\(/, 'an explicitly invalid business session must not wait for SDK logout')
assert.match(request, /catch \(refreshError\)[\s\S]*?!refreshError\?\.authSessionInvalid[\s\S]*?reject\(refreshError/, 'transient refresh failures must preserve local credentials')
assert.match(exit, /uni\.hideLoading\(\)[\s\S]*?clearClientStorage\(\)[\s\S]*?resetUserState\(\)[\s\S]*?uni\.reLaunch\(/, 'confirmed expiry must close loading, clear state, then navigate to login')
assert.match(exit, /exitInProgress/, 'concurrent expiry signals must be idempotent')
assert.match(app, /Auto login failed:[\s\S]*?authSessionInvalid[\s\S]*?exitExpiredSession\(/, 'startup recovery must exit only for an explicitly invalid durable session')
assert.match(app, /startupRetryTimer[\s\S]*?startup-retry/, 'transient startup failures must retain credentials and retry')

console.log('Expired session exit contract: PASS')
