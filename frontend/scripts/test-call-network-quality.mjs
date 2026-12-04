import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import path from 'node:path'
import { fileURLToPath } from 'node:url'

const root = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..')
const store = readFileSync(path.join(root, 'store/call.js'), 'utf8')
const page = readFileSync(path.join(root, 'pages/call/index.vue'), 'utf8')

assert.match(store, /POOR_NETWORK_NOTICE_DELAY_MS\s*=\s*3000/, 'poor network notice must be debounced')
assert.match(store, /VideoPresets\.h540\.resolution/, 'video capture must use the mobile-friendly h540 preset')
assert.match(store, /frameRate:\s*(?:\{\s*ideal:\s*)?24/, 'video capture must use 24 fps')
assert.match(store, /schedulePoorNetworkNotice\(targetRoom, session\)/, 'poor quality must schedule a delayed notice')
assert.match(store, /clearPoorNetworkNoticeTimer\(\)[\s\S]*?ConnectionQuality\.Good/, 'a recovered connection must cancel the pending notice')
assert.match(page, /networkStatus\s*===\s*'poor'[\s\S]*?videoQuality\s*===\s*'low'/, 'the poor-network message must require sustained poor quality')
assert.doesNotMatch(page, /videoQuality\s*===\s*'medium'/, 'good quality must not display a warning')

console.log('Call network quality contract: PASS')
