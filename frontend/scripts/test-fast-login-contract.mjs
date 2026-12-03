import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'

const read = (relative) => readFileSync(new URL(`../${relative}`, import.meta.url), 'utf8')
const login = read('pages/login/index.vue')
const register = read('pages/login/register.vue')
const app = read('App.vue')
const listener = read('composables/useIMListener.js')
const bootstrap = read('services/post-auth-bootstrap.js')
const appAuthentication = read('services/app-authentication.js')
const inbox = read('pages/conversation/list/index.vue')
const backendUser = read('../backend/app/controller/UserController.php')
const openImService = read('../backend/app/service/OpenImService.php')
const openImConfig = read('../backend/OpenImSdk/src/Core/Config.php')
const openImUtils = read('../backend/OpenImSdk/src/Core/Utils.php')

for (const [name, source] of [['login', login], ['registration', register]]) {
  assert.match(source, /completeAppAuthentication\(data\)/, `${name} must use the shared authentication completion flow`)
  assert.doesNotMatch(source, /await\s+(?:loadAppConfig|syncPushClient|ensureAndroidKeepAlive)/, `${name} must not await config, push, or notification permission`)
  assert.doesNotMatch(source, /setTimeout\([\s\S]{0,160}uni\.switchTab/, `${name} must not delay inbox navigation`)
}
assert.match(appAuthentication, /loginSDK\(data\.user_id,\s*data\.im_token,\s*\{\s*waitForSync:\s*false\s*\}\)/, 'shared authentication must wait only for OpenIM authentication')
assert.match(appAuthentication, /uni\.switchTab\([\s\S]*?success:[\s\S]*?startPostAuthBootstrap/, 'shared authentication must start non-critical work after inbox navigation')

assert.match(app, /restoreStoredSession[\s\S]*?loginSDK\(userId,\s*imToken,\s*\{\s*waitForSync:\s*false\s*\}\)[\s\S]*?uni\.switchTab/, 'stored sessions must enter the inbox without waiting for message sync')
for (const requiredTask of [
  /userStore\.getSelfInfo\(\)/,
  /contactStore\.initContactData\(\)/,
  /conversationStore\.getConversationList\(\)/,
  /conversationStore\.getUnReadCount\(\)/,
  /syncPushClient\(/,
]) {
  assert.match(bootstrap, requiredTask, `post-auth bootstrap is missing ${requiredTask}`)
}
assert.match(bootstrap, /Promise\.allSettled\(tasks\)/, 'post-auth work must run independently and tolerate partial failure')
assert.doesNotMatch(bootstrap, /isSyncing\s*=/, 'background bootstrap must not release OpenIM initial-sync loading state')
assert.match(appAuthentication, /isSyncing\s*=\s*true[\s\S]*?loginSDK\(/, 'authentication must hold the empty inbox skeleton until initial OpenIM sync finishes')
assert.match(inbox, /onShow[\s\S]*?ensureAndroidKeepAlive\(\{\s*requestPermission:\s*true\s*\}\)/, 'Android notification permission must be requested from the inbox')

assert.match(openImService, /userTokenCacheKey[\s\S]*?'im_token:'\s*\.\s*\$userId\s*\.\s*':'\s*\.\s*\$platformId/, 'OpenIM tokens must be cached per user and platform')
assert.match(openImService, /getUserToken\([^)]*bool\s+\$forceRefresh\s*=\s*false/, 'expired OpenIM sessions must be able to bypass the token cache')
assert.match(listener, /refreshSession\(\{\s*forceIMToken:\s*true\s*\}\)/, 'OpenIM token expiry must bypass the per-platform cache')
assert.doesNotMatch(backendUser, /Cache::set\('im_token:'\s*\.\s*\$user->user_id/, 'controllers must not restore the legacy cross-platform token cache')
assert.match(openImConfig, /getConnectTimeout[\s\S]*?getTimeout/, 'OpenIM HTTP timeout configuration is missing')
assert.match(openImUtils, /RequestOptions::CONNECT_TIMEOUT[\s\S]*?RequestOptions::TIMEOUT/, 'OpenIM HTTP requests must set connect and total timeouts')

console.log('Fast login critical-path contract: PASS')
