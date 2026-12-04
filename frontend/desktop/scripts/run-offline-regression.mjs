import assert from 'node:assert/strict'
import { spawn } from 'node:child_process'
import { mkdirSync, readdirSync, writeFileSync, existsSync, readFileSync } from 'node:fs'
import path from 'node:path'
import { fileURLToPath } from 'node:url'

// Reviewed local-only suite collector. Deliberately excludes real staging,
// credentials, device interaction, deployments and business-account helpers.
const frontend = fileURLToPath(new URL('../../', import.meta.url))
const mode = process.argv[2] || 'whitebox'
assert.ok(['whitebox', 'build', 'browser'].includes(mode), 'Choose whitebox/build/browser')
const stamp = new Date().toISOString().replace(/[:.]/g, '-')
const artifacts = path.join(frontend, 'dist/desktop-verification', `offline-${mode}-${stamp}`)
mkdirSync(artifacts, { recursive: true })
const env = { ...process.env, LINKX_REAL_STAGING_TEST: '', LINKX_STAGING_PHASE: '' }
const chrome = 'C:/Program Files/Google/Chrome/Application/chrome.exe'
if (mode === 'browser') {
  assert.ok(existsSync(chrome), 'Expected explicitly selected local Chrome')
  env.LINKX_BROWSER_EXECUTABLE = chrome
  env.LINKX_BROWSER_MODULE = path.join(frontend, 'node_modules/playwright-core/index.mjs')
}
const testScripts = ['scripts', 'desktop/scripts'].flatMap(dir => readdirSync(path.join(frontend, dir))
  .filter(name => /^test-.*\.(?:mjs|cjs)$/.test(name)).map(name => `${dir}/${name}`))
const sourceVerifiers = readdirSync(path.join(frontend, 'scripts'))
  .filter(name => /^verify-.*\.mjs$/.test(name) && !['verify-desktop-browser.mjs', 'verify-dist-privacy.mjs', 'verify-herbal-foundation.mjs'].includes(name))
  .map(name => `scripts/${name}`)
const browserScripts = ['scripts/verify-desktop-browser.mjs', ...[
  'contacts', 'meetings', 'messages', 'voice', 'account', 'media', 'content', 'call-layout',
].map(name => `desktop/scripts/verify-${name}-browser.mjs`)]
if (env.LINKX_LAYOUT_ORIGIN) browserScripts.push('desktop/scripts/verify-live-layout-browser.mjs')
const selected = mode === 'whitebox' ? [...testScripts, ...sourceVerifiers].sort()
  : mode === 'build' ? ['scripts/build-h5.mjs', 'scripts/copy-static.mjs', 'scripts/verify-dist-privacy.mjs'] : browserScripts
for (const relative of selected) {
  assert.ok(existsSync(path.join(frontend, relative)), `Missing reviewed script ${relative}`)
  assert.ok(!/\/verify-staging|\/staging-|_prod|credentials/i.test(relative), 'Real staging and credential helpers prohibited')
}
const packageScripts = JSON.parse(readFileSync(path.join(frontend, 'package.json'), 'utf8')).scripts
const report = {
  startedAt: new Date().toISOString(), mode,
  scope: mode === 'whitebox' ? 'Local source/contract/behavior tests; synthetic identities and transports only'
    : mode === 'browser' ? 'Isolated offline browser fixtures; real components where stated by each script; NOT real backend/media/account acceptance'
      : 'Fresh canonical H5 build and distribution privacy scan; NOT end-to-end acceptance',
  prohibited: ['credential reads', 'real account login or writes', 'real camera/microphone', 'deployment', 'commit/push'],
  selectedScripts: selected, packageScriptNames: Object.keys(packageScripts), results: [],
  exclusions: ['verify-herbal-foundation.mjs is an alias of verify-linkx-foundation.mjs',
    'all verify-staging* and staging-* scripts require a separate real-test scope',
    ...(!env.LINKX_LAYOUT_ORIGIN && mode === 'browser' ? ['live layout needs an explicitly selected canonical loopback dev server'] : [])],
}
const evidencePath = path.join(artifacts, 'summary.json')
const save = () => writeFileSync(evidencePath, JSON.stringify(report, null, 2))
save()
async function run(relative, index) {
  const started = Date.now()
  const child = spawn(process.execPath, [relative], { cwd: frontend, env, windowsHide: true, shell: false })
  let output = '', timedOut = false
  const append = chunk => { output += chunk.toString() }
  child.stdout.on('data', append); child.stderr.on('data', append)
  const deadline = setTimeout(() => { timedOut = true; child.kill() }, mode === 'build' ? 300000 : 150000)
  const code = await new Promise(resolve => {
    child.on('error', error => { output += `\nRunner error: ${error.message}`; resolve(-1) })
    child.on('close', value => resolve(value))
  })
  clearTimeout(deadline)
  const logName = `${String(index + 1).padStart(3, '0')}-${path.basename(relative, '.mjs')}.log`
  writeFileSync(path.join(artifacts, logName), output)
  const result = { script: relative, status: code === 0 && !timedOut ? 'PASS' : 'FAIL', exitCode: code,
    timedOut, durationMs: Date.now() - started, log: logName }
  report.results.push(result); save()
  console.log(`${result.status} ${relative} (${result.durationMs} ms)`)
}
let cursor = 0
async function worker() {
  while (cursor < selected.length) {
    const index = cursor++
    await run(selected[index], index)
    if (mode === 'build' && report.results.at(-1).status !== 'PASS') break
  }
}
const ticker = setInterval(() => console.log(`Progress ${report.results.length}/${selected.length} ${mode}`), 20000)
try { await Promise.all(Array.from({ length: mode === 'whitebox' ? 4 : mode === 'browser' ? 2 : 1 }, worker)) }
finally { clearInterval(ticker) }
report.finishedAt = new Date().toISOString()
report.counts = { total: selected.length, executed: report.results.length,
  passed: report.results.filter(row => row.status === 'PASS').length,
  failed: report.results.filter(row => row.status === 'FAIL').length }
save()
console.log(JSON.stringify({ evidence: evidencePath, ...report.counts }))
process.exitCode = report.counts.failed || report.counts.executed !== report.counts.total ? 1 : 0
