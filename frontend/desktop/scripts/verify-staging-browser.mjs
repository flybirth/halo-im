import assert from 'node:assert/strict'
import { execFileSync } from 'node:child_process'
import { mkdirSync, writeFileSync, readFileSync, readdirSync, openSync, closeSync, unlinkSync } from 'node:fs'
import { fileURLToPath, pathToFileURL } from 'node:url'
import path from 'node:path'
import { randomBytes, createHash } from 'node:crypto'
import { runStagingMeetings } from './staging-meetings.mjs'
import { runStagingReadonly } from './staging-readonly.mjs'
import { runStagingCall } from './staging-call.mjs'
import { installStagingRTCObserver } from './staging-rtc-observer.mjs'
import { runStagingCallExpiry } from './staging-call-expiry.mjs'
import { runStagingGroups, stagingGroupResumeFromEvidence } from './staging-groups.mjs'

// Explicit real staging acceptance. Never mocks HTTP/IM/identity or uses a saved
// browser profile. Credentials remain in this process and are not written to logs.
assert.equal(process.env.LINKX_REAL_STAGING_TEST, '1', 'Explicit staging opt-in required')
const origin = 'http://127.0.0.1:5173'
const target = 'https://test.linkx.buzz'
// Existing LINKX object-storage bucket, also used by the Flutter staging probe.
// No wildcard cloud domains; only this bucket may receive synthetic test files.
const storageOrigin = 'https://linki-1467009550.cos.ap-guangzhou.myqcloud.com'
const phase = process.env.LINKX_STAGING_PHASE || 'login'
assert.ok(['login', 'chat', 'files', 'recovery', 'meetings', 'readonly', 'call', 'call-cleanup', 'call-expiry', 'groups'].includes(phase), 'Unknown acceptance phase')
const rtcPhase = ['call','call-expiry'].includes(phase)
// Provider endpoints from the installed SDK plus reviewed dynamic signalling
// namespaces: https://cloud.tencent.com/document/product/647/34399 .
// These rules apply ONLY to the real call phase, HTTPS/WSS on 443; they do not
// allow arbitrary IPs or general *.qq.com traffic through the test harness.
const rtcHttpsHosts = new Set(['schedule.cloud-rtc.com', 'schedule.cloud-rtc.net', 'schedule.rtc-web.com', 'schedule.rtc-web.io', 'intl-schedule.cloud-rtc.com', 'web.sdk.qcloud.com', 'web.sdk.tencent.cn', 'web.sdk.cloud.tencent.cn', 'yun.tim.qq.com'])
const rtcSocketHosts = new Set(['trtc.rtc.qq.com', 'webrtc.qq.com', 'signaling.rtc-web.com', 'signaling.rtc-web.io'])
const rtcDynamicHost = host => ['.cloud-rtc.com', '.cloud-rtc.net', '.rtc.qcloud.com', '.rtc.qq.com', '.rtc-web.com', '.rtc-web.io'].some(suffix => host.endsWith(suffix))
const socketAllowed = url => (url.protocol === 'ws:' && url.host === new URL(origin).host) || (url.protocol === 'wss:' && (url.host === new URL(target).host || (rtcPhase && !url.port && (rtcSocketHosts.has(url.hostname) || rtcDynamicHost(url.hostname)))))
const frontend = fileURLToPath(new URL('../../', import.meta.url))
const artifacts = path.join(frontend, 'dist', 'desktop-staging-verification')
mkdirSync(artifacts, { recursive: true })
const run = new Date().toISOString().replace(/[:.]/g, '-')
const records = JSON.parse(execFileSync('powershell.exe', ['-NoProfile', '-NonInteractive', '-Command', "$ErrorActionPreference='Stop'; $rows=@(Import-Clixml -LiteralPath (Join-Path $env:LOCALAPPDATA 'linkx-tools\\test-accounts-0312\\accounts.clixml')); @($rows | ForEach-Object { if ($_.Account -in @('flutter-test-0312-a','flutter-test-0312-b') -and $_.Created) { @{account=$_.Account;userID=$_.UserId;password=$_.Credential.GetNetworkCredential().Password} } }) | ConvertTo-Json -Compress"], { encoding: 'utf8', windowsHide: true }))
assert.equal(records.length, 2)
assert.deepEqual(records.map(r => r.account).sort(), ['flutter-test-0312-a', 'flutter-test-0312-b'])
const { chromium } = await import(pathToFileURL(process.env.LINKX_BROWSER_MODULE).href)
const result = { run, phase, environment: target, client: 'canonical local H5 development server', syntheticTransport: false, checks: [], failures: [], httpErrors: [], businessResponses: [], requestFailures: [], blockedHosts: [], screenshots: [] }
const report = (name, details = {}) => { result.checks.push({ name, ...details }); if (phase === 'groups') save(); console.log(JSON.stringify({ pass: name, ...details })) }
const save = () => writeFileSync(path.join(artifacts, `${phase}-${run}.json`), JSON.stringify(result, null, 2))
let browser
let groupResume = null, groupResumeLock = null, groupResumeLockPath = ''
const clients = []
const safeError = value => String(value || '').replace(/(?:https?|wss?):\/\/[^\s)]+/g, value => { try { const url = new URL(value); return `${url.origin}${url.pathname}` } catch { return '[URL]' } }).replace(/(?:token|password|userSig|txSecret|authorization)[=:]\s*[^\s,;]+/gi, '[REDACTED]').slice(0, 2000)
async function shot(page, name) {
  const filename = `${phase}-${run}-${name}.png`
  await page.screenshot({ path: path.join(artifacts, filename), fullPage: true })
  result.screenshots.push(filename)
}
async function currentIdentity(page) {
  return page.evaluate(() => {
    let instance = document.querySelector('.pc-workspace')?.__vueParentComponent
    for (; instance; instance = instance.parent) {
      const state = instance.setupState
      if (state && typeof state.getLoginUserIDSync === 'function') return { business: state.getIMUserID(), sdk: state.getLoginUserIDSync(), ready: state.isIMSessionReady() }
    }
    return { mountedOwnerNotExposed: true }
  })
}
async function chatDiagnostic(page) {
  return page.evaluate(async () => {
    let state
    for (let instance = document.querySelector('.desktop-messages')?.__vueParentComponent; instance; instance = instance.parent) if (instance.setupState?.session) { state = instance.setupState; break }
    if (!state?.state?.conversation) return { selected: false }
    const unwrap = value => { for (let i=0;i<5;i++) { if(typeof value==='string') {try {value=JSON.parse(value);continue}catch{break}} if(value && Object.hasOwn(value,'data')){value=value.data;continue}break}return value }
    const meta = value => { const row=unwrap(value);return row ? {id:row.clientMsgID,seq:row.seq,type:row.contentType,sendTime:row.sendTime}:null }
    const id=state.state.conversation.conversationID
    const conversation=state.conversationStore?.conversationList?.find(row=>row.conversationID===id)
    const before={selected:true,status:state.state.status,sdkReady:state.session.isSDKReady(),latest:meta(conversation?.latestMsg),visible:state.state.messages.map(meta),dom:[...document.querySelectorAll('.message-row')].map(node=>node.dataset.messageId),events:window.__linkxStagingEvents || []}
    try {before.cachedSeq=state.IMSDK?.messageTrigger?.cache?.getCachedMaxReadSeq?.(id)}catch{}
    try {const result=unwrap(await state.IMSDK.getAdvancedHistoryMessageList({conversationID:id,startClientMsgID:'',count:40,lastMinSeq:0}));before.freshHistory=(result?.messageList||[]).map(meta)}catch(error){before.historyError=error?.name||'SDK error'}
    return before
  })
}
async function observeIncomingMetadata(page) {
  await page.locator('.desktop-messages').waitFor()
  await page.evaluate(() => {
    let state
    for (let instance=document.querySelector('.desktop-messages')?.__vueParentComponent;instance;instance=instance.parent) if(instance.setupState?.session){state=instance.setupState;break}
    if(!state?.IMSDK?.on || !state?.IMEvents?.OnRecvNewMessages) throw new Error('Mounted SDK event observer unavailable')
    window.__linkxStagingEvents=[]
    state.IMSDK.on(state.IMEvents.OnRecvNewMessages,result=>{
      let value=result
      for(let i=0;i<5;i++){if(typeof value==='string'){try{value=JSON.parse(value);continue}catch{break}}if(value&&Object.hasOwn(value,'data')){value=value.data;continue}break}
      const rows=Array.isArray(value)?value:value?.messageList||value?.messages||[]
      for(const row of rows) window.__linkxStagingEvents.push({id:row.clientMsgID,seq:row.seq,type:row.contentType,ready:state.session.isSDKReady(),at:Date.now()})
      window.__linkxStagingEvents=window.__linkxStagingEvents.slice(-100)
    })
  })
}
async function openPeer(client, peer) {
  await client.page.bringToFront()
  await client.page.locator('.pc-nav-item').filter({ hasText: '消息' }).click()
  // Account names and editable nicknames are not reliable routing identities.
  await client.page.getByRole('textbox', { name: '搜索会话', exact: true }).fill(peer.userID)
  const row = client.page.locator('.conversation-item')
  await row.first().waitFor({ state: 'visible', timeout: 30000 })
  assert.equal(await row.count(), 1, 'Dedicated peer must resolve unambiguously')
  await row.click()
  await client.page.getByRole('textbox', { name: '消息内容', exact: true }).waitFor({ timeout: 30000 })
  const identity = await client.page.evaluate(() => {
    let instance = document.querySelector('.desktop-messages')?.__vueParentComponent
    for (; instance; instance = instance.parent) {
      const conversation = instance.setupState?.state?.conversation
      if (conversation) return { userID: conversation.userID, type: Number(conversation.conversationType) }
    }
    return null
  })
  assert.deepEqual(identity, { userID: peer.userID, type: 1 }, 'Verify actual selected peer before any send')
}
try {
  const groupEvidenceFile = process.env.LINKX_STAGING_RESUME_GROUP_EVIDENCE || ''
  if (groupEvidenceFile) {
    assert.equal(phase, 'groups', 'Group resume evidence is only valid in the groups phase')
    assert.match(groupEvidenceFile, /^groups-\d{4}-\d{2}-\d{2}T\d{2}-\d{2}-\d{2}-\d{3}Z\.json$/, 'Only a local evidence basename is accepted; no group ID override')
    // Exclusive lock is acquired before reading or logging in. A stale lock is
    // intentionally not auto-deleted; inspect its original process first.
    groupResumeLockPath = path.join(artifacts, `${groupEvidenceFile}.resume.lock`)
    assert.equal(path.dirname(groupResumeLockPath), artifacts)
    groupResumeLock = openSync(groupResumeLockPath, 'wx')
    const original = JSON.parse(readFileSync(path.join(artifacts, groupEvidenceFile), 'utf8'))
    const related = readdirSync(artifacts).filter(name => /^groups-\d{4}-\d{2}-\d{2}T\d{2}-\d{2}-\d{2}-\d{3}Z\.json$/.test(name))
      .map(name => JSON.parse(readFileSync(path.join(artifacts, name), 'utf8')))
    groupResume = stagingGroupResumeFromEvidence(original, { filename: groupEvidenceFile, related })
    result.groupResume = { sourceEvidence: groupEvidenceFile, originalRun: groupResume.run, groupID: groupResume.groupID, localID: groupResume.localID, createProhibited: true }
    save()
  }
  // fake-ui bypasses native denial even if permissions.query reports denied.
  // A permission-recovery run must omit it; unsupported native capture fails
  // honestly rather than being substituted or counted as permission evidence.
  const captureArgs = ['--use-fake-device-for-media-stream', ...(process.env.LINKX_STAGING_DENY_CAPTURE_ONCE === '1' ? [] : ['--use-fake-ui-for-media-stream'])]
  browser = await chromium.launch({ headless: true, executablePath: process.env.LINKX_BROWSER_EXECUTABLE, args: rtcPhase ? captureArgs : [] })
  result.browser = { version: browser.version(), executable: process.env.LINKX_BROWSER_EXECUTABLE }
  for (const record of records) {
    const clientLabel = record.account.slice(-1)
    const context = await browser.newContext({ viewport: { width: 1440, height: 1000 }, locale: 'zh-CN', serviceWorkers: 'block', acceptDownloads: true })
    await context.route('**/*', route => {
      const url = new URL(route.request().url())
      if (['data:', 'blob:'].includes(url.protocol) || url.origin === origin || url.origin === target || url.origin === storageOrigin || (rtcPhase && url.protocol === 'https:' && !url.port && (rtcHttpsHosts.has(url.hostname) || rtcDynamicHost(url.hostname)))) return route.continue()
      result.blockedHosts.push(url.hostname)
      if (rtcPhase && !(url.hostname === 'cn-shanghai-aliyun-cloudauth.oss-cn-shanghai.aliyuncs.com' && url.pathname === '/web_sdk_js/jsvm_all.js')) result.failures.push({ type: 'blocked-unreviewed-call-host', host: url.hostname })
      console.log(JSON.stringify({ blockedHost: url.hostname }))
      return route.abort('blockedbyclient')
    })
    if (rtcPhase) {
      await context.grantPermissions(['camera', 'microphone'], { origin })
      await context.addInitScript(installStagingRTCObserver)
      // Permitted sockets stay entirely native. Only disallowed destinations
      // are intercepted; no proxy or synthetic server for real IM/TRTC traffic.
      await context.routeWebSocket(url => !socketAllowed(url), socket => {
        const url = new URL(socket.url())
        result.blockedHosts.push(url.hostname)
        result.failures.push({ type: 'blocked-websocket-host', host: url.hostname })
        console.log(JSON.stringify({ blockedWebSocketHost: url.hostname }))
        return socket.close({ code: 1008, reason: 'Endpoint requires review' })
      })
    }
    const page = await context.newPage()
    const loggedResponses = new Set()
    page.setDefaultTimeout(15000)
    page.on('requestfailed', request => result.requestFailures.push({ path: new URL(request.url()).pathname, method: request.method(), failure: request.failure()?.errorText }))
    page.on('response', async response => {
      if (response.status() >= 400) { const failure = { status: response.status(), path: new URL(response.url()).pathname }; result.httpErrors.push(failure); console.log(JSON.stringify({ httpError: failure })) }
      if (new URL(response.url()).pathname.startsWith('/front/api/')) {
        const payload = await response.json().catch(() => null)
        const record = { path: new URL(response.url()).pathname, status: response.status(), code: payload?.code, msg_key: payload?.msg_key, dataKeys: payload?.data && typeof payload.data === 'object' ? Object.keys(payload.data) : [] }
        result.businessResponses.push(record)
        if (record.path === '/front/api/call/status' && payload?.code === 0) {
          result.callStatusReadbacks ||= []
          result.callStatusReadbacks.push({ client: clientLabel, status: payload.data?.status, roomName: payload.data?.roomName || '', peerID: payload.data?.peerID || '' })
        }
        const key = `${record.path}:${record.status}:${record.code}`
        if (!loggedResponses.has(key)) { loggedResponses.add(key); console.log(JSON.stringify({ response: record })) }
      }
      if (/^\/(object|third)\//.test(new URL(response.url()).pathname)) {
        const payload = await response.json().catch(() => null)
        console.log(JSON.stringify({ uploadResponse: { path: new URL(response.url()).pathname, status: response.status(), errCode: payload?.errCode, message: safeError(payload?.errMsg), dataKeys: payload?.data && typeof payload.data === 'object' ? Object.keys(payload.data) : [] } }))
      }
    })
    page.on('pageerror', error => { const failure = { type: 'browser-runtime', client: clientLabel, name: error.name, detail: safeError(error.stack) }; result.failures.push(failure); console.log(JSON.stringify(failure)) })
    page.on('console', async message => {
      if (!message.text().startsWith('[IMSDK] Login failed')) return
      const detail = await message.args()[1]?.evaluate(value => ({ name: value?.name, code: value?.code })).catch(() => null)
      result.loginSdkErrors ||= []
      result.loginSdkErrors.push({ client: clientLabel, ...detail })
      console.log(JSON.stringify({ loginSdkError: { client: clientLabel, ...detail } }))
    })
    if (rtcPhase) page.on('console', async message => {
      if (!message.text().startsWith('[Call] initial connection attempt')) return
      const diagnostic = await message.args()[1]?.evaluate(error => ({
        name: String(error?.name || ''), code: Number(error?.code || 0),
        message: String(error?.message || '').replace(/(?:https?|wss?):\/\/[^\s)]+/g, '[URL]').replace(/[A-Za-z0-9+/_=.-]{24,}/g, '[ID]').slice(0, 300),
      })).catch(() => null)
      result.callConnectErrors ||= []
      result.callConnectErrors.push({ client: clientLabel, ...diagnostic })
    })
    page.on('websocket', socket => {
      const url = new URL(socket.url())
      if (!socketAllowed(url) && !rtcPhase) { result.failures.push({ type: 'unexpected-websocket-host', host: url.hostname }); void page.close() }
    })
    clients.push({ context, page, record })
    await page.goto(`${origin}/#/pages/desktop/index`, { waitUntil: 'domcontentloaded', timeout: 60000 })
    await page.locator('#pc-account').fill(record.account)
    await page.locator('#pc-password').fill(record.password)
    await page.getByRole('button', { name: '登录', exact: true }).click()
    console.log(JSON.stringify({ stage: 'login-submitted', account: record.account.slice(-1) }))
    await Promise.race([
      page.locator('.pc-workspace').waitFor({ state: 'visible', timeout: 90000 }),
      page.locator('.pc-login .pc-error').waitFor({ state: 'visible', timeout: 90000 }).then(() => { throw new Error('Login feedback requires investigation') }),
    ])
    const identity = await currentIdentity(page)
    result.identityProbe = identity
    assert.equal(identity.business, record.userID)
    assert.equal(identity.sdk, record.userID)
    assert.equal(identity.ready, true)
    record.password = ''
    report(`real login ${record.account.slice(-1)}`, { matchingBusinessAndSdkOwner: true })
    await shot(page, `login-${record.account.slice(-1)}`)
    if (['chat','files','recovery'].includes(phase)) await observeIncomingMetadata(page)
  }
  if (['chat', 'files', 'recovery'].includes(phase)) {
    const [a, b] = clients
    await openPeer(a, b.record)
    const marker = `LINKX PC真实验收 ${run}`
    await a.page.getByRole('textbox', { name: '消息内容', exact: true }).fill(marker)
    await a.page.locator('.composer .send-button').click()
    const sent = a.page.locator('.message-row').filter({ hasText: marker })
    await sent.locator('.message-delivery').filter({ hasText: /已发送|已读/ }).waitFor({ timeout: 60000 })
    await openPeer(b, a.record)
    await b.page.locator('.message-row:not(.self)').filter({ hasText: marker }).waitFor({ timeout: 60000 })
    assert.equal(await b.page.locator('.message-row:not(.self)').filter({ hasText: marker }).count(), 1)
    report('actual text delivered once from A to independent B')
    await shot(b.page, 'text-received')
    if (phase === 'files' || phase === 'recovery') {
      for (const size of phase === 'recovery' ? [1024] : [1024, 262144, 1048576]) {
        await a.page.bringToFront()
        const buffer = randomBytes(size), name = `linkx-pc-${run}-${size}.bin`, expected = createHash('sha256').update(buffer).digest('hex')
        const started = Date.now()
        const timings = {}
        let faultCount = 0, failedID = ''
        const fault = async route => {
          if (route.request().method() === 'PUT') { faultCount++; return route.abort('failed') }
          return route.fallback()
        }
        if (phase === 'recovery') await a.context.route(`${storageOrigin}/**`, fault)
        console.log(JSON.stringify({ stage: 'file-first-send', bytes: size }))
        await a.page.locator('input[type=file]:not([accept])').setInputFiles({ name, mimeType: 'application/octet-stream', buffer })
        await a.page.locator('.pending-file').filter({ hasText: name }).waitFor()
        timings.selectionReadyMs = Date.now() - started
        await a.page.locator('.composer .send-button').click()
        const row = a.page.locator('.message-row').filter({ hasText: name })
        if (phase === 'recovery') {
          await row.locator('.message-delivery').filter({ hasText: /发送失败|送达待确认/ }).waitFor({ timeout: 120000 })
          assert.ok(faultCount > 0, 'A real upload request must be interrupted')
          failedID = await row.getAttribute('data-message-id')
          assert.ok(failedID, 'Retried bubble must have its original stable identifier')
          assert.equal(await b.page.locator('.message-row:not(.self)').filter({ hasText: name }).count(), 0)
          await a.context.unroute(`${storageOrigin}/**`, fault)
          await row.getByRole('button', { name: '重试', exact: true }).click()
          const confirmation = a.page.locator('.uni-modal').filter({ hasText: '重新发送这条消息？' })
          await confirmation.waitFor({ state: 'visible' })
          await confirmation.locator('.uni-modal__btn_primary').filter({ hasText: '重试' }).click()
          await row.locator('.message-delivery').filter({ hasText: /发送失败|送达待确认/ }).waitFor({ state: 'hidden' })
        }
        await Promise.race([
          row.locator('.message-delivery').filter({ hasText: /已发送|已读/ }).waitFor({ timeout: 120000 }),
          row.locator('.message-delivery').filter({ hasText: /发送失败|送达待确认/ }).waitFor({ timeout: 120000 }).then(() => { throw new Error('FILE_FIRST_SEND_FAILED') }),
        ])
        timings.senderAckMs = Date.now() - started
        await b.page.bringToFront()
        const received = b.page.locator('.message-row:not(.self)').filter({ hasText: name })
        await received.waitFor({ timeout: 60000 })
        timings.receiverRenderedMs = Date.now() - started
        assert.equal(await received.count(), 1)
        if (phase === 'recovery') {
          assert.equal(await row.count(), 1)
          assert.equal(await row.getAttribute('data-message-id'), failedID)
          assert.equal(await received.getAttribute('data-message-id'), failedID)
        }
        const href = await received.locator('.file-card').getAttribute('href')
        const url = new URL(href, origin)
        assert.ok([origin, target, storageOrigin].includes(url.origin), 'Unexpected file host; manual scope review required')
        let downloadURL = url, download
        for (let redirects = 0; redirects <= 3; redirects++) {
          assert.ok([origin, target, storageOrigin].includes(downloadURL.origin) && !downloadURL.username && !downloadURL.password, 'Unexpected file redirect target')
          download = await b.context.request.get(downloadURL.href, { timeout: 120000, maxRedirects: 0 })
          if (![301, 302, 303, 307, 308].includes(download.status())) break
          const location = download.headers().location
          assert.ok(location && redirects < 3, 'Missing or excessive file redirects')
          downloadURL = new URL(location, downloadURL)
        }
        assert.equal(download.status(), 200)
        timings.downloadResponseMs = Date.now() - started
        const actual = createHash('sha256').update(await download.body()).digest('hex')
        timings.downloadCompleteMs = Date.now() - started
        assert.equal(actual, expected)
        report(phase === 'recovery' ? 'real upload interruption followed by explicit original-ID retry delivered once' : 'file first-send delivered and recipient download matches', { bytes: size, elapsedMs: Date.now() - started, timings, sha256: actual, manualRetries: phase === 'recovery' ? 1 : 0, injectedUploadFailures: faultCount })
      }
      await shot(b.page, 'files-received')
    }
  }
  if (phase === 'meetings') {
    const resumeID = process.env.LINKX_STAGING_RESUME_MEETING
    assert.ok(!resumeID || process.env.LINKX_STAGING_RESUME_RUN, 'A resumed appointment requires its original exact run marker')
    result.meetings = await runStagingMeetings({ a: clients[0], b: clients[1], report, shot, run: resumeID ? process.env.LINKX_STAGING_RESUME_RUN : run, resume: resumeID ? { meetingID: resumeID } : undefined })
  }
  if (phase === 'readonly') result.readonly = await runStagingReadonly({ a: clients[0], b: clients[1], report, shot, run })
  if (phase === 'groups') result.groups = await runStagingGroups({ a: clients[0], b: clients[1], report, shot, run: groupResume?.run || run, resume: groupResume })
  if (phase === 'call-cleanup') {
    // Maintenance only, never evidence of a working hang-up UI. The exact room
    // must come from our own recorded successful initiate ACK, not caller input.
    const previous = process.env.LINKX_STAGING_CLEANUP_EVIDENCE || ''
    assert.match(previous, /^call-\d{4}-\d{2}-\d{2}T[\d-Z]+\.json$/)
    const evidence = JSON.parse(readFileSync(path.join(artifacts, previous), 'utf8'))
    const roomName = evidence.call?.createdRoomName
    assert.equal(evidence.environment, target)
    assert.equal(evidence.phase, 'call')
    assert.equal(evidence.call?.writes?.initiate, 1)
    assert.match(roomName || '', /^call_user_ec09888ce1786563_user_e3ad4446be1a8eec_\d{13}$/)
    for (const [index, client] of clients.entries()) {
      assert.deepEqual(await currentIdentity(client.page), { business: client.record.userID, sdk: client.record.userID, ready: true })
      const status = await client.page.evaluate(async () => (await import('/api/call.js')).getCallStatus())
      assert.equal(status.code, 0)
      if (status.data?.status !== 'idle') {
        assert.equal(status.data?.roomName, roomName)
        assert.equal(status.data?.peerID, clients[1-index].record.userID)
      }
    }
    const cleanup = await clients[0].page.evaluate(async expected => {
      const api = await import('/api/call.js')
      const status = await api.getCallStatus()
      if (status.code !== 0) throw new Error('Cleanup status unavailable')
      if (status.data?.status === 'idle') return { alreadyIdle: true }
      if (status.data?.roomName !== expected.roomName || status.data?.peerID !== expected.peer) throw new Error('Cleanup ownership changed')
      const ended = await api.endCall(expected.roomName)
      if (ended.code !== 0) throw new Error('Exact test-call cleanup failed')
      return { acknowledged: true }
    }, { roomName, peer: clients[1].record.userID })
    for (const client of clients) {
      const status = await client.page.evaluate(async () => (await import('/api/call.js')).getCallStatus())
      assert.equal(status.code, 0); assert.equal(status.data?.status, 'idle')
    }
    report('previous owned staging call cleaned through existing API; both status readbacks idle', { ...cleanup, uiAcceptance: false, sourceEvidence: previous })
  }
  if (phase === 'call') result.call = await runStagingCall({ a: clients[0], b: clients[1], report, shot, run, openPeer })
  if (phase === 'call-expiry') result.call = await runStagingCallExpiry({ a: clients[0], b: clients[1], report, shot, run, openPeer })
  assert.equal(result.failures.length, 0, 'Browser runtime errors must not be accepted')
  result.passed = (!result.call || result.call.status === 'passed') && (!result.groups || result.groups.status === 'passed')
  if (!result.passed) process.exitCode = 1
} catch (error) {
  result.passed = false
  // Do not print raw SDK/network errors, locators containing credentials or URLs.
  result.failures.push({ type: 'test-step', name: error.name, detail: safeError(error.message), stage: result.checks.at(-1)?.name || 'before-login' })
  console.log(JSON.stringify({ failed: true, phase, errorType: error.name, detail: safeError(error.message), lastPassed: result.checks.at(-1)?.name || null }))
  for (let i = 0; i < clients.length; i++) {
    if (clients[i].page.isClosed()) continue
    if (await clients[i].page.locator('#pc-password').count()) await clients[i].page.locator('#pc-password').fill('').catch(() => {})
    await shot(clients[i].page, `failure-${i}`).catch(() => {})
    if (['chat','files','recovery'].includes(phase)) result.failures.push({client:i,chatDiagnostic:await chatDiagnostic(clients[i].page).catch(()=>({unavailable:true}))})
    const feedback = await clients[i].page.locator('.pc-error,.pc-session-state p,.send-error,.message-failure').allTextContents().catch(() => [])
    result.failures.push({ client: i, userFeedback: feedback.map(t => t.replace(/(?:https?|wss?):\/\/\S+/g, '[URL]').slice(0, 200)) })
  }
  process.exitCode = 1
} finally {
  for (const record of records) record.password = ''
  save()
  await browser?.close()
  if (groupResumeLock !== null) { closeSync(groupResumeLock); unlinkSync(groupResumeLockPath) }
  console.log(JSON.stringify({ evidence: path.join('dist/desktop-staging-verification', `${phase}-${run}.json`), passed: result.passed, httpErrors: result.httpErrors, blockedHosts: [...new Set(result.blockedHosts)] }))
}
