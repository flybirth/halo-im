import assert from 'node:assert/strict'
import { existsSync, readFileSync } from 'node:fs'
import path from 'node:path'
import { fileURLToPath } from 'node:url'

const root = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..')
const pluginRoot = path.join(root, 'uni_modules/Linkx-TRTC/utssdk/app-android')
const config = JSON.parse(readFileSync(path.join(pluginRoot, 'config.json'), 'utf8'))

assert.equal(typeof config.minSdkVersion, 'number', 'minSdkVersion must be a JSON number')
assert.equal(config.minSdkVersion, 21, 'Linkx-TRTC requires Android minSdkVersion 21')
assert.ok(
  config.dependencies?.includes('com.tencent.liteav:LiteAVSDK_TRTC:12.4.0.17372'),
  'Linkx-TRTC Maven dependency is missing',
)

for (const relativePath of ['index.uts', 'session.uts', 'res']) {
  assert.ok(existsSync(path.join(pluginRoot, relativePath)), `${relativePath} is missing`)
}

console.log('Linkx-TRTC Android plugin config: PASS')
