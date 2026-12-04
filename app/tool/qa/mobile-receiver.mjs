import { createHash } from 'node:crypto'
import { execFileSync } from 'node:child_process'
import { readFileSync, statSync, mkdirSync, writeFileSync } from 'node:fs'
import path from 'node:path'
import { fileURLToPath, pathToFileURL } from 'node:url'

export const origins = Object.freeze({
  local: 'http://127.0.0.1:5173',
  staging: 'https://test.linkx.buzz',
  storage: 'https://linki-1467009550.cos.ap-guangzhou.myqcloud.com',
})
export const accounts = Object.freeze({
  sender: { account: 'flutter-test-0312-a', userID: 'user_ec09888ce1786563' },
  receiver: { account: 'flutter-test-0312-b', userID: 'user_e3ad4446be1a8eec' },
})
const expectedConversation = `si_${[accounts.sender.userID, accounts.receiver.userID].sort().join('_')}`
const digest = bytes => createHash('sha256').update(bytes).digest('hex')
const ensure = (condition, code) => { if (!condition) throw new Error(code) }

export function validateManifest(value, { verifyLocalFiles = true } = {}) {
  ensure(value && typeof value === 'object' && !Array.isArray(value), 'INVALID_MANIFEST')
  ensure(/^20261020-\d{13}$/.test(value.run), 'INVALID_RUN')
  ensure(value.text === `LINKX-QA-${value.run}`, 'INVALID_TEXT_MARKER')
  ensure(Array.isArray(value.files) && [0, 2].includes(value.files.length), 'INVALID_FILE_COUNT')
  const files = value.files.map(file => {
    ensure(file && [1024, 262144, 1048576, 10485760].includes(file.bytes), 'INVALID_FILE_SIZE')
    ensure(file.name === `${value.text}-${file.bytes}.bin`, 'INVALID_FILE_NAME')
    ensure(/^[a-f0-9]{64}$/.test(file.sha256), 'INVALID_FILE_HASH')
    ensure(typeof file.path === 'string' && path.isAbsolute(file.path), 'INVALID_FIXTURE_PATH')
    if (verifyLocalFiles) {
      const stat = statSync(file.path)
      ensure(stat.isFile() && stat.size === file.bytes, 'FIXTURE_SIZE_MISMATCH')
      ensure(digest(readFileSync(file.path)) === file.sha256, 'FIXTURE_HASH_MISMATCH')
    }
    return { name: file.name, bytes: file.bytes, sha256: file.sha256, path: file.path }
  })
  ensure(new Set(files.map(file => file.bytes)).size === files.length, 'DUPLICATE_FILE_SIZE')
  return { run: value.run, text: value.text, files }
}

export function allowedHost(value) {
  try {
    const url = new URL(value)
    return !url.username && !url.password && Object.values(origins).includes(url.origin)
  } catch { return false }
}

export function allowedDownload(value) {
  if (!allowedHost(value)) return false
  const url = new URL(value)
  return url.origin === origins.storage || /^\/(?:object|uploads)\//.test(url.pathname)
}

export function allowedSocket(value) {
  try {
    const url = new URL(value)
    if (url.username || url.password) return false
    return (url.origin === 'ws://127.0.0.1:5173' && ['/', '/realtime/ws'].includes(url.pathname)) ||
      (url.origin === 'wss://test.linkx.buzz' && ['/ws', '/realtime/ws'].includes(url.pathname))
  } catch { return false }
}

export function allowedClientFrame(urlString, bytes) {
  if (!allowedSocket(urlString)) return false
  const url = new URL(urlString)
  // Local Vite HMR is not an IM transport and carries no account message.
  if (url.origin === 'ws://127.0.0.1:5173' && url.pathname === '/') return true
  let value
  try { value = JSON.parse(typeof bytes === 'string' ? bytes : Buffer.from(bytes).toString('utf8')) } catch { return false }
  if (value?.type === 'ping') return true
  if (url.pathname === '/realtime/ws') return ['auth', 'subscribe', 'unsubscribe', 'resync'].includes(value?.type)
  // Pinned @openim/client-sdk 3.8.3 ReqIdentifier: 1003/1004 are sends.
  // Only history/sync/read-status/background/presence requests are forwarded.
  return [1001, 1002, 1005, 1006, 2004, 2005].includes(value?.reqIdentifier) && value.sendID === accounts.receiver.userID
}

export function allowedHttp({ url: raw, method, body }) {
  // Browser-owned workers and data images do not contact a remote host.
  if (method === 'GET' && (raw.startsWith('data:') || raw.startsWith(`blob:${origins.local}/`))) return true
  if (!allowedHost(raw)) return false
  const url = new URL(raw)
  if (url.origin === origins.storage) return ['GET', 'HEAD', 'OPTIONS'].includes(method)
  if (method === 'OPTIONS') return true
  const route = url.pathname
  if (route.startsWith('/front/api/')) {
    if (method === 'GET') return ['/front/api/app_config', '/front/api/user/profile', '/front/api/call/status', '/front/api/media/avatar'].includes(route)
    if (method === 'POST' && route === '/front/api/login') return body?.account === accounts.receiver.account
    return method === 'POST' && route === '/front/api/auth/refresh'
  }
  if (/^\/(?:auth|user|group|friend|conversation|msg|third|manager|jssdk|object)(\/|$)/.test(route)) {
    if (['GET', 'HEAD'].includes(method)) return /^\/(?:object|uploads)\//.test(route)
    if (method !== 'POST') return false
    if (route === '/msg/mark_conversation_as_read') return body?.userID === accounts.receiver.userID && body?.conversationID === expectedConversation
    if (route === '/auth/parse_token') return true
    if (route === '/user/subscribe_users_status') return true
    return /^\/(?:user|group|friend|conversation|msg|jssdk)\/(?:get_[a-zA-Z_]+|search_[a-zA-Z_]+|is_friend)$/.test(route)
  }
  return ['GET', 'HEAD'].includes(method)
}

async function identity(page) {
  return page.evaluate(async () => {
    const storage = await import('/utils/storage.js')
    const sdk = await import('/composables/useIMSDK.js')
    const config = (await import('/config/index.js')).default
    return { business: storage.getIMUserID(), session: storage.getAuthSessionID(), sdk: sdk.getLoginUserIDSync(), ready: sdk.isIMSessionReady(), api: config.getApiUrl(), businessOrigin: config.getBusinessUrl(), ws: config.getWsUrl() }
  })
}

async function inspectMessages(page, manifest) {
  return page.evaluate(({ text, names }) => {
    let state
    for (let instance = document.querySelector('.desktop-messages')?.__vueParentComponent; instance; instance = instance.parent) {
      if (instance.setupState?.session) { state = instance.setupState.state; break }
    }
    if (!state?.conversation) return { selected: false }
    const rows = (state.messages || []).filter(row =>
      (Number(row.contentType) === 101 && row.textElem?.content === text) ||
      (Number(row.contentType) === 105 && names.includes(row.fileElem?.fileName)))
    // Return only this synthetic run's rows, never unrelated message bodies.
    return { selected: true, userID: state.conversation.userID, type: Number(state.conversation.conversationType), conversationID: state.conversation.conversationID,
      rows: rows.map(row => ({ id: row.clientMsgID, type: Number(row.contentType), sendID: row.sendID, recvID: row.recvID, groupID: row.groupID || '', platformID: row.senderPlatformID, name: row.fileElem?.fileName, bytes: row.fileElem?.fileSize })) }
  }, { text: manifest.text, names: manifest.files.map(file => file.name) })
}

async function main() {
  ensure(process.env.LINKX_REAL_STAGING_TEST === '1', 'STAGING_OPT_IN_REQUIRED')
  const manifestPath = process.env.LINKX_MOBILE_QA_MANIFEST
  ensure(manifestPath && path.isAbsolute(manifestPath) && statSync(manifestPath).size <= 16384, 'MANIFEST_PATH_REQUIRED')
  const manifest = validateManifest(JSON.parse(readFileSync(manifestPath, 'utf8')))
  const textOnly = process.env.LINKX_MOBILE_QA_TEXT_ONLY === '1'
  const filesOnly = process.env.LINKX_MOBILE_QA_FILES_ONLY === '1'
  ensure(!(textOnly && filesOnly), 'CONFLICTING_OBSERVATION_MODES')
  if (!textOnly) ensure(manifest.files.length === 2, 'TWO_FIXTURES_REQUIRED')
  const timeout = Number(process.env.LINKX_MOBILE_QA_TIMEOUT_MS || 600000)
  ensure(Number.isSafeInteger(timeout) && timeout >= 10000 && timeout <= 600000, 'INVALID_OBSERVATION_DEADLINE')
  const client = fileURLToPath(new URL('../../', import.meta.url))
  const evidenceDirectory = path.join(client, 'build', 'qa-20261020')
  mkdirSync(evidenceDirectory, { recursive: true })
  const filename = `mobile-receiver-${manifest.run}-${textOnly ? 'text' : filesOnly ? 'files-only' : 'files'}-${Date.now()}.json`
  const result = { run: manifest.run, scope: textOnly ? 'text-only' : filesOnly ? 'two-files-preserve-mobile-draft' : 'text-and-two-files', environment: origins.staging, realTransport: true, syntheticContent: true,
    writes: { loginBOnly: 0, messageSends: 0, deletions: 0 }, checks: [], errors: [], blocked: [], httpErrors: [], received: [], passed: false }
  const save = () => writeFileSync(path.join(evidenceDirectory, filename), `${JSON.stringify(result, null, 2)}\n`)
  const report = (name, details = {}) => { result.checks.push({ name, ...details }); save(); console.log(JSON.stringify({ pass: name, ...details })) }
  let browser, context, password = '', stage = 'preflight'
  let safetyFailure = false
  try {
    // Verify the actual Vite-served environment BEFORE releasing a credential.
    const response = await fetch(`${origins.local}/config/index.js`, { redirect: 'error', signal: AbortSignal.timeout(10000) })
    ensure(response.status === 200, 'LOCAL_VITE_UNAVAILABLE')
    const code = await response.text()
    const injected = code.match(/import\.meta\.env\s*=\s*(\{[^;\n]*\})/)
    ensure(injected, 'VITE_ENVIRONMENT_NOT_IDENTIFIED')
    const env = JSON.parse(injected[1])
    ensure(env.DEV === true && env.VITE_SERVER_ORIGIN === origins.staging, 'VITE_TEST_ORIGIN_MISMATCH')
    report('Vite development proxy declares exact test origin')
    const supplied = JSON.parse(execFileSync('powershell.exe', ['-NoProfile', '-NonInteractive', '-Command', "$ErrorActionPreference='Stop'; $rows=@(Import-Clixml -LiteralPath (Join-Path $env:LOCALAPPDATA 'linkx-tools\\test-accounts-0312\\accounts.clixml')); @($rows | Where-Object { $_.Account -eq 'flutter-test-0312-b' -and $_.Created } | ForEach-Object { @{account=$_.Account;userID=$_.UserId;password=$_.Credential.GetNetworkCredential().Password} }) | ConvertTo-Json -Compress"], { encoding: 'utf8', windowsHide: true }))
    const rows = Array.isArray(supplied) ? supplied : [supplied]
    ensure(Array.isArray(rows) && rows.length === 1 && rows[0].account === accounts.receiver.account && rows[0].userID === accounts.receiver.userID, 'DEDICATED_RECEIVER_MISMATCH')
    password = rows[0].password; rows[0].password = ''
    ensure(typeof password === 'string' && password.length > 0, 'MISSING_TEST_PASSWORD')
    const { chromium } = await import(pathToFileURL(process.env.LINKX_BROWSER_MODULE).href)
    browser = await chromium.launch({ headless: true, executablePath: process.env.LINKX_BROWSER_EXECUTABLE })
    context = await browser.newContext({ viewport: { width: 1440, height: 1000 }, locale: 'zh-CN', serviceWorkers: 'block' })
    const block = (kind, url, method) => {
      const parsed = new URL(url)
      result.blocked.push({ kind, host: parsed.hostname, path: ['http:', 'https:', 'ws:', 'wss:'].includes(parsed.protocol) ? parsed.pathname.slice(0, 256) : '[non-network-resource]', method })
      // Unrelated legacy optional script is blocked, never fetched or mocked.
      if (!(parsed.hostname === 'cn-shanghai-aliyun-cloudauth.oss-cn-shanghai.aliyuncs.com' && parsed.pathname === '/web_sdk_js/jsvm_all.js')) safetyFailure = true
      save()
    }
    await context.route('**/*', route => {
      const request = route.request(), url = request.url(), method = request.method()
      let body
      try { body = request.postDataJSON() } catch { body = null }
      if (!allowedHttp({ url, method, body })) { block('http', url, method); return route.abort('blockedbyclient') }
      if (new URL(url).pathname === '/front/api/login') {
        result.writes.loginBOnly++
        if (result.writes.loginBOnly !== 1) { safetyFailure = true; return route.abort('blockedbyclient') }
      }
      return route.continue()
    })
    // Pass through real server frames unchanged. Block any outbound IM send or
    // signal before transport; this does not synthesize login, messages or ACKs.
    await context.routeWebSocket('**/*', socket => {
      if (!allowedSocket(socket.url())) { block('websocket', socket.url()); return socket.close({ code: 1008, reason: 'Endpoint outside test scope' }) }
      const server = socket.connectToServer()
      socket.onMessage(frame => {
        if (!allowedClientFrame(socket.url(), frame)) {
          block('outbound-websocket-operation', socket.url())
          socket.close({ code: 1008, reason: 'Receiver does not send messages' })
          return
        }
        server.send(frame)
      })
      server.onMessage(frame => socket.send(frame))
    })
    const page = await context.newPage()
    page.setDefaultTimeout(15000)
    page.on('pageerror', error => { result.errors.push({ stage, category: 'browser-runtime', name: /^[A-Za-z]{1,40}$/.test(error.name) ? error.name : 'Error' }); save() })
    page.on('response', response => {
      if (response.status() >= 400) { result.httpErrors.push({ path: new URL(response.url()).pathname, status: response.status() }); save() }
    })
    stage = 'login'
    await page.goto(`${origins.local}/#/pages/desktop/index`, { waitUntil: 'domcontentloaded', timeout: 60000 })
    const before = await identity(page)
    ensure(!before.business && !before.sdk, 'BROWSER_CONTEXT_NOT_EMPTY')
    ensure(before.api === origins.local && before.businessOrigin === origins.local && before.ws === 'wss://test.linkx.buzz/ws', 'RUNTIME_ORIGIN_MISMATCH')
    await page.locator('#pc-account').fill(accounts.receiver.account)
    await page.locator('#pc-password').fill(password)
    await page.getByRole('button', { name: '登录', exact: true }).click()
    password = ''
    await Promise.race([
      page.locator('.pc-workspace').waitFor({ state: 'visible', timeout: 90000 }),
      page.locator('.pc-login .pc-error').waitFor({ state: 'visible', timeout: 90000 }).then(() => { throw new Error('LOGIN_REJECTED') }),
    ])
    const authenticated = await identity(page)
    ensure(authenticated.business === accounts.receiver.userID && authenticated.sdk === accounts.receiver.userID && authenticated.ready && authenticated.session, 'LOGIN_OWNER_MISMATCH')
    report('independent dedicated B login matches business and real SDK owner', { freshBrowserContext: true })
    const assertSession = async () => {
      const current = await identity(page)
      ensure(!safetyFailure && current.business === accounts.receiver.userID && current.sdk === accounts.receiver.userID && current.session === authenticated.session && current.ready && current.api === origins.local && current.businessOrigin === origins.local && current.ws === authenticated.ws, 'RECEIVER_SESSION_OR_SCOPE_CHANGED')
    }
    stage = 'open-dedicated-sender'
    await page.locator('.pc-nav-item').filter({ hasText: '消息' }).click()
    await page.getByRole('textbox', { name: '搜索会话', exact: true }).fill(accounts.sender.userID)
    const conversation = page.locator('.conversation-item')
    await conversation.first().waitFor({ state: 'visible', timeout: 30000 })
    ensure(await conversation.count() === 1, 'PEER_NOT_UNAMBIGUOUS')
    await conversation.click()
    await page.getByRole('textbox', { name: '消息内容', exact: true }).waitFor({ timeout: 30000 })
    await assertSession()
    const initial = await inspectMessages(page, manifest)
    ensure(initial.selected && initial.userID === accounts.sender.userID && initial.type === 1 && initial.conversationID === expectedConversation, 'SELECTED_PEER_MISMATCH')
    ensure(initial.rows.length === 0, 'MARKER_ALREADY_PRESENT_USE_NEW_RUN')
    report('dedicated A conversation opened with no preexisting run markers')
    result.readyAt = new Date().toISOString(); save()
    console.log(JSON.stringify({ ready: true, signal: 'LINKX_MOBILE_RECEIVER_READY', run: manifest.run, scope: result.scope }))
    const ready = Date.now(), seen = new Set(), received = new Map()
    const expectedFiles = textOnly ? [] : manifest.files
    const deadline = ready + timeout
    let completeAt = 0
    stage = 'receive'
    while (Date.now() < deadline) {
      await assertSession()
      const current = await inspectMessages(page, manifest)
      ensure(current.selected && current.userID === accounts.sender.userID && current.conversationID === expectedConversation, 'SELECTED_PEER_CHANGED')
      const matched = current.rows.filter(row => (!filesOnly && row.type === 101) || expectedFiles.some(file => file.name === row.name))
      const textRows = matched.filter(row => row.type === 101)
      ensure(textRows.length <= 1, 'DUPLICATE_TEXT_DELIVERY')
      for (const file of expectedFiles) ensure(matched.filter(row => row.name === file.name).length <= 1, 'DUPLICATE_FILE_DELIVERY')
      for (const row of matched) {
        ensure(row.sendID === accounts.sender.userID && row.recvID === accounts.receiver.userID && !row.groupID && Number(row.platformID) === 2 && typeof row.id === 'string' && row.id, 'INCOMING_MOBILE_MESSAGE_IDENTITY_MISMATCH')
        const element = page.locator(`.message-row:not(.self)[data-message-id=${JSON.stringify(row.id)}]`)
        ensure(await element.count() === 1 && await element.isVisible(), 'INCOMING_MESSAGE_NOT_RENDERED_ONCE')
        const key = row.type === 101 ? 'text' : row.name
        if (received.has(key)) ensure(received.get(key) === row.id, 'DUPLICATE_DELIVERY_ID')
        if (seen.has(row.id)) continue
        received.set(key, row.id); seen.add(row.id)
        const evidence = { kind: row.type === 101 ? 'text' : 'file', observedAfterReadyMs: Date.now() - ready, senderPlatformID: Number(row.platformID), messageIDHash: digest(row.id), count: 1 }
        if (row.type === 105) {
          const expected = expectedFiles.find(file => file.name === row.name)
          ensure(expected && Number(row.bytes) === expected.bytes, 'RECEIVED_FILE_METADATA_MISMATCH')
          const href = await element.locator('.file-card').getAttribute('href')
          ensure(href, 'FILE_LINK_NOT_RENDERED')
          let url = new URL(href, origins.local), download
          for (let redirects = 0; redirects <= 3; redirects++) {
            ensure(allowedDownload(url.href), 'FILE_DOWNLOAD_HOST_OR_PATH_REJECTED')
            download = await context.request.get(url.href, { timeout: Math.min(60000, Math.max(1, deadline - Date.now())), maxRedirects: 0 })
            if (![301, 302, 303, 307, 308].includes(download.status())) break
            const location = download.headers().location
            ensure(location && redirects < 3, 'FILE_REDIRECT_REJECTED')
            url = new URL(location, url)
          }
          ensure(download.status() === 200, 'FILE_DOWNLOAD_FAILED')
          const length = download.headers()['content-length']
          ensure(!length || Number(length) === expected.bytes, 'DOWNLOAD_CONTENT_LENGTH_MISMATCH')
          const content = await download.body()
          ensure(content.length === expected.bytes && digest(content) === expected.sha256, 'FILE_DOWNLOAD_HASH_MISMATCH')
          await download.dispose()
          Object.assign(evidence, { bytes: content.length, sha256: digest(content), downloadedAfterReadyMs: Date.now() - ready })
        }
        result.received.push(evidence); report('new mobile message received once by real B client', evidence)
      }
      if ((filesOnly || received.has('text')) && expectedFiles.every(file => received.has(file.name))) {
        if (!completeAt) completeAt = Date.now()
        if (Date.now() - completeAt >= 5000) break
      }
      await new Promise(resolve => setTimeout(resolve, 1000))
    }
    ensure((filesOnly || received.has('text')) && expectedFiles.every(file => received.has(file.name)) && completeAt, 'RECEIVE_DEADLINE_EXCEEDED')
    await assertSession()
    ensure(result.errors.length === 0 && !safetyFailure, 'RUNTIME_OR_SAFETY_FAILURE')
    result.passed = true
    result.finishedAt = new Date().toISOString()
    report('receiver observation complete', { fileCount: expectedFiles.length, distinctMessageCount: received.size, noChatWrites: true, observationMs: Date.now() - ready })
  } catch (error) {
    result.errors.push({ stage, category: 'verification', code: /^[A-Z0-9_]{1,100}$/.test(error?.message || '') ? error.message : 'STEP_FAILED', name: /^[A-Za-z]{1,40}$/.test(error?.name || '') ? error.name : 'Error' })
    process.exitCode = 1
  } finally {
    password = ''
    save()
    await context?.close().catch(() => {})
    await browser?.close().catch(() => {})
    console.log(JSON.stringify({ evidence: path.join('build', 'qa-20261020', filename), passed: result.passed, stage, errors: result.errors }))
  }
}

if (process.argv[1] && path.resolve(process.argv[1]) === fileURLToPath(import.meta.url)) {
  main().catch(() => { console.error(JSON.stringify({ passed: false, code: 'RECEIVER_PREFLIGHT_FAILED' })); process.exitCode = 1 })
}
