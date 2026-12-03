import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import path from 'node:path'
import { fileURLToPath } from 'node:url'

const root = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..')
const settings = readFileSync(path.join(root, 'pages/profile/settings/index.vue'), 'utf8')

assert.match(settings, /class="app-version">版本 \{\{ appVersionName \}\}/, 'settings must show the current app version')
assert.match(settings, /@click="handleVersionTap"/, 'the version label must be tappable')
assert.match(settings, /VERSION_TAP_COUNT = 5/, 'the API origin must stay hidden until five consecutive version taps')
assert.match(settings, /VERSION_TAP_WINDOW_MS = 1500/, 'consecutive taps must share a short window')
assert.match(settings, /now - lastVersionTapAt > VERSION_TAP_WINDOW_MS[\s\S]*?versionTapCount = 0/, 'slow taps must restart the five-tap sequence')
assert.match(settings, /if \(showApiOrigin\.value\) return/, 'already revealed origin must not keep counting')
assert.match(settings, /function currentApiOrigin[\s\S]*?getBusinessUrl/, 'the revealed origin must be the current business API domain')
assert.match(settings, /function revealApiOrigin[\s\S]*?initializeRuntimeOrigin[\s\S]*?currentApiOrigin/, 'five consecutive taps must reveal the live API origin')
assert.match(settings, /v-if="showApiOrigin" class="app-api-origin"/, 'the API origin must appear under the version after unlock')

console.log('Settings version origin contract: PASS')
