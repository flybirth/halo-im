import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'

const raw = readFileSync(new URL('../config/index.js', import.meta.url), 'utf8')
function load({ dev, browserOrigin = '', serverOrigin = '', native = false }) {
  const source = native ? raw.replace(/\/\/ #ifdef H5[\s\S]*?\/\/ #endif/g, '') : raw
  const code = source.replace(/import\s*\{[\s\S]*?\}\s*from\s*'\.\/runtime-origin\.js'\s*/, '')
    .replaceAll('import.meta.env.DEV', String(dev))
    .replaceAll('import.meta.env.VITE_SERVER_ORIGIN', JSON.stringify(serverOrigin))
    .replaceAll('import.meta.env.VITE_APP_REMOTE_CONFIG_URL', "''")
    .replaceAll('export const ', 'const ').replaceAll('export function ', 'function ')
    .replace('export default config', 'return { config, applyRuntimeOrigin }')
  const location = browserOrigin ? new URL(browserOrigin) : null
  return new Function('window', 'IM_RUNTIME_HOSTS', code)(location ? { location } : undefined, new Set())
}
const local = 'http://127.0.0.1:5173'
const development = load({ dev: true, browserOrigin: local, serverOrigin: 'https://test.linkx.buzz' })
assert.equal(development.config.getBusinessUrl(), local)
assert.equal(development.config.getApiUrl(), local)
assert.equal(development.config.getWsUrl(), 'wss://test.linkx.buzz/ws')
development.applyRuntimeOrigin('https://other.example')
assert.equal(development.config.getBusinessUrl(), local)
assert.equal(development.config.getApiUrl(), local)
assert.equal(development.config.getWsUrl(), 'wss://other.example/ws')
const production = load({ dev: false, browserOrigin: 'https://web.example', serverOrigin: 'https://unused.example' })
assert.equal(production.config.getBusinessUrl(), 'https://web.example')
assert.equal(production.config.getApiUrl(), 'https://web.example')
assert.equal(production.config.getWsUrl(), 'wss://web.example/ws')
const noWebOrigin = load({ dev: false })
assert.equal(noWebOrigin.config.getBusinessUrl(), '')
assert.equal(noWebOrigin.config.getApiUrl(), '')
const nativeDevelopment = load({ dev: true, native: true, serverOrigin: 'https://test.linkx.buzz' })
assert.equal(nativeDevelopment.config.getBusinessUrl(), 'https://test.linkx.buzz')
assert.equal(nativeDevelopment.config.getApiUrl(), 'https://test.linkx.buzz')
nativeDevelopment.applyRuntimeOrigin('https://new.example')
assert.equal(nativeDevelopment.config.getBusinessUrl(), 'https://new.example')
console.log('PASS development REST uses absolute local proxy origin; WS retains configured target; production/native unchanged')
const viteSource = readFileSync(new URL('../vite.config.js', import.meta.url), 'utf8')
for (const directory of ['**/flutter/build/**', '**/flutter/.dart_tool/**', '**/flutter/android/.gradle/**']) {
  assert.ok(viteSource.includes(`'${directory}'`), `Vite must ignore generated native lock/cache directory ${directory}`)
}
assert.match(viteSource, /watch:\s*\{\s*ignored:/)
console.log('PASS Vite excludes Flutter generated build/test/native caches from dev watching')
