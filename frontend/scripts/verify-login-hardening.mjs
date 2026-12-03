import assert from 'node:assert/strict'
import { existsSync, readFileSync } from 'node:fs'

const source = readFileSync(new URL('../pages/login/index.vue', import.meta.url), 'utf8')
const appSource = readFileSync(new URL('../App.vue', import.meta.url), 'utf8')
const authFlowSource = readFileSync(new URL('../composables/useAuthFlow.js', import.meta.url), 'utf8')
const appAuthenticationSource = readFileSync(new URL('../services/app-authentication.js', import.meta.url), 'utf8')
const sdkSource = readFileSync(new URL('../composables/useIMSDK.js', import.meta.url), 'utf8')
const listenerSource = readFileSync(new URL('../composables/useIMListener.js', import.meta.url), 'utf8')
const html = readFileSync(new URL('../index.html', import.meta.url), 'utf8')
const sharedStyles = readFileSync(new URL('../styles/linkx.css', import.meta.url), 'utf8')

assert.ok(source.includes("const form = reactive({ account: '', password: '' })"), 'normal login form must remain empty by default')
assert.ok(source.includes('v-model="form.account"'), 'account input binding is missing')
assert.ok(source.includes('v-model="form.password"'), 'password input binding is missing')
assert.ok(source.includes('@click="handleLogin"'), 'normal login action is missing')
assert.doesNotMatch(source, /quickAccounts|quickAccountPassword|handleQuickLogin|quick-login|im_(?:alice|bob|carol|david)_0806/, 'production login must not expose bundled default accounts or credentials')
assert.ok(source.includes("if (!form.account.trim())"), 'account validation is missing')
assert.ok(source.includes('if (!form.password)'), 'password validation is missing')
assert.ok(source.includes('loading.value = true'), 'login loading guard is missing')
assert.ok(source.includes('loading.value = false'), 'login loading cleanup is missing')
assert.match(source, /loginDisabled\s*=\s*computed\(\(\)\s*=>\s*loading\.value\s*\|\|\s*authInProgress\.value\)/, 'login controls must observe the shared startup auth state')
assert.match(source, /startAuthFlow\('manual'/, 'manual login must acquire the shared auth flow')
assert.match(appSource, /startAuthFlow\('startup',\s*restoreStoredSession\)/, 'stored-session login must acquire the auth flow before async startup work')
assert.match(appSource, /if\s*\(!isLoggedIn\(\)\s*\|\|\s*authInProgress\.value\)\s*return/, 'app resume recovery must not race startup login')
assert.match(authFlowSource, /if\s*\(activeAuthPromise\)/, 'the auth flow must reject duplicate task starts')
assert.match(sdkSource, /if\s*\(_loginPromise\)[\s\S]*?_loginIdentity\s*===\s*identity/, 'SDK login must reuse an in-flight login for the same account')
assert.doesNotMatch(source, /getLoginStatus\(\)\s*!==\s*1/, 'manual login must not log out an SDK session that is still signing in')
assert.ok(
  /await login\(\{[\s\S]*?account:\s*form\.account\.trim\(\)[\s\S]*?password:\s*form\.password[\s\S]*?platform_id:\s*getOpenIMPlatformID\(\)/.test(source),
  'business login request contract changed',
)
assert.ok(source.includes("import { getOpenIMPlatformID }"), 'login must resolve the active OpenIM platform')
assert.match(source, /completeAppAuthentication\(data\)/, 'shared App authentication path is missing')
assert.match(appAuthenticationSource, /loginSDK\(data\.user_id,\s*data\.im_token,\s*\{\s*waitForSync:\s*false\s*\}\)/, 'login must enter the inbox after OpenIM authentication without waiting for message sync')
assert.doesNotMatch(source, /loadAppConfig|ensureAndroidKeepAlive|syncPushClient/, 'non-critical config, permission, and push work must not block login')
assert.match(appAuthenticationSource, /uni\.switchTab\([\s\S]*?startPostAuthBootstrap/, 'post-login data must start in the background after inbox navigation')
assert.doesNotMatch(appAuthenticationSource, /setTimeout\([\s\S]{0,120}uni\.switchTab/, 'login must not retain a fixed navigation delay')
const connectSuccessHandler = listenerSource.match(/(?:onOwned|IMSDK\.on)\(Events\.OnConnectSuccess,[\s\S]*?(?:onOwned|IMSDK\.on)\(Events\.OnConnectFailed,/)?.[0] || ''
const syncFinishHandler = listenerSource.match(/(?:onOwned|IMSDK\.on)\(Events\.OnSyncServerFinish,[\s\S]*?(?:onOwned|IMSDK\.on)\(Events\.OnSyncServerFailed,/)?.[0] || ''
assert.doesNotMatch(connectSuccessHandler, /notifySyncComplete\s*\(/, 'socket connection must not finish the initial conversation sync wait')
assert.match(syncFinishHandler, /await Promise\.allSettled\(\[[\s\S]*?getConversationList\s*\([\s\S]*?notifySyncComplete\s*\(/, 'server sync must refresh conversations before releasing the pending login')
assert.match(syncFinishHandler, /getConversationList\s*\([\s\S]*?userStore\.isSyncing\s*=\s*false[\s\S]*?notifySyncComplete\s*\(/, 'inbox loading must end only after synchronized conversations are visible')
assert.match(syncFinishHandler, /getUnReadCount\s*\(/, 'late sync completion must refresh unread state')
assert.match(sdkSource, /notifySyncComplete\(\)[\s\S]*?return true[\s\S]*?return false/, 'sync completion notifier must report whether a login waiter was released')
assert.ok(source.includes('LINKX'), 'LINKX login branding is missing')
assert.match(html, /rel="icon"[^>]+linkx-app-icon\.png/, 'LINKX IM browser icon is missing')
assert.ok(existsSync(new URL('../static/images/linkx-app-icon.png', import.meta.url)), 'LINKX IM browser icon asset is missing')
assert.doesNotMatch(sharedStyles, /#app\s+\.input-item\s*,/, 'layout-only input wrapper must not receive the global input border')
assert.match(source, /\.input-label\s*\{[^}]*border-bottom:\s*2px solid #2563eb/, 'login field labels must expose the reference-design brand underline')
assert.match(source, /\.input-item\s*\{[^}]*border:\s*0/, 'login fields must not render a redundant outer frame')

console.log('Production login hardening contract: PASS')
