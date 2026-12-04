import { createHash } from 'node:crypto'
import { execFileSync } from 'node:child_process'
import { mkdirSync, writeFileSync } from 'node:fs'
import path from 'node:path'
import { fileURLToPath, pathToFileURL } from 'node:url'
import { PbCoder } from '@openim/protocol'
import { accounts, origins, allowedHttp, allowedSocket, allowedClientFrame } from './mobile-receiver.mjs'

const ensure = (condition, code) => { if (!condition) throw new Error(code) }
const hash = value => createHash('sha256').update(value).digest('hex')
const expectedConversation = `si_${[accounts.sender.userID, accounts.receiver.userID].sort().join('_')}`
const endpoint = 'wss://test.linkx.buzz/ws'

export function validateMarker(marker) {
  ensure(typeof marker === 'string' && /^LINKX-QA-NOTIFY-20261020-\d{13}$/.test(marker), 'INVALID_NOTIFICATION_MARKER')
  return marker
}

// Login diagnostics are a fixed projection: never persist a response object,
// arbitrary message, credentials, URL or SDK payload.
export function safeLoginResponse(status, body) {
  const knownKeys = new Set(['success', 'ok', 'invalid_credentials', 'captcha_required', 'rate_limited', 'account_disabled'])
  return {
    httpStatus: Number.isInteger(status) && status >= 100 && status <= 599 ? status : null,
    code: Number.isSafeInteger(body?.code) ? body.code : null,
    msgKey: knownKeys.has(body?.msg_key) ? body.msg_key : body?.msg_key == null ? null : 'unrecognized-key',
  }
}

export function safeLoginUiFeedback(value) {
  const known = new Map([
    ['聊天账号校验未完成，请重新登录', 'sdk-owner-not-confirmed'],
    ['登录状态已改变，请重新登录', 'session-changed'],
    ['登录未完成，请检查账号、密码及网络后重试', 'generic-login-not-completed'],
    ['网络连接不稳定，请稍后重试', 'network-unavailable'],
    ['账号或密码错误', 'invalid-credentials'],
    ['请完成安全验证', 'verification-required'],
  ])
  return known.get(String(value || '').trim()) || 'unrecognized-ui-feedback'
}

export function safeIdentityDiagnostic(value) {
  return {
    source: value?.source === 'mounted-desktop-component' ? value.source : 'unrecognized-source',
    businessMatchesB: value?.business === accounts.receiver.userID,
    sdkMatchesB: value?.sdk === accounts.receiver.userID,
    ready: value?.ready === true,
    sessionPresent: typeof value?.session === 'string' && value.session.length > 0,
    apiMatchesLocal: value?.api === origins.local,
    businessOriginMatchesLocal: value?.businessOrigin === origins.local,
    websocketMatchesTest: value?.ws === endpoint,
  }
}

function frameJSON(bytes) {
  const raw = typeof bytes === 'string' ? bytes : Buffer.from(bytes).toString('utf8')
  ensure(raw.length <= 32768, 'FRAME_TOO_LARGE')
  return JSON.parse(raw)
}

function payload(value) {
  ensure(typeof value === 'string' && value.length > 0 && value.length <= 16384, 'INVALID_PROTOBUF_DATA')
  const data = Buffer.from(value, 'base64')
  ensure(data.toString('base64') === value, 'NON_CANONICAL_BASE64')
  return data
}

// Decode the installed SDK's actual base64 MsgData protobuf, not just the
// outer request number. Neither credentials nor raw frames enter evidence.
export function decodeExactTextSend(url, bytes, marker) {
  try {
    validateMarker(marker)
    const parsedURL = new URL(url)
    ensure(allowedSocket(url) && `${parsedURL.origin}${parsedURL.pathname}` === endpoint, 'WRONG_SEND_ENDPOINT')
    const frame = frameJSON(bytes)
    ensure(frame.reqIdentifier === 1003 && frame.sendID === accounts.receiver.userID, 'WRONG_SEND_OWNER')
    ensure(typeof frame.msgIncr === 'string' && frame.msgIncr.length > 0 && frame.msgIncr.length <= 128, 'INVALID_REQUEST_ID')
    const message = PbCoder.MsgData.decode(payload(frame.data))
    ensure(message.sendID === accounts.receiver.userID && message.recvID === accounts.sender.userID && !message.groupID, 'WRONG_MESSAGE_PEER')
    ensure(message.sessionType === 1 && message.contentType === 101 && message.status === 1, 'WRONG_MESSAGE_TYPE')
    ensure(typeof message.clientMsgID === 'string' && /^[a-zA-Z0-9_-]{1,128}$/.test(message.clientMsgID), 'INVALID_CLIENT_MESSAGE_ID')
    ensure(!message.serverMsgID && !message.atUserIDList.length && !message.dstUserIDs.length && message.keyVersion === 0, 'UNEXPECTED_MESSAGE_FIELDS')
    const text = JSON.parse(Buffer.from(message.content).toString('utf8'))
    ensure(text && !Array.isArray(text) && Object.keys(text).length === 1 && text.content === marker, 'WRONG_TEXT_CONTENT')
    return { clientMsgID: message.clientMsgID, msgIncr: frame.msgIncr }
  } catch { return null }
}

export function decodeSendAck(bytes, sent) {
  if (!sent) return null
  try {
    const frame = frameJSON(bytes)
    if (frame.reqIdentifier !== 1003 || frame.msgIncr !== sent.msgIncr) return null
    if (frame.errCode !== 0) return { rejected: true, code: Number.isSafeInteger(frame.errCode) ? frame.errCode : -1 }
    const ack = PbCoder.UserSendMsgResp.decode(payload(frame.data))
    ensure(ack.clientMsgID === sent.clientMsgID && ack.serverMsgID && Number(ack.sendTime) > 0, 'ACK_IDENTITY_MISMATCH')
    return { rejected: false, serverMessageIDHash: hash(ack.serverMsgID), sentAt: Number(ack.sendTime) }
  } catch { return { rejected: true, code: -1 } }
}

// A per-run one-shot gate. No retries, typing indicators, signals, files,
// groups, alternate peers or HTTP send APIs are authorized.
export function createOneShotGuard(marker) {
  validateMarker(marker)
  let armed = false, sent = null, count = 0
  return {
    arm() { ensure(!armed && !sent, 'SEND_GATE_ALREADY_USED'); armed = true },
    accept(url, bytes) {
      // A forged ping label must not turn a write request into a read bypass.
      let request
      try { request = frameJSON(bytes)?.reqIdentifier } catch { request = undefined }
      if ((request === undefined || [1001, 1002, 1005, 1006, 2004, 2005].includes(request)) && allowedClientFrame(url, bytes)) return { allowed: true, kind: 'read' }
      const decoded = decodeExactTextSend(url, bytes, marker)
      if (!armed || sent || !decoded) return { allowed: false, kind: 'blocked' }
      armed = false; sent = decoded; count++
      return { allowed: true, kind: 'single-text' }
    },
    get sent() { return sent },
    get count() { return count },
  }
}

// DesktopChat publishes a status=1 preview before adapter.send adds recvID.
// Empty pending fields are not a delivery claim. Nonempty wrong identities
// always fail immediately; a status=2 row must have both exact identities.
export function validateSentRow(row) {
  ensure(row && (!row.sendID || row.sendID === accounts.receiver.userID) && (!row.recvID || row.recvID === accounts.sender.userID) && !row.groupID, 'SENT_ROW_OWNER_MISMATCH')
  ensure(row.status !== 3, 'FIRST_SEND_FAILED_NO_RETRY')
  ensure(row.status === 1 || row.status === 2, 'UNEXPECTED_SENT_ROW_STATUS')
  if (row.status === 1) return false
  ensure(row.sendID === accounts.receiver.userID && row.recvID === accounts.sender.userID, 'SUCCESS_ROW_OWNER_INCOMPLETE')
  return true
}

async function identity(page) {
  return page.evaluate(async () => {
    // Vite HMR can mount useIMSDK.js?t=... while a bare dynamic import creates
    // a second, uninitialized module instance. Inspect the application's own
    // mounted dependency references, never a parallel SDK or requested ID.
    let scope
    const root = document.querySelector('.pc-workspace,.pc-login')
    for (let instance = root?.__vueParentComponent; instance; instance = instance.parent) {
      const state = instance.setupState
      if (typeof state?.getIMUserID === 'function' && typeof state?.getAuthSessionID === 'function'
        && typeof state?.getLoginUserIDSync === 'function' && typeof state?.isIMSessionReady === 'function') { scope = state; break }
    }
    if (!scope) throw new Error('MOUNTED_IDENTITY_UNAVAILABLE')
    const config = (await import('/config/index.js')).default
    return { source: 'mounted-desktop-component', business: scope.getIMUserID(), session: scope.getAuthSessionID(), sdk: scope.getLoginUserIDSync(), ready: scope.isIMSessionReady(), api: config.getApiUrl(), businessOrigin: config.getBusinessUrl(), ws: config.getWsUrl() }
  })
}

async function inspect(page, marker) {
  return page.evaluate(text => {
    let state
    for (let instance = document.querySelector('.desktop-messages')?.__vueParentComponent; instance; instance = instance.parent) {
      if (instance.setupState?.session) { state = instance.setupState.state; break }
    }
    if (!state?.conversation) return { selected: false }
    return { selected: true, userID: state.conversation.userID, conversationID: state.conversation.conversationID, type: Number(state.conversation.conversationType),
      rows: (state.messages || []).filter(row => Number(row.contentType) === 101 && row.textElem?.content === text).map(row => ({ id: row.clientMsgID, sendID: row.sendID, recvID: row.recvID, groupID: row.groupID || '', status: Number(row.status) })) }
  }, marker)
}

async function main() {
  ensure(process.env.LINKX_REAL_STAGING_TEST === '1' && process.env.LINKX_QA_NOTIFICATION_SEND === '1', 'EXPLICIT_SINGLE_SEND_OPT_IN_REQUIRED')
  const marker = validateMarker(process.env.LINKX_QA_NOTIFICATION_MARKER || `LINKX-QA-NOTIFY-20261020-${Date.now()}`)
  const directory = fileURLToPath(new URL('../../build/qa-20261020/', import.meta.url))
  mkdirSync(directory, { recursive: true })
  const filename = `mobile-notification-sender-${marker.slice(-13)}.json`, fullpath = path.join(directory, filename)
  const result = { marker, environment: origins.staging, realTransport: true, actualUI: true, notificationDeliveryVerified: false,
    loginBOnly: 0, sendUIClicks: 0, sentTextFrames: 0, checks: [], errors: [], blocked: [], passed: false }
  // Refuse a second invocation for the same marker even after an uncertain
  // result: retrying an externally visible operation is never automatic.
  writeFileSync(fullpath, `${JSON.stringify(result, null, 2)}\n`, { flag: 'wx' })
  const save = () => writeFileSync(fullpath, `${JSON.stringify(result, null, 2)}\n`)
  const report = (name, details = {}) => { result.checks.push({ name, ...details }); save(); console.log(JSON.stringify({ pass: name, ...details })) }
  let browser, context, password = '', safetyFailure = false, stage = 'preflight', ack
  const loginDiagnostics = []
  const guard = createOneShotGuard(marker)
  try {
    const response = await fetch(`${origins.local}/config/index.js`, { redirect: 'error', signal: AbortSignal.timeout(10000) })
    ensure(response.status === 200, 'LOCAL_VITE_UNAVAILABLE')
    const envMatch = (await response.text()).match(/import\.meta\.env\s*=\s*(\{[^;\n]*\})/)
    ensure(envMatch, 'VITE_ENVIRONMENT_NOT_IDENTIFIED')
    const env = JSON.parse(envMatch[1])
    ensure(env.DEV === true && env.VITE_SERVER_ORIGIN === origins.staging, 'VITE_TEST_ORIGIN_MISMATCH')
    report('actual Vite proxy declares exact staging origin')
    const supplied = JSON.parse(execFileSync('powershell.exe', ['-NoProfile', '-NonInteractive', '-Command', "$ErrorActionPreference='Stop'; $rows=@(Import-Clixml -LiteralPath (Join-Path $env:LOCALAPPDATA 'linkx-tools\\test-accounts-0312\\accounts.clixml')); @($rows | Where-Object { $_.Account -eq 'flutter-test-0312-b' -and $_.Created } | ForEach-Object { @{account=$_.Account;userID=$_.UserId;password=$_.Credential.GetNetworkCredential().Password} }) | ConvertTo-Json -Compress"], { encoding: 'utf8', windowsHide: true }))
    const credentials = Array.isArray(supplied) ? supplied : [supplied]
    ensure(credentials.length === 1 && credentials[0].account === accounts.receiver.account && credentials[0].userID === accounts.receiver.userID, 'DEDICATED_B_MISMATCH')
    password = credentials[0].password; credentials[0].password = ''
    ensure(typeof password === 'string' && password.length > 0, 'MISSING_TEST_PASSWORD')
    const { chromium } = await import(pathToFileURL(process.env.LINKX_BROWSER_MODULE).href)
    browser = await chromium.launch({ headless: true, executablePath: process.env.LINKX_BROWSER_EXECUTABLE })
    context = await browser.newContext({ viewport: { width: 1440, height: 1000 }, locale: 'zh-CN', serviceWorkers: 'block' })
    const block = (kind, raw, method) => {
      const url = new URL(raw)
      result.blocked.push({ kind, host: url.hostname, path: ['http:', 'https:', 'ws:', 'wss:'].includes(url.protocol) ? url.pathname.slice(0, 256) : '[non-network-resource]', method })
      if (!(url.hostname === 'cn-shanghai-aliyun-cloudauth.oss-cn-shanghai.aliyuncs.com' && url.pathname === '/web_sdk_js/jsvm_all.js')) safetyFailure = true
      save()
    }
    await context.route('**/*', route => {
      const request = route.request(), url = request.url(), method = request.method()
      let body
      try { body = request.postDataJSON() } catch { body = null }
      if (!allowedHttp({ url, method, body })) { block('http', url, method); return route.abort('blockedbyclient') }
      if (new URL(url).pathname === '/front/api/login') {
        if (++result.loginBOnly !== 1) { block('second-login', url, method); return route.abort('blockedbyclient') }
      }
      return route.continue()
    })
    await context.routeWebSocket('**/*', socket => {
      if (!allowedSocket(socket.url())) { block('websocket', socket.url()); return socket.close({ code: 1008, reason: 'Outside test scope' }) }
      const server = socket.connectToServer()
      socket.onMessage(frame => {
        const verdict = guard.accept(socket.url(), frame)
        if (!verdict.allowed) { block('outbound-websocket-operation', socket.url()); return socket.close({ code: 1008, reason: 'Single synthetic text only' }) }
        if (verdict.kind === 'single-text') {
          result.sentTextFrames = guard.count; result.messageIDHash = hash(guard.sent.clientMsgID); result.forwardedAt = new Date().toISOString(); save()
        }
        server.send(frame)
      })
      server.onMessage(frame => {
        if (new URL(socket.url()).pathname === '/ws') {
          const received = decodeSendAck(frame, guard.sent)
          if (received) { ack = received; result.serverAck = received; save() }
        }
        socket.send(frame)
      })
    })
    const page = await context.newPage()
    page.setDefaultTimeout(15000)
    page.on('response', response => {
      if (new URL(response.url()).pathname !== '/front/api/login') return
      const pending = (async () => {
        const body = await response.json().catch(() => null)
        result.loginResponse = safeLoginResponse(response.status(), body)
        save()
      })()
      loginDiagnostics.push(pending)
    })
    page.on('pageerror', error => { result.errors.push({ stage, category: 'runtime', name: /^[A-Za-z]{1,40}$/.test(error.name) ? error.name : 'Error' }); save() })
    stage = 'login'
    await page.goto(`${origins.local}/#/pages/desktop/index`, { waitUntil: 'domcontentloaded', timeout: 60000 })
    await page.locator('#pc-account').waitFor({ state: 'visible', timeout: 30000 })
    const before = await identity(page)
    ensure(!before.business && !before.sdk, 'BROWSER_CONTEXT_NOT_EMPTY')
    ensure(before.api === origins.local && before.businessOrigin === origins.local && before.ws === endpoint, 'RUNTIME_ORIGIN_MISMATCH')
    await page.locator('#pc-account').fill(accounts.receiver.account)
    await page.locator('#pc-password').fill(password)
    await page.getByRole('button', { name: '登录', exact: true }).click(); password = ''
    await Promise.race([
      page.locator('.pc-workspace').waitFor({ state: 'visible', timeout: 90000 }),
      page.locator('.pc-login .pc-error').waitFor({ state: 'visible', timeout: 90000 }).then(async () => {
        result.loginUiFeedback = safeLoginUiFeedback(await page.locator('.pc-login .pc-error').textContent())
        save()
        throw new Error('LOGIN_REJECTED')
      }),
    ])
    const authenticated = await identity(page)
    result.loginIdentity = safeIdentityDiagnostic(authenticated); save()
    ensure(authenticated.business === accounts.receiver.userID && authenticated.sdk === accounts.receiver.userID && authenticated.ready && authenticated.session, 'LOGIN_OWNER_MISMATCH')
    const assertSession = async () => {
      const current = await identity(page)
      ensure(!safetyFailure && current.business === accounts.receiver.userID && current.sdk === accounts.receiver.userID && current.session === authenticated.session && current.ready && current.api === origins.local && current.businessOrigin === origins.local && current.ws === endpoint, 'SESSION_OR_SCOPE_CHANGED')
    }
    report('fresh B browser matches business and real SDK owner')
    stage = 'select-A'
    await page.locator('.pc-nav-item').filter({ hasText: '消息' }).click()
    await page.getByRole('textbox', { name: '搜索会话', exact: true }).fill(accounts.sender.userID)
    const conversation = page.locator('.conversation-item')
    await conversation.first().waitFor({ state: 'visible', timeout: 30000 })
    ensure(await conversation.count() === 1, 'PEER_NOT_UNAMBIGUOUS')
    await conversation.click()
    const composer = page.getByRole('textbox', { name: '消息内容', exact: true })
    await composer.waitFor({ timeout: 30000 })
    const checkPeer = state => ensure(state.selected && state.userID === accounts.sender.userID && state.type === 1 && state.conversationID === expectedConversation, 'SELECTED_PEER_MISMATCH')
    await assertSession()
    const initial = await inspect(page, marker); checkPeer(initial)
    ensure(initial.rows.length === 0, 'MARKER_ALREADY_PRESENT')
    await composer.fill(marker)
    ensure(await composer.inputValue() === marker, 'COMPOSER_CONTENT_MISMATCH')
    await assertSession(); checkPeer(await inspect(page, marker))
    ensure(!safetyFailure && guard.count === 0, 'SEND_PREFLIGHT_FAILED')
    report('dedicated A selected and unique synthetic marker entered', { marker })
    stage = 'send-one-text'
    result.sendUIClicks = 1; result.clickStartedAt = new Date().toISOString(); save()
    guard.arm()
    // Exactly one actual UI action. There is no retry button or SDK send call.
    await page.locator('.composer .send-button').click()
    const deadline = Date.now() + 90000
    let completed = false
    while (Date.now() < deadline) {
      await assertSession()
      ensure(!ack?.rejected, 'SERVER_REJECTED_SEND')
      const state = await inspect(page, marker); checkPeer(state)
      ensure(state.rows.length <= 1, 'DUPLICATE_SYNTHETIC_MESSAGE')
      if (state.rows.length === 1) {
        const row = state.rows[0]
        const confirmedRow = validateSentRow(row)
        if (!confirmedRow && (!row.sendID || !row.recvID) && !result.observedIncompletePendingRow) {
          result.observedIncompletePendingRow = { status: row.status, senderPresent: !!row.sendID, receiverPresent: !!row.recvID }; save()
        }
        if (confirmedRow && ack && guard.count === 1 && row.id === guard.sent.clientMsgID) {
          const element = page.locator(`.message-row.self[data-message-id=${JSON.stringify(row.id)}]`)
          ensure(await element.count() === 1 && await element.isVisible(), 'SENT_ROW_NOT_RENDERED_ONCE')
          ensure(await element.locator('.message-delivery').filter({ hasText: /已发送|已读/ }).count() === 1, 'SENT_STATUS_NOT_RENDERED')
          completed = true; break
        }
      }
      await new Promise(resolve => setTimeout(resolve, 500))
    }
    ensure(completed, 'SEND_ACK_DEADLINE_EXCEEDED_NO_RETRY')
    // Observe duplicate/replay attempts without another action.
    await new Promise(resolve => setTimeout(resolve, 3000))
    await assertSession()
    const final = await inspect(page, marker); checkPeer(final)
    ensure(final.rows.length === 1 && validateSentRow(final.rows[0]) && final.rows[0].id === guard.sent?.clientMsgID && ack && !ack.rejected && guard.count === 1 && result.sendUIClicks === 1 && result.loginBOnly === 1 && result.errors.length === 0, 'FINAL_SEND_INVARIANT_FAILED')
    result.passed = true; result.finishedAt = new Date().toISOString()
    report('one real B-to-A text UI send, matching server ACK and rendered success', { marker, sentTextFrames: guard.count, notificationDeliveryVerified: false })
  } catch (error) {
    result.errors.push({ stage, category: 'verification', code: /^[A-Z0-9_]{1,100}$/.test(error?.message || '') ? error.message : 'STEP_FAILED', name: /^[A-Za-z]{1,40}$/.test(error?.name || '') ? error.name : 'Error' })
    process.exitCode = 1
  } finally {
    await Promise.allSettled(loginDiagnostics)
    password = ''; save()
    await context?.close().catch(() => {}); await browser?.close().catch(() => {})
    console.log(JSON.stringify({ evidence: fullpath, marker, passed: result.passed, stage, errors: result.errors }))
  }
}

if (process.argv[1] && path.resolve(process.argv[1]) === fileURLToPath(import.meta.url)) {
  main().catch(() => { console.error(JSON.stringify({ passed: false, code: 'NOTIFICATION_SENDER_PREFLIGHT_FAILED' })); process.exitCode = 1 })
}
