import assert from 'node:assert/strict'
import { execFileSync } from 'node:child_process'
import { mkdirSync, writeFileSync } from 'node:fs'
import { fileURLToPath } from 'node:url'
import path from 'node:path'
import { chromium } from 'playwright-core'

assert.equal(process.env.LINKX_REAL_STAGING_TEST, '1')
const origin = 'https://test.linkx.buzz'
const stoppedOwnedStream = 'live_614733357602ac1a9a1c'
const staleStream = 'live_8737654b3e8ee663e0af'
const directory = fileURLToPath(new URL('../../dist/staging-release-verification/', import.meta.url))
mkdirSync(directory, { recursive: true })
const record = JSON.parse(execFileSync('powershell.exe', ['-NoProfile', '-NonInteractive', '-Command', "$ErrorActionPreference='Stop'; $record=@(Import-Clixml -LiteralPath (Join-Path $env:LOCALAPPDATA 'linkx-tools\\test-accounts-0312\\accounts.clixml')) | Where-Object {$_.Account -eq 'flutter-test-0312-b' -and $_.Created}; if(@($record).Count -ne 1){throw 'Ambiguous test owner'}; @{account=$record.Account;userID=$record.UserId;password=$record.Credential.GetNetworkCredential().Password} | ConvertTo-Json -Compress"], { encoding: 'utf8', windowsHide: true }))
assert.equal(record.account, 'flutter-test-0312-b')
const result = { at: new Date().toISOString(), origin, actualPublicRelease: true, mockedRequests: false, checks: [], api: [], failures: [] }
const check = (name, details = {}) => { const row = { name, ...details }; result.checks.push(row); console.log(JSON.stringify(row)) }
let browser, token = ''
try {
  browser = await chromium.launch({ headless: true, executablePath: 'C:/Program Files/Google/Chrome/Application/chrome.exe' })
  const context = await browser.newContext({ viewport: { width: 1440, height: 1000 }, locale: 'zh-CN', serviceWorkers: 'block' })
  const page = await context.newPage()
  page.setDefaultTimeout(30000)
  page.on('pageerror', error => result.failures.push({ kind: 'pageerror', name: error.name }))
  page.on('response', response => {
    const url = new URL(response.url())
    if (response.status() >= 500 && url.origin === origin) result.failures.push({ kind: 'http', path: url.pathname, status: response.status() })
  })
  await page.goto(`${origin}/#/pages/desktop/index`, { waitUntil: 'domcontentloaded', timeout: 60000 })
  await page.locator('#pc-account').fill(record.account)
  await page.locator('#pc-password').fill(record.password)
  const loggedIn = page.waitForResponse(response => new URL(response.url()).pathname === '/front/api/login' && response.request().method() === 'POST')
  await page.getByRole('button', { name: '登录', exact: true }).click()
  const loginResponse = await loggedIn, login = await loginResponse.json()
  assert.equal(loginResponse.status(), 200); assert.equal(login.code, 0)
  assert.equal(login.data.user_id, record.userID)
  token = login.data.token; record.password = ''
  assert.ok(token)
  await page.locator('.pc-workspace').waitFor({ timeout: 90000 })
  check('real public PC login and exact dedicated account accepted')
  const sdkIdentity = await page.evaluate(async () => {
    const entry = [...document.querySelectorAll('script[type="module"][src]')]
      .map(script => new URL(script.src, location.href))
      .find(url => url.origin === location.origin && url.pathname.startsWith('/assets/index-'))
    if (!entry) return { probeFailure: 'ENTRY_NOT_FOUND' }
    let namespace
    try { namespace = await import(entry.href) }
    catch (error) { return { probeFailure: 'MODULE_IMPORT_FAILED', errorName: error.name } }
    const candidates = [...new Set(Object.values(namespace).filter(value => value
      && typeof value.getLoginStatus === 'function'
      && typeof value.getSelfUserInfo === 'function'
      // The bundled composable namespace also exports the two query wrappers.
      // Select the SDK instance, whose documented API owns login/logout/events.
      && typeof value.login === 'function' && typeof value.logout === 'function'
      && typeof value.on === 'function' && typeof value.off === 'function'))]
    if (candidates.length !== 1) return { probeFailure: 'SDK_EXPORT_COUNT', candidateCount: candidates.length, entry: entry.pathname }
    const sdk = candidates[0]
    const status = await sdk.getLoginStatus()
    const self = await sdk.getSelfUserInfo()
    return { entry: entry.pathname, status: Number(status?.data ?? status),
      statusError: Number(status?.errCode ?? 0), selfError: Number(self?.errCode ?? 0),
      actualOwner: String((self?.data ?? self)?.userID || '') }
  })
  result.sdkProbe = sdkIdentity
  assert.equal(sdkIdentity.probeFailure, undefined, 'SDK evidence probe must resolve the actual release instance')
  assert.equal(sdkIdentity.status, 3)
  assert.equal(sdkIdentity.statusError, 0)
  assert.equal(sdkIdentity.selfError, 0)
  assert.equal(sdkIdentity.actualOwner, record.userID)
  check('installed browser SDK confirms authenticated status and exact actual owner', sdkIdentity)
  const recovered = await page.evaluate(async () => {
    const entry = [...document.querySelectorAll('script[type="module"][src]')]
      .map(script => new URL(script.src, location.href))
      .find(url => url.origin === location.origin && url.pathname.startsWith('/assets/index-'))
    const namespace = await import(entry.href)
    const facades = [...new Set(Object.values(namespace).filter(value => value
      && typeof value.recoverIMConnection === 'function'
      && typeof value.isIMSessionReady === 'function'))]
    if (facades.length !== 1) return { probeFailure: 'FACADE_EXPORT_COUNT', count: facades.length }
    const facade = facades[0], ownerBefore = facade.getLoginUserIDSync(), started = Date.now()
    const success = await facade.recoverIMConnection({ resetSession: true })
    return { success, ownerBefore, ownerAfter: facade.getLoginUserIDSync(),
      ready: facade.isIMSessionReady(), elapsedMs: Date.now() - started }
  })
  result.strictRecovery = recovered
  assert.equal(recovered.probeFailure, undefined)
  assert.equal(recovered.success, true)
  assert.equal(recovered.ownerBefore, record.userID)
  assert.equal(recovered.ownerAfter, record.userID)
  assert.equal(recovered.ready, true)
  check('real SDK clean-session rebuild completes strict server sync without account replacement', recovered)
  const liveList = page.waitForResponse(response => new URL(response.url()).pathname === '/front/api/live/list')
  await page.locator('.pc-sidebar').getByRole('button', { name: '直播', exact: true }).click()
  await page.locator('#pc-live-id').waitFor()
  const listResponse = await liveList, list = await listResponse.json()
  assert.equal(listResponse.status(), 200); assert.equal(list.code, 0); assert.ok(Array.isArray(list.data))
  assert.ok(!list.data.some(row => row.stream_id === staleStream))
  check('live list HTTP 200 and expired kaishi excluded', { staleStreamAbsent: true, count: list.data.length })
  await page.screenshot({ path: path.join(directory, 'desktop-public-signed-in-live.png'), fullPage: true })
  const accessResponse = page.waitForResponse(response => new URL(response.url()).pathname === '/front/api/live/access')
  await page.getByRole('button', { name: '我的直播', exact: true }).click()
  const access = await (await accessResponse).json()
  assert.equal(access.code, 0); assert.equal(access.data.can_start, true)
  assert.equal(access.data.active, null, 'Do not touch an existing user broadcast')
  await page.locator('.desktop-live-studio .title-input input').waitFor()
  check('published PC studio opens with test host permission, no broadcast created')

  const request = async (method, route, data, expectedCode, validate) => {
    const response = await context.request.fetch(`${origin}${route}`, {
      method, headers: { Authorization: `Bearer ${token}` }, maxRedirects: 0,
      ...(method === 'GET' ? { params: data } : { data }),
    })
    const body = await response.json()
    result.api.push({ method, path: route, http: response.status(), code: body.code })
    assert.equal(response.status(), 200, `${route} must return a controlled JSON response`)
    assert.equal(body.code, expectedCode)
    validate?.(body.data)
  }
  await request('GET', '/front/api/live/interaction', { stream_id: stoppedOwnedStream }, 0,
    data => assert.equal(data.status, 'stopped'))
  await request('POST', '/front/api/live/heartbeat', { stream_id: stoppedOwnedStream }, 404)
  await request('POST', '/front/api/live/interaction', { stream_id: stoppedOwnedStream, action: 'request' }, 409)
  await request('POST', '/front/api/live/realtime/authorize', { channel: `live:${stoppedOwnedStream}` }, 0,
    data => assert.equal(data.allowed, false))
  check('all four previously missing live routes return expected business results, not HTTP 500')
  await page.screenshot({ path: path.join(directory, 'desktop-public-studio.png'), fullPage: true })
  assert.equal(result.failures.length, 0)
  result.status = 'PASS'
} catch (error) {
  result.status = 'FAIL'; result.failures.push({ kind: 'assertion', name: error.name })
  process.exitCode = 1
} finally {
  token = ''; record.password = ''
  await browser?.close()
  writeFileSync(path.join(directory, 'staging-public-login.json'), JSON.stringify(result, null, 2))
  console.log(JSON.stringify(result))
}
