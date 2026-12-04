import assert from 'node:assert/strict'
import { createServer } from 'node:http'
import { existsSync, mkdirSync, readFileSync, writeFileSync } from 'node:fs'
import path from 'node:path'
import { fileURLToPath, pathToFileURL } from 'node:url'
import { createDesktopCompiler, desktopStylesPlugin, nativeControlStyles } from '../build/native-controls.mjs'

// Mount the original SFC, not a copied template. Every application import is
// replaced by an explicit in-memory fixture, except the real contacts adapter.
// No login, business backend, SDK transport, saved profile or real mutation.
const frontend = fileURLToPath(new URL('../../', import.meta.url))
const artifacts = path.join(frontend, 'dist/desktop-verification')
const filename = path.join(frontend, 'desktop/components/DesktopContacts.vue')
const compiler = createDesktopCompiler()
const scope = 'data-v-contacts-browser-fixture'
const transformed = desktopStylesPlugin().transform(readFileSync(filename, 'utf8'), filename)
assert.ok(transformed, 'Compile the original SFC through the production desktop style preprocessor')
const { descriptor, errors } = compiler.parse(transformed.code, { filename })
assert.deepEqual(errors, [])
const imports = new Map([
  ['vue', 'vue'],
  ['../../composables/useIMSDK.js', '/fixtures/sdk.js'],
  ['../../api/request.js', '/fixtures/request.js'],
  ['../../api/openim.js', '/fixtures/membership.js'],
  ['../../store/contact.js', '/fixtures/stores.js'],
  ['../../store/conversation.js', '/fixtures/stores.js'],
  ['../../store/user.js', '/fixtures/stores.js'],
  ['../../utils/storage.js', '/fixtures/storage.js'],
  ['../services/desktopContacts.js', '/contacts-service.js'],
  ['./DesktopContactManager.vue', '/manager-component.js'],
  ['../services/desktopContactManagement.js', '/manager-service.js'],
  ['../services/desktopBusiness.js', '/fixtures/business.js'],
  ['../../config/index.js', '/fixtures/config.js'],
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
const managerFilename = path.join(frontend, 'desktop/components/DesktopContactManager.vue')
const managerScope = 'data-v-manager-browser-fixture'
const managerSource = desktopStylesPlugin().transform(readFileSync(managerFilename, 'utf8'), managerFilename)
const managerDescriptor = compiler.parse(managerSource.code, { filename: managerFilename }).descriptor
const managerComponent = compiler.compileScript(managerDescriptor, { id: managerScope, inlineTemplate: true }).content.replace(/\bfrom\s+(['"])([^'"]+)\1/g, (_match, _quote, specifier) => {
  assert.ok(imports.has(specifier), `Unexpected management dependency: ${specifier}`)
  return `from ${JSON.stringify(imports.get(specifier))}`
}).replace('export default ', 'const __manager = ') + `\n__manager.__scopeId=${JSON.stringify(managerScope)};export default __manager;`
const managerCss = managerDescriptor.styles.map(style => compiler.compileStyle({ source: style.content, filename: managerFilename, id: managerScope, scoped: style.scoped }).code).join('\n')

const dataModule = String.raw`
export const friends = Array.from({length: 24}, (_, index) => ({friendUserID:'fixture-friend-'+index,nickname:index===1?'设计讨论（合成）':'测试联系人'+String(index+1).padStart(2,'0'),remark:index===0?'产品协作（合成）':index===2?'用于验证超长好友备注不会挤压布局的合成联系人名称':'',signature:'离线界面验证 · 合成资料'}));
export const groups = [{groupID:'fixture-group-a',groupName:'项目讨论（合成）',memberCount:28,notification:'此群为离线界面测试合成数据。\n不连接真实群聊，不发送任何消息。'},{groupID:'fixture-group-b',groupName:'学习交流（合成）',memberCount:12}];
export const blacks = [{userID:'fixture-blocked',nickname:'屏蔽联系人（合成）'}];
export const envelope = data => ({errCode:0,data:structuredClone(data)});
export function record(kind, data='') { window.__contactFixture.calls.push({kind,data}); }
export function denyWrite() { window.__contactFixture.writeAttempts++; throw new Error('Offline fixture forbids mutation'); }
`
const sdkModule = `
import {friends,groups,blacks,envelope,record,denyWrite} from '/fixtures/data.js';
export const isIMSessionReady = () => true;
export const getFriendList = async () => {record('friends');return envelope([...friends,{friendUserID:'fixture-hidden',nickname:'隐藏联系人'}]);};
export const getJoinedGroupList = async () => {record('groups');return envelope(groups);};
export const getBlackList = async () => {record('blacklist');return envelope(blacks);};
export const IMSDK = {getFriendListPage:async({offset,count})=>{record('friends',{offset,count});return envelope([...friends,{friendUserID:'fixture-hidden',nickname:'隐藏联系人'}].slice(offset,offset+count));},getJoinedGroupListPage:async({offset,count})=>{record('groups',{offset,count});return envelope(groups.slice(offset,offset+count));},getBlackList:async({offset,count})=>{record('blacklist',{offset,count});return envelope(blacks.slice(offset,offset+count));}};
export const getSpecifiedGroupsInfo = async ids => envelope(groups.filter(item=>ids.includes(item.groupID)));
export const checkFriend = async ids => envelope(ids.map(userID=>({userID,result:friends.some(item=>item.friendUserID===userID)?1:0})));
export const getFriendApplicationListAsApplicant = async () => envelope([]);
export const getFriendApplicationListAsRecipient = async () => envelope([{fromUserID:'fixture-applicant',toUserID:'fixture-owner',fromNickname:'申请好友（合成）',reqMsg:'离线测试申请理由',handleResult:0,createTime:1770000000}]);
export const getGroupApplicationListAsRecipient = async () => envelope([{groupID:'fixture-group-a',userID:'fixture-applicant',nickname:'申请入群（合成）',groupName:'项目讨论（合成）',reqMsg:'离线测试入群理由',handleResult:0,reqTime:1770000000}]);
export const getGroupApplicationListAsApplicant = async () => envelope([]);
export const getOneConversation = async ({sourceID,sessionType}) => envelope({conversationID:'fixture-conversation',conversationType:sessionType,...(sessionType===3?{groupID:sourceID}:{userID:sourceID})});
export const addFriend=denyWrite,deleteFriend=denyWrite,addBlack=denyWrite,removeBlack=denyWrite,joinGroup=denyWrite;
`
const requestModule = `
import {friends,blacks,record,denyWrite} from '/fixtures/data.js';
export async function get(url,params) {
  record('business-read',url);
  if(url==='/front/api/user/info') {const person=[...friends,...blacks].find(item=>(item.friendUserID||item.userID)===params.user_id); if(!person) throw new Error('Fixture profile not found');return {code:0,data:{nickname:person.nickname,registration_no_masked:'123****890',signature:'此处为合成资料，仅用于离线浏览器界面验证。',presence:{visible:true,is_online:false}}};}
  if(url==='/front/api/user/search') return {code:0,data:{data:[]}};
  if(url==='/front/api/group/detail') return {code:0,data:{group_id:params.group_id,name:'项目讨论（合成）',join_approval:1}};
  if(url==='/front/api/group/members') return {code:0,data:{current_page:params.page,last_page:1,total:3,member_friend_add_disabled:0,data:[{im_user_id:'fixture-owner',role:1,group_nickname:'我的群昵称',display_name:'合成群主',allows_group_profile_entry:1},{im_user_id:'fixture-friend-0',role:2,display_name:'合成管理员',allows_group_profile_entry:1},{im_user_id:'fixture-friend-1',role:3,display_name:'合成普通成员',allows_group_profile_entry:1}]}};
  if(url==='/front/api/group/invite_code') return {code:0,data:{invite_code:'ABC123'}};
  if(url==='/front/api/user/searchByGroup') return {code:0,data:{data:[]}};
  throw new Error('Unexpected fixture read');
}
export const post=denyWrite;
`
const storesModule = `
import {reactive} from 'vue';
const contacts=reactive({friendList:[],groupList:[],blackList:[],recvFriendApplications:[{handleResult:0}],recvGroupApplications:[],updateFriendInfo(){throw new Error('No mutation permitted');},removeFriend(){throw new Error('No mutation permitted');},pushBlack(){throw new Error('No mutation permitted');},removeBlack(){throw new Error('No mutation permitted');}});
const conversations=reactive({conversationList:[],setCurrentConversation(){},updateConversations(){throw new Error('No mutation permitted');}});
const user=reactive({selfInfo:{userID:'fixture-owner'},isSyncing:false});
window.__contactFixtureStore=contacts;
export const useContactStore=()=>contacts,useConversationStore=()=>conversations,useUserStore=()=>user;
`
const modules = new Map([
  ['/contacts-component.js', component],
  ['/manager-component.js', managerComponent],
  ['/manager-service.js', readFileSync(path.join(frontend, 'desktop/services/desktopContactManagement.js'), 'utf8').replace("'./desktopContacts.js'", "'/contacts-service.js'")],
  ['/contacts-service.js', readFileSync(path.join(frontend, 'desktop/services/desktopContacts.js'), 'utf8')],
  ['/__vue.js', readFileSync(path.join(frontend, 'node_modules/vue/dist/vue.runtime.esm-browser.prod.js'), 'utf8')],
  ['/fixtures/data.js', dataModule],
  ['/fixtures/sdk.js', sdkModule],
  ['/fixtures/request.js', requestModule],
  ['/fixtures/business.js', "import {get,post} from '/fixtures/request.js';export const createDesktopBusinessClient=()=>({get,post,upload:post,dispose(){}});"],
  ['/fixtures/config.js', "export default {initializeRuntimeOrigin:async()=>{},getBusinessUrl:()=>''};"],
  ['/fixtures/stores.js', storesModule],
  ['/fixtures/membership.js', "export const getAuthoritativeGroupMembership=async id=>['fixture-group-a','fixture-group-b'].includes(id);"],
  ['/fixtures/storage.js', "export const getBusinessToken=()=>'',getAuthSessionID=()=> 'fixture-session',getIMUserID=()=> 'fixture-owner',getHiddenCustomerServiceUserIDs=()=>['fixture-hidden'],isOfficialCustomerService=id=>id==='fixture-hidden';"],
])
const html = `<!doctype html><html lang="zh-CN"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><title>离线通讯录界面验证</title><script type="importmap">{"imports":{"vue":"/__vue.js"}}</script><link rel="stylesheet" href="/styles/linkx.css"><link rel="stylesheet" href="/desktop.css"><link rel="stylesheet" href="/contacts.css"><style>html,body{margin:0;height:100%;overflow:hidden}.fixture-label{height:36px;padding:7px 20px;box-sizing:border-box;color:#6b7280;background:#f5f6f8;border-bottom:1px solid #e5e7eb;font:12px var(--linkx-font-sans)}#app{min-height:0;height:calc(100dvh - 36px)}.fixture-workspace{height:100%;width:100%}</style></head><body><div class="fixture-label">离线 UI 验证 · 合成数据 · 不连接业务服务</div><div id="app"></div><script type="module">import{createApp,h}from'vue';import Contacts from'/contacts-component.js';window.__contactFixture={calls:[],writeAttempts:0,navigations:[],conversations:[]};Contacts.__scopeId=${JSON.stringify(scope)};createApp({render:()=>h('main',{class:'pc-workspace fixture-workspace'},[h(Contacts,{active:true,ref:value=>{window.__fixtureContacts=value},onNavigate:value=>window.__contactFixture.navigations.push(value),onConversation:value=>window.__contactFixture.conversations.push(value)})])}).mount('#app');</script></body></html>`
const mime = { '.css': 'text/css', '.js': 'text/javascript', '.png': 'image/png', '.svg': 'image/svg+xml', '.woff2': 'font/woff2' }
const server = createServer((request, response) => {
  const pathname = new URL(request.url, 'http://127.0.0.1').pathname
  if (pathname === '/') { response.setHeader('Content-Type', 'text/html; charset=utf-8'); response.end(html); return }
  if (modules.has(pathname)) { response.setHeader('Content-Type', 'text/javascript'); response.end(modules.get(pathname)); return }
  if (pathname === '/contacts.css' || pathname === '/desktop.css') {
    response.setHeader('Content-Type', 'text/css')
    response.end(pathname === '/contacts.css' ? componentCss + '\n' + managerCss : nativeControlStyles(readFileSync(path.join(frontend, 'desktop/desktop.css'), 'utf8')))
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
const modulePath = process.env.LINKX_BROWSER_MODULE
const { chromium } = await import(modulePath ? pathToFileURL(modulePath).href : 'playwright-core')
let browser
const results = [], browserErrors = [], blockedRequests = [], screenshots = []
mkdirSync(artifacts, { recursive: true })
async function screenshot(page, name) {
  const filename = path.join(artifacts, name)
  await page.screenshot({ path: filename, fullPage: true })
  screenshots.push(path.relative(frontend, filename))
}
async function expectNoOverflow(page, width) {
  const metrics = await page.evaluate(() => ({
    page: document.documentElement.scrollWidth,
    viewport: innerWidth,
    workspace: document.querySelector('.pc-contacts').getBoundingClientRect().width,
    sidebar: document.querySelector('.contacts-sidebar').getBoundingClientRect().width,
    detail: document.querySelector('.contact-detail').getBoundingClientRect().width,
    detailOverflow: document.querySelector('.contact-detail').scrollWidth - document.querySelector('.contact-detail').clientWidth,
    profileWidth: document.querySelector('.pc-contact-profile')?.getBoundingClientRect().width ?? 0,
  }))
  assert.equal(metrics.page <= metrics.viewport + 1, true, `document overflow at ${width}: ${JSON.stringify(metrics)}`)
  assert.equal(metrics.detailOverflow <= 1, true, `detail overflow at ${width}`)
  assert.equal(Math.round(metrics.sidebar), width <= 1100 ? 270 : 310)
  assert.equal(Math.round(metrics.workspace), width)
  assert.ok(metrics.detail > 500, `detail is squeezed at ${width}`)
  assert.ok(metrics.profileWidth <= 620, `legacy global styles must not override desktop profile width: ${JSON.stringify(metrics)}`)
}
try {
  browser = await chromium.launch({ headless: true, ...(process.env.LINKX_BROWSER_EXECUTABLE ? { executablePath: process.env.LINKX_BROWSER_EXECUTABLE } : {}) })
  const context = await browser.newContext({ viewport: { width: 1440, height: 960 }, locale: 'zh-CN', serviceWorkers: 'block' })
  await context.addInitScript(() => { Object.defineProperty(navigator, 'clipboard', { value: { writeText: async (value) => { window.__fixtureClipboard = value } }, configurable: true }) })
  await context.route('**/*', route => {
    const url = new URL(route.request().url())
    if (url.origin !== origin || /^\/(front|auth|user|msg|group|friend|conversation|manager|object|jssdk)(\/|$)/.test(url.pathname)) {
      blockedRequests.push({ host: url.hostname, path: url.pathname }); return route.abort('blockedbyclient')
    }
    return route.continue()
  })
  const page = await context.newPage()
  page.on('pageerror', error => { browserErrors.push(error.message); console.error(`Fixture page error: ${error.message}`) })
  for (const width of [1440, 1024]) {
    await page.setViewportSize({ width, height: 960 })
    await page.goto(origin, { waitUntil: 'networkidle' })
    assert.deepEqual(browserErrors, [], 'Fixture should mount without browser module/runtime errors')
    await page.locator('.contact-row').first().waitFor()
    await page.evaluate(() => document.fonts.ready)
    assert.equal(await page.locator('.contact-row').count(), 24)
    const initialListCalls = await page.evaluate(() => window.__contactFixture.calls.filter(call => call.kind === 'friends').length)
    await page.evaluate(() => { window.__contactFixtureStore.friendList = window.__contactFixtureStore.friendList.slice(0, 2) })
    await page.waitForFunction(before => window.__contactFixture.calls.filter(call => call.kind === 'friends').length > before, initialListCalls)
    await page.waitForFunction(() => document.querySelectorAll('.contact-row').length === 24)
    assert.equal(await page.locator('.contact-row').count(), 24, 'a partial shared/mobile store snapshot must not truncate desktop results')
    assert.equal(await page.locator('.pc-contacts uni-input,.pc-contacts uni-button,.pc-contacts uni-form').count(), 0)
    await page.locator('.contact-row').filter({ hasText: '产品协作（合成）' }).click()
    await page.getByRole('heading', { name: '产品协作（合成）', exact: true }).waitFor()
    assert.equal(await page.getByRole('button', { name: '发消息', exact: true }).isEnabled(), true)
    await expectNoOverflow(page, width)
    await screenshot(page, `contacts-fixture-friends-${width}.png`)

    const search = page.getByRole('textbox', { name: '搜索通讯录' })
    await search.fill('设计')
    assert.equal(await page.locator('.contact-row').count(), 1)
    await search.fill('没有这样的合成联系人')
    await page.getByText('没有匹配结果', { exact: true }).waitFor()
    await page.getByRole('button', { name: '清除搜索', exact: true }).click()
    assert.equal(await page.locator('.contact-row').count(), 24)

    await page.locator('.contacts-tabs').getByRole('button', { name: '群聊', exact: true }).click()
    await page.locator('.contact-row').filter({ hasText: '项目讨论（合成）' }).waitFor()
    assert.equal(await page.locator('.contact-row').count(), 2)
    await page.locator('.contact-row').filter({ hasText: '项目讨论（合成）' }).click()
    await page.getByRole('heading', { name: '项目讨论（合成）', exact: true }).waitFor()
    assert.equal(await page.getByRole('button', { name: '进入群聊', exact: true }).isEnabled(), true)
    assert.match(await page.locator('.profile-text').textContent(), /不发送任何消息/)
    await expectNoOverflow(page, width)
    await screenshot(page, `contacts-fixture-groups-${width}.png`)

    const groupMembersTrigger = page.getByRole('button', { name: '群成员', exact: true })
    await groupMembersTrigger.click()
    const manager = page.locator('.pc-relations')
    await manager.getByRole('button', { name: '合成普通成员', exact: true }).waitFor()
    assert.equal(await manager.locator('uni-input,uni-button,uni-textarea,uni-form').count(), 0)
    assert.equal(await manager.locator('.pc-relations-member').count(), 3)
    const managerMetrics = await manager.evaluate(el => ({ width: el.clientWidth, scroll: el.scrollWidth, bodyWidth: el.querySelector('.pc-relations-body').clientWidth, bodyScroll: el.querySelector('.pc-relations-body').scrollWidth }))
    assert.ok(managerMetrics.scroll <= managerMetrics.width + 1 && managerMetrics.bodyScroll <= managerMetrics.bodyWidth + 1, `group panel overflow: ${JSON.stringify(managerMetrics)}`)
    await screenshot(page, `contacts-fixture-group-members-${width}.png`)
    const memberSearch = manager.getByRole('textbox', { name: '搜索已加载的群成员' })
    await memberSearch.fill('普通'); assert.equal(await manager.locator('.pc-relations-member').count(), 1); await memberSearch.fill('')
    const transferTrigger = manager.locator('.pc-relations-member').filter({ hasText: '合成普通成员' }).getByRole('button', { name: '转让群主', exact: true })
    await transferTrigger.click()
    const confirm = manager.getByRole('alertdialog')
    await confirm.waitFor(); assert.equal(await confirm.getByRole('button', { name: '确认', exact: true }).isDisabled(), true)
    await confirm.getByRole('textbox').fill('项目讨论（合成）'); assert.equal(await confirm.getByRole('button', { name: '确认', exact: true }).isEnabled(), true)
    await screenshot(page, `contacts-fixture-transfer-confirm-${width}.png`)
    await page.keyboard.press('Escape'); await confirm.waitFor({ state: 'hidden' }); assert.equal(await transferTrigger.evaluate(el => document.activeElement === el), true)
    await manager.getByRole('navigation', { name: '群聊管理分类' }).getByRole('button', { name: '资料', exact: true }).click()
    assert.equal(await manager.getByRole('textbox', { name: '我在本群的昵称', exact: true }).inputValue(), '我的群昵称')
    await manager.getByLabel('选择群头像').setInputFiles({ name: 'offline.png', mimeType: 'image/png', buffer: Buffer.from('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAusB9Y9ZQmcAAAAASUVORK5CYII=', 'base64') })
    await manager.getByRole('button', { name: '保存头像', exact: true }).waitFor()
    assert.ok((await manager.getByRole('img', { name: '群头像' }).getAttribute('src')).startsWith('blob:'), 'avatar file remains local until explicit save')
    await manager.getByRole('button', { name: '取消', exact: true }).click()
    assert.equal(await manager.getByRole('button', { name: '保存头像', exact: true }).count(), 0)
    await screenshot(page, `contacts-fixture-group-info-${width}.png`)
    await manager.getByRole('navigation', { name: '群聊管理分类' }).getByRole('button', { name: '邀请', exact: true }).click()
    await manager.locator('.pc-relations-candidates input').first().waitFor()
    assert.equal(await manager.locator('.pc-relations-candidates input').count(), 22)
    await manager.getByRole('button', { name: '获取邀请码', exact: true }).click()
    await manager.getByText('群邀请码已复制', { exact: true }).waitFor(); assert.equal(await page.evaluate(() => window.__fixtureClipboard), 'ABC123')
    await screenshot(page, `contacts-fixture-group-invite-${width}.png`)
    await manager.getByRole('navigation', { name: '群聊管理分类' }).getByRole('button', { name: '设置', exact: true }).click()
    const pin = manager.getByRole('checkbox', { name: '置顶聊天', exact: true }); const pinBox = await pin.boundingBox(); assert.ok(pinBox.width <= 20 && pinBox.height <= 20)
    const privacy = manager.getByRole('checkbox', { name: '禁止群内直接添加好友', exact: true })
    await privacy.click(); await confirm.waitFor(); await page.keyboard.press('Escape'); await confirm.waitFor({ state: 'hidden' }); assert.equal(await privacy.isChecked(), false, 'cancelling confirmation restores server-controlled switch value')
    const joinMode = manager.getByRole('combobox', { name: '进群方式', exact: true })
    await joinMode.selectOption('2'); await confirm.waitFor(); await page.keyboard.press('Escape'); await confirm.waitFor({ state: 'hidden' }); assert.equal(await joinMode.inputValue(), '1', 'cancel leaves the original join policy selected')
    const dissolveTrigger = manager.getByRole('button', { name: '解散群聊', exact: true })
    await screenshot(page, `contacts-fixture-group-settings-${width}.png`)
    await dissolveTrigger.click(); await confirm.waitFor(); await page.keyboard.press('Shift+Tab')
    assert.equal(await confirm.getByRole('button', { name: '取消', exact: true }).evaluate(el => document.activeElement === el), true, 'confirm trap excludes background controls')
    await page.keyboard.press('Escape'); await confirm.waitFor({ state: 'hidden' }); assert.equal(await dissolveTrigger.evaluate(el => document.activeElement === el), true)
    await page.keyboard.press('Escape'); await manager.waitFor({ state: 'hidden' }); assert.equal(await groupMembersTrigger.evaluate(el => document.activeElement === el), true)

    const applicationsTrigger = page.locator('.contacts-shortcuts').getByRole('button', { name: /新的申请/ })
    await applicationsTrigger.click(); await manager.getByText('申请好友（合成）', { exact: true }).waitFor()
    await manager.getByRole('button', { name: '我发出的', exact: true }).click(); await manager.getByText('暂无发出的申请', { exact: true }).waitFor()
    await manager.getByRole('button', { name: '收到的', exact: true }).click()
    await manager.getByRole('button', { name: '入群申请', exact: true }).click(); await manager.getByText('申请入群（合成）', { exact: true }).waitFor()
    await screenshot(page, `contacts-fixture-applications-${width}.png`)
    const acceptTrigger = manager.getByRole('button', { name: '同意', exact: true }); await acceptTrigger.click(); await confirm.waitFor()
    assert.equal(await confirm.getByRole('button', { name: '确认', exact: true }).isDisabled(), true)
    await confirm.getByRole('checkbox').check(); assert.equal(await confirm.getByRole('button', { name: '确认', exact: true }).isEnabled(), true)
    await page.keyboard.press('Escape'); await confirm.waitFor({ state: 'hidden' }); assert.equal(await acceptTrigger.evaluate(el => document.activeElement === el), true)
    await page.keyboard.press('Escape'); await manager.waitFor({ state: 'hidden' }); assert.equal(await applicationsTrigger.evaluate(el => document.activeElement === el), true)

    assert.equal(await page.evaluate(() => window.__fixtureContacts.openRoute('/pages/conversation/singleSettings/index', { conversation: { userID: 'fixture-friend-0', conversationID: 'fixture-conversation', showName: '合成好友' } })), true)
    await manager.getByRole('heading', { name: '聊天设置', exact: true }).waitFor()
    await manager.getByRole('checkbox', { name: '置顶聊天', exact: true }).waitFor()
    await screenshot(page, `contacts-fixture-single-settings-${width}.png`)
    const clearTrigger = manager.getByRole('button', { name: '清空聊天记录', exact: true }); await clearTrigger.click(); await confirm.waitFor()
    await confirm.getByRole('button', { name: '取消', exact: true }).click(); await confirm.waitFor({ state: 'hidden' }); assert.equal(await clearTrigger.evaluate(el => document.activeElement === el), true)
    await page.keyboard.press('Escape'); await manager.waitFor({ state: 'hidden' })

    await page.locator('.contacts-tabs').getByRole('button', { name: '黑名单', exact: true }).click()
    await page.locator('.contact-row').first().waitFor()
    assert.equal(await page.locator('.contact-row').count(), 1)
    await page.locator('.contact-row').first().click()
    await page.getByRole('heading', { name: '屏蔽联系人（合成）', exact: true }).waitFor()
    assert.equal(await page.getByRole('button', { name: '发消息', exact: true }).isDisabled(), true)
    assert.equal(await page.getByRole('button', { name: '移出', exact: true }).isEnabled(), true)
    await screenshot(page, `contacts-fixture-blacklist-${width}.png`)

    const addTrigger = page.locator('.contacts-heading button')
    await addTrigger.click()
    const dialog = page.getByRole('dialog')
    await dialog.waitFor()
    assert.equal(await dialog.evaluate(element => document.activeElement === element), true)
    await page.keyboard.press('Tab')
    assert.equal(await dialog.getByRole('button', { name: '关闭', exact: true }).evaluate(element => document.activeElement === element), true)
    await page.keyboard.press('Shift+Tab')
    assert.equal(await dialog.getByRole('textbox').evaluate(element => document.activeElement === element), true, 'Shift+Tab wraps to the last enabled control')
    await page.keyboard.press('Tab')
    assert.equal(await dialog.getByRole('button', { name: '关闭', exact: true }).evaluate(element => document.activeElement === element), true, 'Tab wraps to the first enabled control')
    await screenshot(page, `contacts-fixture-add-dialog-${width}.png`)
    await page.keyboard.press('Escape')
    await dialog.waitFor({ state: 'hidden' })
    assert.equal(await addTrigger.evaluate(element => document.activeElement === element), true, 'Escape restores trigger focus')

    const joinTrigger = page.getByRole('button', { name: '通过邀请码加群', exact: true })
    await joinTrigger.click(); await page.getByRole('dialog').waitFor()
    await page.getByRole('dialog').getByRole('button', { name: '关闭', exact: true }).click()
    await page.getByRole('dialog').waitFor({ state: 'hidden' })
    assert.equal(await joinTrigger.evaluate(element => document.activeElement === element), true)

    const createTrigger = page.getByRole('button', { name: '创建群聊', exact: true })
    await createTrigger.click()
    await page.locator('.member-picker input[type="checkbox"]').first().waitFor()
    assert.equal(await page.locator('.member-picker input[type="checkbox"]').count(), 24)
    const checkbox = await page.locator('.member-picker input[type="checkbox"]').first().boundingBox()
    await screenshot(page, `contacts-fixture-create-dialog-${width}.png`)
    assert.ok(checkbox.width <= 22 && checkbox.height <= 22, `native checkbox must not inherit text-input sizing: ${JSON.stringify(checkbox)}`)
    await expectNoOverflow(page, width)
    await page.keyboard.press('Escape')
    await page.getByRole('dialog').waitFor({ state: 'hidden' })
    assert.equal(await createTrigger.evaluate(element => document.activeElement === element), true)
    const fixtureState = await page.evaluate(() => window.__contactFixture)
    assert.equal(fixtureState.writeAttempts, 0)
    assert.deepEqual(fixtureState.navigations, [])
    assert.deepEqual(fixtureState.conversations, [])
    results.push(`${width}px: original Contacts and Manager SFC native controls, list tabs/search/details, application direction/kind and confirmation, group info/member search/invite code clipboard/settings, transfer/dissolve typed confirmation, modal focus trap/restore, no writes or navigation`)
  }
  assert.deepEqual(browserErrors, [])
  assert.deepEqual(blockedRequests, [], 'The fixture must not even attempt backend/external network access')
  writeFileSync(path.join(artifacts, 'contacts-fixture-results.json'), JSON.stringify({ scope: 'isolated offline real-component UI fixture; synthetic data only; NOT real-account/API/chat/media acceptance', results, screenshots, browserErrors, externalRequestsBlocked: blockedRequests.length, writeAttempts: 0 }, null, 2))
  results.forEach(result => console.log(`PASS ${result}`))
  console.log(`Evidence: ${path.relative(frontend, artifacts)} (contacts-fixture-*)`)
} finally {
  if (browser) await browser.close()
  await new Promise(resolve => server.close(resolve))
}
