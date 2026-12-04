import assert from 'node:assert/strict'
import fs from 'node:fs'
import path from 'node:path'
import { fileURLToPath } from 'node:url'

const root = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..')
const read = (name) => fs.readFileSync(path.join(root, name), 'utf8')
const app = read('App.vue')
const discover = read('pages/discover/index/index.vue')
const client = read('api/client.js')
const profile = read('pages/profile/index/index.vue')

assert.ok((app.match(/checkClientUpdate\(\)/g) || []).length >= 2, 'App startup and foreground resume must check the published client version')
assert.match(client, /front\/api\/client\/version/, 'client update check must use the public release API')
assert.match(client, /version_name:\s*current\.versionName/, 'client update check must send the installed WGT version name')
assert.match(client, /build_number:\s*current\.versionCode/, 'client update check must send the installed native build number')
assert.match(client, /UPDATE_CHECK_INTERVAL_MS/, 'foreground update checks must be throttled')
assert.match(client, /updateCheckPromise/, 'concurrent update checks must share one request')
assert.match(client, /updatePromptVisible/, 'concurrent update checks must not display duplicate dialogs')
assert.match(client, /release\.update_type === 'wgt'/, 'Android WGT releases must use the in-app installer')
const hotUpdate = read('services/android-hot-update.js')
assert.match(hotUpdate, /120000/, 'WGT downloads must have a finite timeout')
assert.match(hotUpdate, /downloadedSize[\s\S]*totalSize/, 'WGT downloads must display byte-based progress')
assert.match(hotUpdate, /plus\.runtime\.install/, 'Android WGT update must install through App-Plus')
assert.match(hotUpdate, /plus\.runtime\.restart/, 'a successful WGT update must restart the app')
const admin = fs.readFileSync(path.join(root, '..', 'admin-web/src/App.vue'), 'utf8')
assert.doesNotMatch(admin, /S3 APK 对象路径|最低支持构建|v-model="modal\.form\.force_update"/, 'client release form must stay on the simplified HTTPS-only model')
for (const flag of ['discover_enabled', 'discover_browser_enabled', 'discover_apps_enabled', 'discover_ads_enabled', 'discover_news_enabled', 'discover_fallback_enabled']) {
  assert.ok(discover.includes(flag), `Discover must consume ${flag}`)
}
assert.doesNotMatch(profile, /在线客服|系统公告/, 'retired profile entries must stay removed')
console.log('Admin console client integration contract: PASS')
