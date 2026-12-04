import assert from 'node:assert/strict'
import { createServer } from 'node:http'
import { existsSync, mkdirSync, readFileSync, writeFileSync } from 'node:fs'
import path from 'node:path'
import { fileURLToPath, pathToFileURL } from 'node:url'
import { createDesktopCompiler, desktopStylesPlugin, nativeControlStyles } from '../build/native-controls.mjs'

// Offline, synthetic UI verification: compile the original meeting SFC and
// service, but never import authentication, an HTTP client or a real IM SDK.
const frontend = fileURLToPath(new URL('../../', import.meta.url))
const artifacts = path.join(frontend, 'dist/desktop-verification')
const filename = path.join(frontend, 'desktop/components/DesktopMeetings.vue')
const scope = 'data-v-meetings-browser-fixture'
const compiler = createDesktopCompiler()
const transformed = desktopStylesPlugin().transform(readFileSync(filename, 'utf8'), filename)
assert.ok(transformed)
const { descriptor, errors } = compiler.parse(transformed.code, { filename })
assert.deepEqual(errors, [])
const imports = new Map([
  ['vue', 'vue'],
  ['../../api/request.js', '/fixtures/request.js'],
  ['../services/desktopMediaBusiness.js', '/fixtures/media-business.js'],
  ['./DesktopMeetingAccess.vue', '/fixtures/access-component.js'],
  ['../../utils/storage.js', '/fixtures/storage.js'],
  ['../../composables/useIMSDK.js', '/fixtures/sdk.js'],
  ['../../config/constants.js', '/constants.js'],
  ['../services/desktopMeetings.js', '/meetings-service.js'],
])
const component = compiler.compileScript(descriptor, { id: scope, inlineTemplate: true }).content.replace(/\bfrom\s+(['"])([^'"]+)\1/g, (_match, _quote, specifier) => {
  assert.ok(imports.has(specifier), `Unexpected application dependency: ${specifier}`)
  return `from ${JSON.stringify(imports.get(specifier))}`
})
const componentCss = descriptor.styles.map(style => {
  const result = compiler.compileStyle({ source: style.content, filename, id: scope, scoped: style.scoped })
  assert.deepEqual(result.errors, [])
  return result.code
}).join('\n')
const dataModule = String.raw`
export const owner='9000001';
export const scheduled={meeting_id:'701',meeting_code:'123456789',creator_id:owner,title:'产品对齐（合成预约）',status:'scheduled',created_mode:'scheduled',scheduled_start_at:'2030-08-12 15:00:00',max_participants:80,scheduled_duration_minutes:60};
export const freshScheduled={...scheduled,title:'产品对齐（已更新合成预约）',scheduled_start_at:'2030-08-12 15:30:00',meeting_password:'fixture-only'};
export const rooms=[scheduled,{meeting_id:'702',meeting_code:'234567891',creator_id:owner,title:'团队协作（合成进行中）',status:'active',started_at:'2030-08-12 09:00:00'},{meeting_id:'703',meeting_code:'345678912',creator_id:'9000002',title:'用于检查桌面长标题自动换行而不会挤压会议操作按钮的合成日程',status:'scheduled',created_mode:'scheduled',scheduled_start_at:'2030-08-13 10:00:00'}];
export const history=[{meeting_id:'704',meeting_code:'456789123',creator_id:owner,title:'上周复盘（合成历史）',status:'ended',started_at:'2030-08-05 10:00:00'},{meeting_id:'705',meeting_code:'567891234',creator_id:owner,title:'已撤销日程（合成历史）',status:'cancelled',scheduled_start_at:'2030-08-06 11:00:00'}];
export const envelope=data=>({code:0,data:structuredClone(data)});
export function record(kind,data=''){window.__meetingFixture.calls.push({kind,data});}
export function denyWrite(){window.__meetingFixture.writeAttempts++;throw new Error('Offline fixture forbids mutation');}
`
const requestModule = String.raw`
import {rooms,history,freshScheduled,envelope,record,denyWrite} from '/fixtures/data.js';
export async function get(url,params={}){
  record('business-read',{url,params});
  if(url==='/front/api/meeting/config')return envelope({permissions:{can_start:1,can_join:1,can_schedule:1,can_invite:1}});
  if(url==='/front/api/meeting/my-rooms')return envelope({data:rooms,total:rooms.length,last_page:1});
  if(url==='/front/api/meeting/records')return envelope({data:history,total:history.length,last_page:1});
  if(url==='/front/api/meeting/status'){
    const found=params.meeting_code===freshScheduled.meeting_code?freshScheduled:rooms.find(row=>row.meeting_code===params.meeting_code);
    if(found)return envelope(found);
  }
  throw new Error('Unexpected fixture read');
}
export const post=denyWrite;
`
const sdkModule = String.raw`
import {owner,envelope,record,denyWrite} from '/fixtures/data.js';
export const getLoginUserIDSync=()=>owner,isIMSessionReady=()=>true;
export const getFriendList=async()=>{record('sdk-read','friends');return envelope([{friendUserID:'fixture-friend',nickname:'协作好友（合成）'}]);};
export const getJoinedGroupList=async()=>{record('sdk-read','groups');return envelope([{groupID:'fixture-group',groupName:'项目群（合成）'}]);};
export const getOneConversation=denyWrite,createCustomMessage=denyWrite,sendMessage=denyWrite;
`
const modules = new Map([
  ['/meetings-component.js', component],
  ['/meetings-service.js', readFileSync(path.join(frontend, 'desktop/services/desktopMeetings.js'), 'utf8')],
  ['/constants.js', readFileSync(path.join(frontend, 'config/constants.js'), 'utf8')],
  ['/__vue.js', readFileSync(path.join(frontend, 'node_modules/vue/dist/vue.runtime.esm-browser.prod.js'), 'utf8')],
  ['/fixtures/data.js', dataModule],
  ['/fixtures/request.js', requestModule],
  ['/fixtures/media-business.js', "import {get,post} from '/fixtures/request.js'; export const createDesktopMediaBusiness=()=>({get,post,dispose(){}});"],
  ['/fixtures/access-component.js', "export default {template:'<div></div>'};"],
  ['/fixtures/sdk.js', sdkModule],
  ['/fixtures/storage.js', "export const getIMUserID=()=> '9000001',getAuthSessionID=()=> 'fixture-session',getUserInfo=()=>({nickname:'离线验证用户（合成）'});"],
])
const html = `<!doctype html><html lang="zh-CN"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><title>离线会议界面验证</title><script type="importmap">{"imports":{"vue":"/__vue.js"}}</script><link rel="stylesheet" href="/styles/linkx.css"><link rel="stylesheet" href="/desktop.css"><link rel="stylesheet" href="/meetings.css"><style>html,body{margin:0;height:100%;overflow:hidden}.fixture-label{height:36px;padding:7px 20px;box-sizing:border-box;color:#6b7280;background:#f5f6f8;border-bottom:1px solid #e5e7eb;font:12px var(--linkx-font-sans)}#app{min-height:0;height:calc(100dvh - 36px)}.fixture-workspace{height:100%;width:100%}</style></head><body><div class="fixture-label">离线会议 UI 验证 · 合成数据 · 不登录 / 不写入 / 不调用媒体</div><div id="app"></div><script type="module">import{createApp,h}from'vue';import Meetings from'/meetings-component.js';Meetings.__scopeId=${JSON.stringify(scope)};createApp({render:()=>h('main',{class:'pc-workspace fixture-workspace'},[h(Meetings,{active:true,onNavigate:value=>window.__meetingFixture.navigations.push(value)})])}).mount('#app');</script></body></html>`
const mime = { '.css': 'text/css', '.js': 'text/javascript', '.png': 'image/png', '.svg': 'image/svg+xml', '.woff2': 'font/woff2' }
const server = createServer((request, response) => {
  const pathname = new URL(request.url, 'http://127.0.0.1').pathname
  if (pathname === '/') { response.setHeader('Content-Type', 'text/html; charset=utf-8'); response.end(html); return }
  if (modules.has(pathname)) { response.setHeader('Content-Type', 'text/javascript'); response.end(modules.get(pathname)); return }
  if (pathname === '/meetings.css' || pathname === '/desktop.css') {
    response.setHeader('Content-Type', 'text/css')
    response.end(pathname === '/meetings.css' ? componentCss : nativeControlStyles(readFileSync(path.join(frontend, 'desktop/desktop.css'), 'utf8')))
    return
  }
  if (/^\/(static\/(fonts|icons)\/|styles\/)/.test(pathname)) {
    const file = path.resolve(frontend, `.${decodeURIComponent(pathname)}`)
    const relative = path.relative(frontend, file)
    if (!relative.startsWith('..') && !path.isAbsolute(relative) && existsSync(file)) {
      response.setHeader('Content-Type', mime[path.extname(file)] || 'application/octet-stream'); response.end(readFileSync(file)); return
    }
  }
  response.writeHead(404); response.end()
})
await new Promise(resolve => server.listen(0, '127.0.0.1', resolve))
const origin = `http://127.0.0.1:${server.address().port}`
let browser
const results = [], screenshots = [], browserErrors = [], blockedRequests = [], findings = []
mkdirSync(artifacts, { recursive: true })
async function screenshot(page, name) {
  const filename = path.join(artifacts, `meetings-fixture-${name}.png`)
  await page.screenshot({ path: filename, fullPage: true })
  screenshots.push(path.relative(frontend, filename))
}
async function expectLayout(page, width) {
  const metrics = await page.evaluate(() => ({
    viewport: innerWidth, page: document.documentElement.scrollWidth,
    panel: document.querySelector('.pc-meetings').getBoundingClientRect().width,
    panelOverflow: document.querySelector('.pc-meetings').scrollWidth - document.querySelector('.pc-meetings').clientWidth,
    dialogs: [...document.querySelectorAll('.meeting-dialog')].map(element => ({ width: element.getBoundingClientRect().width, overflow: element.scrollWidth - element.clientWidth })),
    rows: [...document.querySelectorAll('.meeting-row')].map(row => { const main=row.querySelector('.row-main').getBoundingClientRect(), actions=row.querySelector('.row-actions').getBoundingClientRect(); return { right:main.right, left:actions.left } }),
  }))
  assert.ok(metrics.page <= metrics.viewport + 1, `Document overflow: ${JSON.stringify(metrics)}`)
  assert.equal(Math.round(metrics.panel), width)
  assert.ok(metrics.panelOverflow <= 1, `Meeting workspace overflow at ${width}`)
  for (const dialog of metrics.dialogs) assert.ok(dialog.width <= 480 && dialog.overflow <= 1, `Dialog layout: ${JSON.stringify(dialog)}`)
  for (const row of metrics.rows) assert.ok(row.right <= row.left, `Title must not overlap actions: ${JSON.stringify(row)}`)
}
async function expectFocusTrap(page) {
  const dialog = page.getByRole('dialog')
  const targets = dialog.locator('button:not([disabled]), input:not([disabled]), textarea:not([disabled]), select:not([disabled]), a[href], [tabindex="0"]')
  await targets.first().focus()
  await page.keyboard.press('Shift+Tab')
  assert.ok(await targets.last().evaluate(element => document.activeElement === element), 'Shift+Tab wraps to last dialog control')
  await page.keyboard.press('Tab')
  assert.ok(await targets.first().evaluate(element => document.activeElement === element), 'Tab wraps to first dialog control')
}
async function expectReturnedFocus(page, expected, name) {
  const focus = await page.evaluate(() => { const element=document.activeElement; return { tag:element?.tagName, label:element?.tagName === 'BODY' ? '' : element?.textContent?.trim().slice(0, 80), visible:!!element?.getClientRects().length } })
  if (!focus.visible || !await expected.evaluate(element => document.activeElement === element)) findings.push(`${name}: closing dialog did not restore the original row summary (${JSON.stringify(focus)})`)
}
try {
  const modulePath = process.env.LINKX_BROWSER_MODULE
  const { chromium } = await import(modulePath ? pathToFileURL(modulePath).href : 'playwright-core')
  browser = await chromium.launch({ headless: true, ...(process.env.LINKX_BROWSER_EXECUTABLE ? { executablePath: process.env.LINKX_BROWSER_EXECUTABLE } : {}) })
  const context = await browser.newContext({ viewport: { width: 1440, height: 960 }, locale: 'zh-CN', timezoneId: 'Asia/Hong_Kong', serviceWorkers: 'block' })
  await context.route('**/*', route => {
    const url = new URL(route.request().url())
    if (url.origin !== origin || /^\/(front|auth|user|msg|group|friend|conversation|manager|object|jssdk)(\/|$)/.test(url.pathname)) {
      blockedRequests.push({ host: url.hostname, path: url.pathname }); return route.abort('blockedbyclient')
    }
    return route.continue()
  })
  await context.addInitScript(() => {
    window.__meetingFixture = { calls: [], writeAttempts: 0, clipboard: [], mediaAttempts: 0, transportAttempts: 0, navigations: [] }
    Object.defineProperty(navigator, 'clipboard', { configurable: true, value: { writeText: async text => { window.__meetingFixture.clipboard.push(String(text)) } } })
    const denyMedia = () => { window.__meetingFixture.mediaAttempts++; throw new Error('Offline fixture forbids media access') }
    Object.defineProperty(navigator, 'mediaDevices', { configurable: true, value: { getUserMedia: denyMedia, getDisplayMedia: denyMedia, enumerateDevices: denyMedia } })
    const denyTransport = class { constructor() { window.__meetingFixture.transportAttempts++; throw new Error('Offline fixture forbids network/media transport') } }
    window.WebSocket = denyTransport; window.EventSource = denyTransport; window.RTCPeerConnection = denyTransport
  })
  const page = await context.newPage()
  page.on('pageerror', error => { browserErrors.push(error.message); console.error(`Fixture page error: ${error.message}`) })
  for (const width of [1440, 1024]) {
    await page.setViewportSize({ width, height: 960 })
    await page.goto(origin, { waitUntil: 'networkidle' })
    assert.deepEqual(browserErrors, [], 'Original fixture should mount without module/runtime errors')
    await page.locator('.meeting-row').first().waitFor()
    await page.evaluate(() => document.fonts.ready)
    assert.equal(await page.locator('.meeting-row').count(), 3)
    assert.equal(await page.locator('.pc-meetings uni-button,.pc-meetings uni-input,.pc-meetings uni-form').count(), 0)
    assert.match(await page.locator('.meeting-row').first().textContent(), /团队协作（合成进行中）/)
    await expectLayout(page, width)
    await screenshot(page, `agenda-${width}`)

    await page.getByRole('button', { name: '参与记录', exact: true }).click()
    await page.getByRole('heading', { name: '上周复盘（合成历史）', exact: true }).waitFor()
    assert.equal(await page.locator('.meeting-row').count(), 2)
    assert.equal(await page.locator('.meeting-row').getByRole('button', { name: '进入', exact: true }).count(), 0)
    assert.equal(await page.locator('.meeting-row').getByRole('button', { name: '邀请', exact: true }).count(), 0)
    await screenshot(page, `history-${width}`)
    await page.getByRole('button', { name: '我的会议', exact: true }).click()
    await page.getByRole('heading', { name: '产品对齐（合成预约）', exact: true }).waitFor()

    const scheduleTrigger = page.getByRole('button', { name: '预约会议', exact: true })
    await scheduleTrigger.click()
    let dialog = page.getByRole('dialog')
    await dialog.waitFor()
    assert.equal(await dialog.getByLabel('会议主题', { exact: true }).inputValue(), '快速会议')
    assert.equal(await dialog.getByLabel('会议主题', { exact: true }).evaluate(element => document.activeElement === element), true)
    await dialog.getByLabel('会议主题', { exact: true }).fill('离线合成预约 · 不提交')
    await dialog.locator('input[type="datetime-local"]').fill('2030-08-12T16:00')
    await dialog.locator('input[type="password"]').fill('fixture-local')
    await expectLayout(page, width)
    await expectFocusTrap(page)
    await screenshot(page, `schedule-form-${width}`)
    await page.keyboard.press('Escape')
    await dialog.waitFor({ state: 'hidden' })
    assert.equal(await scheduleTrigger.evaluate(element => document.activeElement === element), true)

    const scheduledRow = page.locator('.meeting-row').filter({ hasText: '产品对齐（合成预约）' })
    await scheduledRow.locator('summary').click()
    await scheduledRow.getByRole('button', { name: '修改预约', exact: true }).click()
    dialog = page.getByRole('dialog')
    await dialog.waitFor()
    assert.equal(await dialog.getByLabel('会议主题', { exact: true }).inputValue(), '产品对齐（已更新合成预约）', 'Editing must use refreshed status, not stale list values')
    assert.equal(await dialog.locator('input[type="datetime-local"]').inputValue(), '2030-08-12T15:30')
    assert.equal(await dialog.locator('input[type="password"]').count(), 0)
    assert.match(await dialog.textContent(), /会议号和原密码保持不变/)
    await expectFocusTrap(page)
    await screenshot(page, `edit-form-${width}`)
    await page.keyboard.press('Escape')
    await dialog.waitFor({ state: 'hidden' })
    await expectReturnedFocus(page, scheduledRow.locator('summary'), `${width}px edit`)

    await scheduledRow.locator('summary').click()
    await scheduledRow.getByRole('button', { name: '取消预约', exact: true }).click()
    dialog = page.getByRole('dialog')
    await dialog.waitFor()
    assert.match(await dialog.textContent(), /已分享的邀请将无法继续进入/)
    await expectFocusTrap(page)
    await screenshot(page, `cancel-confirmation-${width}`)
    // Intentionally retain the reservation: never press the destructive button.
    await dialog.getByRole('button', { name: '保留预约', exact: true }).click()
    await dialog.waitFor({ state: 'hidden' })
    await expectReturnedFocus(page, scheduledRow.locator('summary'), `${width}px cancel`)

    const inviteTrigger = scheduledRow.getByRole('button', { name: '邀请', exact: true })
    await inviteTrigger.click()
    dialog = page.getByRole('dialog')
    await dialog.waitFor()
    const invitation = await dialog.locator('.invitation-text').textContent()
    assert.match(invitation, /产品对齐（已更新合成预约）/)
    assert.match(invitation, /2030\/08\/12 15:30（北京时间 UTC\+8）/)
    assert.match(invitation, /会议号：123456789/)
    assert.match(invitation, /入会密码：fixture-only/)
    assert.match(invitation, /粘贴会议号或完整邀请/)
    await expectFocusTrap(page)
    await dialog.getByRole('button', { name: '复制完整邀请', exact: true }).click()
    await dialog.getByText('邀请信息已复制，可粘贴分享', { exact: true }).waitFor()
    assert.equal(await page.evaluate(() => window.__meetingFixture.clipboard.at(-1)), invitation, 'Clipboard is an in-memory spy, not the system clipboard')
    await screenshot(page, `invitation-${width}`)
    await dialog.getByRole('button', { name: '发送给好友或群', exact: true }).click()
    await dialog.locator('.recipients li').first().waitFor()
    assert.equal(await dialog.locator('.recipients li').count(), 2)
    await dialog.getByPlaceholder('搜索好友或群名称').fill('项目')
    assert.equal(await dialog.locator('.recipients li').count(), 1)
    await dialog.locator('.recipients li button').click()
    await dialog.getByRole('button', { name: '确认发送', exact: true }).waitFor()
    await expectFocusTrap(page)
    await expectLayout(page, width)
    await screenshot(page, `recipient-selection-${width}`)
    // Selecting is local UI state only; do not confirm/send any invitation.
    await page.keyboard.press('Escape')
    await dialog.waitFor({ state: 'hidden' })
    assert.equal(await inviteTrigger.evaluate(element => document.activeElement === element), true)

    const state = await page.evaluate(() => window.__meetingFixture)
    assert.equal(state.writeAttempts, 0)
    assert.equal(state.mediaAttempts, 0)
    assert.equal(state.transportAttempts, 0)
    assert.deepEqual(state.navigations, [])
    assert.ok(state.calls.some(call => call.data?.url === '/front/api/meeting/status'))
    results.push(`${width}px: real SFC/native DOM, agenda/history, schedule fields, fresh edit values, cancel-and-retain, refreshed invitation, memory-only copy/recipient filtering, focus trap/Escape, no writes/media/network`)
  }
  assert.deepEqual(browserErrors, [])
  assert.deepEqual(blockedRequests, [], 'The fixture must not even attempt backend/external network access')
  writeFileSync(path.join(artifacts, 'meetings-fixture-results.json'), JSON.stringify({ scope: 'isolated offline real-component UI fixture; synthetic data only; NOT real-login/API/SDK/media acceptance', results, screenshots, browserErrors, findings, externalRequestsBlocked: blockedRequests.length, writeAttempts: 0, mediaAttempts: 0 }, null, 2))
  console.log(`Evidence: ${path.relative(frontend, artifacts)} (meetings-fixture-*)`)
  assert.deepEqual(findings, [], 'The same row summary must regain focus after menu-triggered dialogs close')
  results.forEach(result => console.log(`PASS ${result}`))
} finally {
  if (browser) await browser.close()
  await new Promise(resolve => server.close(resolve))
}
