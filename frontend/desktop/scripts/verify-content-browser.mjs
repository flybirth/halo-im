import assert from 'node:assert/strict'
import { createServer } from 'node:http'
import { existsSync, mkdirSync, readFileSync, writeFileSync } from 'node:fs'
import path from 'node:path'
import { fileURLToPath, pathToFileURL } from 'node:url'
import { createDesktopCompiler, desktopStylesPlugin, nativeControlStyles } from '../build/native-controls.mjs'

// Real SFCs and production CSS; only transport, identity, content, confirmation,
// and the forward dialog are synthetic. No login, external navigation, message
// sending or business network is permitted. Deletes mutate this fixture only.
const frontend = fileURLToPath(new URL('../../', import.meta.url))
const artifacts = path.join(frontend, 'dist/desktop-verification')
const compiler = createDesktopCompiler()
const imports = new Map([
  ['vue', 'vue'],
  ['../../config/discover.js', '/fixtures/articles.js'],
  ['../../config/index.js', '/fixtures/config.js'],
  ['../../utils/storage.js', '/fixtures/storage.js'],
  ['../../composables/useIMSDK.js', '/fixtures/sdk.js'],
  ['../../utils/imResponse.js', '/im-response.js'],
  ['../../store/conversation.js', '/fixtures/conversations.js'],
  ['../navigation.js', '/navigation.js'],
  ['../services/ownedRequest.js', '/owned-request.js'],
  ['../services/desktopBrowser.js', '/browser-service.js'],
  ['../services/desktopForward.js', '/forward-service.js'],
  ['../services/desktopBusiness.js', '/fixtures/business.js'],
  ['./DesktopForwardDialog.vue', '/fixtures/forward-dialog.js'],
])
function compile(name) {
  const filename = path.join(frontend, 'desktop/components', `${name}.vue`)
  const scope = `data-v-content-fixture-${name.toLowerCase()}`
  const transformed = desktopStylesPlugin().transform(readFileSync(filename, 'utf8'), filename)
  assert.ok(transformed, 'Use the production desktop style preprocessor')
  const { descriptor, errors } = compiler.parse(transformed.code, { filename })
  assert.deepEqual(errors, [])
  const script = compiler.compileScript(descriptor, { id: scope, inlineTemplate: true }).content
    .replace(/\bfrom\s+(['"])([^'"]+)\1/g, (_match, _quote, specifier) => {
      const normalized = specifier.replace(/^@\//, '../../')
      assert.ok(imports.has(normalized), `Unmapped dependency: ${specifier}`)
      return `from ${JSON.stringify(imports.get(normalized))}`
    }).replace('export default ', 'const __component = ')
    + `\n__component.__scopeId=${JSON.stringify(scope)};export default __component;`
  const css = descriptor.styles.map(style => {
    const result = compiler.compileStyle({ source: style.content, filename, id: scope, scoped: style.scoped })
    assert.deepEqual(result.errors, [])
    return result.code
  }).join('\n')
  return { script, css }
}
const discover = compile('DesktopDiscover'), favorites = compile('DesktopFavorites')
const dataModule = String.raw`
const gates = new Map(), holds = new Set(['config']);
export const state = window.__contentFixture = {
  owner:'fixture-owner',session:'fixture-session',flags:{},calls:[],writes:[],conversations:[],links:[],clipboard:[],clipboardFailure:false,
  failures:[],hold:name=>holds.add(name),release:name=>{holds.delete(name);for(const resolve of gates.get(name)||[])resolve();gates.delete(name)},
  apps:[{id:1,name:'项目协作（合成）',description:'此服务为离线界面验证，不会访问外部网站。',target_url:'https://example.invalid/team'},{id:2,name:'学习中心（合成）',description:'资料与使用指南',target_url:'https://example.invalid/learning'}],
  ads:[{id:3,title:'活动推荐（合成）',subtitle:'仅用于验证卡片布局与功能开关。',target_url:'https://example.invalid/event',badge:'离线推荐'}],
  news:[{id:4,title:'产品使用指南（合成）',source:'离线资讯',published_at:'2026-10-19',target_url:'https://example.invalid/news'}],
};
state.favorites=Array.from({length:3},(_,index)=>({id:index+1,sender_name:index===1?'用于验证长名称换行的合成联系人':'合成联系人'+(index+1),created_at:'2026-10-19 12:30:00',source_conversation_name:'产品交流（合成会话）',content_summary:index===0?'需要保存的重要讨论内容。\n这是离线合成消息，不来自真实聊天。':index===1?'长文本换行验证：'+('产品细节与协作记录。'.repeat(8)):'用于验证删除确认、请求锁定及刷新结果的合成收藏。',source_conversation_id:'fixture-conversation-'+(index+1),source_message_id:'fixture-message-'+(index+1),source_conversation_type:1,message_snapshot:{clientMsgID:'fixture-message-'+(index+1),contentType:101,status:2,sendID:'fixture-peer-'+(index+1),recvID:'fixture-owner',sessionType:1,seq:index+1,textElem:{content:'离线合成收藏文字 '+(index+1)}}}));
export async function wait(name){if(holds.has(name))await new Promise(resolve=>gates.set(name,[...(gates.get(name)||[]),resolve]));}
export const copy=value=>structuredClone(value);
const listeners = new Map();
state.emitRevoked=id=>{for(const callback of listeners.get('revoked')||[])callback({data:{clientMsgID:id}})};
export const sdk={on:(event,callback)=>listeners.set(event,[...(listeners.get(event)||[]),callback]),off:(event,callback)=>listeners.set(event,(listeners.get(event)||[]).filter(item=>item!==callback))};
window.uni={showModal:options=>new Promise(resolve=>{
  if(document.querySelector('.fixture-confirm'))throw new Error('Duplicate confirmation');
  const previous=document.activeElement,overlay=document.createElement('section');overlay.className='fixture-confirm';overlay.setAttribute('role','dialog');overlay.setAttribute('aria-modal','true');overlay.setAttribute('aria-label','离线确认窗口（模拟 uni.showModal）');
  const card=document.createElement('div');const title=document.createElement('h2');title.textContent=options.title;const body=document.createElement('p');body.textContent=options.content;const label=document.createElement('small');label.textContent='离线模拟确认 · 不调用真实删除服务';
  const cancel=document.createElement('button');cancel.textContent='取消';const accept=document.createElement('button');accept.textContent=options.confirmText||'确定';
  function finish(confirm){overlay.remove();previous?.focus();resolve({confirm,cancel:!confirm})};cancel.onclick=()=>finish(false);accept.onclick=()=>finish(true);overlay.onkeydown=event=>{if(event.key==='Escape')finish(false);if(event.key==='Tab'){event.preventDefault();(document.activeElement===cancel?accept:cancel).focus()}};
  card.append(title,body,label,cancel,accept);overlay.append(card);document.querySelector('.pc-workspace').append(overlay);cancel.focus();
})};
document.addEventListener('click',event=>{const link=event.target.closest?.('a.pc-external-link');if(link){event.preventDefault();state.links.push(link.href)}},true);
`
const businessModule = String.raw`
import {state,wait,copy} from '/fixtures/data.js';
export function createDesktopBusinessClient(){return{
  async get(url,params={}){
    state.calls.push({method:'GET',url,params:copy(params)});
    if(url==='/front/api/app_config'){await wait('config');return{code:0,data:copy(state.flags)}}
    if(url==='/front/api/favorite/list'){await wait('favorite-list');if(state.failures.includes('favorite-list'))throw new Error('Synthetic list failure');const rows=state.favorites.filter(item=>JSON.stringify(item).includes(params.keyword||''));return{code:0,data:{records:copy(rows.slice((params.page-1)*20,params.page*20)),total:rows.length}}}
    const name=url.match(/^\/front\/api\/discover\/(apps|ads|news)$/)?.[1];if(name){await wait(name);if(state.failures.includes(name))throw new Error('Synthetic content failure');return{code:0,data:copy(state[name])}}
    throw new Error('Unexpected synthetic GET '+url);
  },
  async post(url,data){if(url!=='/front/api/favorite/delete')throw new Error('Forbidden fixture mutation');state.writes.push({url,data:copy(data)});await wait('delete');state.favorites=state.favorites.filter(item=>item.id!==data.id);return{code:0,data:{}}},
  dispose(){},
}};
`
const forwardDialog = String.raw`
import {h,onMounted,onUnmounted,ref} from 'vue';
export default {props:['message','active','contextKey'],emits:['close'],setup(props,{emit}){const close=ref(),previous=document.activeElement;onMounted(()=>close.value?.focus());onUnmounted(()=>previous?.isConnected&&previous.focus());return()=>h('div',{class:'fixture-forward',role:'dialog','aria-modal':'true','aria-label':'离线转发占位（不验证发送）',onKeydown:event=>{if(event.key==='Escape')emit('close');if(event.key==='Tab'){event.preventDefault();close.value?.focus()}}},[h('div',[h('h2','离线转发占位'),h('p','仅验证收藏页打开与关闭，不验证收件人或真实发送。'),h('p',props.message.textElem?.content),h('button',{ref:close,onClick:()=>emit('close')},'关闭占位')])])}};
`
const real = filename => readFileSync(path.join(frontend, filename), 'utf8')
const modules = new Map([
  ['/discover.js', discover.script], ['/favorites.js', favorites.script],
  ['/__vue.js', real('node_modules/vue/dist/vue.runtime.esm-browser.prod.js')],
  ['/navigation.js', real('desktop/navigation.js')], ['/owned-request.js', real('desktop/services/ownedRequest.js')],
  ['/browser-service.js', real('desktop/services/desktopBrowser.js')], ['/forward-service.js', real('desktop/services/desktopForward.js')],
  ['/im-response.js', real('utils/imResponse.js')], ['/fixtures/data.js', dataModule], ['/fixtures/business.js', businessModule],
  ['/fixtures/forward-dialog.js', forwardDialog],
  ['/fixtures/articles.js', "export const discoverArticles=[{id:'fixture-guide',category:'合成指南',date:'2026-10-19',readTime:'2 分钟',title:'离线入门指南（合成）',summary:'仅用于验证资讯阅读布局。',paragraphs:['这是合成内容，不来自真实服务。','关闭资讯开关后，本内容不应继续显示。']}];"],
  ['/fixtures/config.js', "export default {initializeRuntimeOrigin:async()=>{},getBusinessUrl:()=>''};"],
  ['/fixtures/storage.js', "import{state}from'/fixtures/data.js';export const getAppConfig=()=>({...state.flags}),getIMUserID=()=>state.owner,getAuthSessionID=()=>state.session,getBusinessToken=()=>'';"],
  ['/fixtures/sdk.js', "import{state,sdk}from'/fixtures/data.js';export const getLoginUserIDSync=()=>state.owner,isIMSessionReady=()=>true,IMSDK=sdk,IMEvents={OnNewRecvMessageRevoked:'revoked'};export async function getOneConversation({sourceID}){state.calls.push({method:'SDK',sourceID});return{data:{conversationID:'fixture-conversation-'+sourceID.split('-').at(-1),userID:sourceID,conversationType:1}}};"],
  ['/fixtures/conversations.js', "export const useConversationStore=()=>({conversationList:[]});"],
])
const html = `<!doctype html><html lang="zh-CN"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><title>离线发现与收藏验收</title><script type="importmap">{"imports":{"vue":"/__vue.js"}}</script><link rel="stylesheet" href="/styles/linkx.css"><link rel="stylesheet" href="/desktop.css"><link rel="stylesheet" href="/components.css"><style>html,body{margin:0;height:100%;overflow:hidden}.fixture-label{height:36px;padding:7px 20px;box-sizing:border-box;color:#6b7280;background:#f5f6f8;border-bottom:1px solid #e5e7eb;font:12px var(--linkx-font-sans)}#app{height:calc(100dvh - 36px);min-height:0}.fixture-workspace{height:100%;display:flex}.fixture-rail{width:92px;flex-shrink:0;background:#f6f8fc;border-right:1px solid #e5eaf1;display:flex;flex-direction:column;gap:12px;padding:16px 10px}.fixture-body{flex:1;min-width:0;height:100%}.fixture-confirm,.fixture-forward{position:fixed;inset:36px 0 0;z-index:100;background:#14213a66;display:flex;align-items:center;justify-content:center}.fixture-confirm>div,.fixture-forward>div{background:#fff;padding:28px;border-radius:16px;max-width:510px;box-shadow:0 16px 60px #14213a30}.fixture-confirm small{display:block;color:#65758b;margin:12px 0}.fixture-confirm button{margin-right:12px}</style></head><body><div class="fixture-label">离线 UI 验证 · 合成内容 · 无登录 / 无业务网络 · 转发与确认窗口为占位</div><div id="app"></div><script type="module">import{createApp,h,ref}from'vue';import Discover from'/discover.js';import Favorites from'/favorites.js';import{state}from'/fixtures/data.js';createApp({setup(){const tab=ref('discover');return()=>h('main',{class:'pc-workspace fixture-workspace'},[h('nav',{class:'fixture-rail','aria-label':'离线页面选择'},['discover','favorites'].map(id=>h('button',{'aria-pressed':tab.value===id,onClick:()=>tab.value=id},id==='discover'?'发现':'收藏'))),h('div',{class:'fixture-body'},[h(Discover,{active:tab.value==='discover',style:{display:tab.value==='discover'?'':'none'},ref:component=>window.__discover=component}),h(Favorites,{active:tab.value==='favorites',style:{display:tab.value==='favorites'?'':'none'},onConversation:value=>state.conversations.push(value)})])])}}).mount('#app');</script></body></html>`
const mime = { '.css': 'text/css', '.js': 'text/javascript', '.woff2': 'font/woff2', '.png': 'image/png', '.svg': 'image/svg+xml' }
const server = createServer((request, response) => {
  const pathname = new URL(request.url, 'http://127.0.0.1').pathname
  if (pathname === '/') { response.setHeader('Content-Type', 'text/html; charset=utf-8'); response.end(html); return }
  if (modules.has(pathname)) { response.setHeader('Content-Type', 'text/javascript'); response.end(modules.get(pathname)); return }
  if (pathname === '/desktop.css' || pathname === '/components.css') { response.setHeader('Content-Type', 'text/css'); response.end(pathname === '/desktop.css' ? nativeControlStyles(real('desktop/desktop.css')) : discover.css + '\n' + favorites.css); return }
  if (/^\/(static\/(fonts|icons)\/|styles\/)/.test(pathname)) {
    const file = path.resolve(frontend, `.${decodeURIComponent(pathname)}`), relative = path.relative(frontend, file)
    if (!relative.startsWith('..') && !path.isAbsolute(relative) && existsSync(file)) { response.setHeader('Content-Type', mime[path.extname(file)] || 'application/octet-stream'); response.end(readFileSync(file)); return }
  }
  response.writeHead(404); response.end()
})
await new Promise(resolve => server.listen(0, '127.0.0.1', resolve))
const origin = `http://127.0.0.1:${server.address().port}`
const { chromium } = await import(process.env.LINKX_BROWSER_MODULE ? pathToFileURL(process.env.LINKX_BROWSER_MODULE).href : 'playwright-core')
const screenshots = [], errors = [], blockedRequests = [], results = []
mkdirSync(artifacts, { recursive: true })
let browser
async function screenshot(page, name) { const filename = path.join(artifacts, `content-fixture-${name}.png`); await page.screenshot({ path: filename, fullPage: true }); screenshots.push(path.relative(frontend, filename)) }
async function noOverflow(page, width) {
  const result = await page.evaluate(() => ({ page:document.documentElement.scrollWidth,viewport:innerWidth,items:[...document.querySelectorAll('.pc-page,.favorite,.favorite footer,.app-tile,.news-tile')].filter(item=>item.getClientRects().length).map(item=>({tag:item.className,overflow:item.scrollWidth-item.clientWidth})) }))
  assert.ok(result.page <= result.viewport + 1, `Document overflow at ${width}: ${JSON.stringify(result)}`)
  assert.deepEqual(result.items.filter(item => item.overflow > 1), [], `Content overflow at ${width}`)
}
try {
  browser = await chromium.launch({ headless: true, ...(process.env.LINKX_BROWSER_EXECUTABLE ? { executablePath: process.env.LINKX_BROWSER_EXECUTABLE } : {}) })
  const context = await browser.newContext({ locale: 'zh-CN', serviceWorkers: 'block' })
  await context.addInitScript(() => { Object.defineProperty(navigator, 'clipboard', { value:{writeText:async value=>{if(window.__contentFixture.clipboardFailure)throw new Error('Synthetic clipboard denial');window.__contentFixture.clipboard.push(value)}},configurable:true }) })
  await context.route('**/*', route => {
    const url = new URL(route.request().url())
    if (url.origin !== origin || /^\/(front|auth|user|msg|group|friend|conversation|manager|object|jssdk)(\/|$)/.test(url.pathname)) { blockedRequests.push({host:url.hostname,path:url.pathname});return route.abort('blockedbyclient') }
    return route.continue()
  })
  const page = await context.newPage()
  page.setDefaultTimeout(10000)
  page.on('pageerror', error => { errors.push(error.message); console.error(error.message) })
  for (const width of [1440, 1024]) {
    await page.setViewportSize({ width, height: 960 })
    await page.goto(origin, { waitUntil: 'networkidle' })
    await page.getByText('正在加载内容…', { exact:true }).waitFor()
    assert.equal(await page.getByRole('button', {name:'刷新中…',exact:true}).isDisabled(), true)
    await screenshot(page, `discover-loading-${width}`)
    await page.evaluate(() => window.__contentFixture.release('config'))
    await page.locator('.app-tile').first().waitFor()
    await page.evaluate(() => document.fonts.ready)
    assert.equal(await page.locator('.app-tile').count(), 2)
    assert.equal(await page.locator('uni-input,uni-button,uni-form').count(), 0)
    await noOverflow(page, width)
    await screenshot(page, `discover-${width}`)

    const address = page.getByRole('textbox', {name:'网址或搜索内容',exact:true})
    await address.fill('离线 会议使用指南'); await address.press('Enter')
    const external = page.getByRole('link', {name:'在新标签页打开 ↗',exact:true})
    const href = await external.getAttribute('href')
    assert.equal(new URL(href).hostname, 'www.bing.com')
    assert.equal(new URL(href).searchParams.get('q'), '离线 会议使用指南')
    assert.equal(await external.getAttribute('target'), '_blank')
    assert.match(await external.getAttribute('rel'), /noopener/)
    assert.match(await external.getAttribute('rel'), /noreferrer/)
    await external.click() // Capture/prevent navigation, while the real recents handler runs.
    assert.equal(await context.pages().length, 1)
    await screenshot(page, `discover-external-${width}`)
    await page.getByRole('button', {name:'← 返回发现',exact:true}).click()
    await page.getByRole('navigation', {name:'最近访问',exact:true}).getByRole('button', {name:'www.bing.com',exact:true}).waitFor()
    await page.getByRole('button', {name:'清除记录',exact:true}).click()
    assert.equal(await page.getByRole('navigation', {name:'最近访问',exact:true}).count(), 0)
    await address.fill('javascript:alert(1)'); await address.press('Enter')
    assert.equal(await page.locator('.pc-discover-detail').count(), 0)
    assert.ok((await page.getByRole('alert').textContent()).length > 0)
    await page.evaluate(() => window.__discover.openRoute('/pages/discover/article/index', {id:'not-a-known-article'}))
    await page.getByText('这篇资讯暂时不可用', {exact:true}).waitFor()

    await page.locator('.app-tile').first().click()
    await page.evaluate(() => {window.__contentFixture.flags.discover_apps_enabled=0})
    await page.getByRole('button', {name:'刷新',exact:true}).click()
    await page.getByRole('button', {name:'刷新',exact:true}).waitFor()
    assert.equal(await page.locator('.pc-discover-detail').count(), 0, 'Revoking a section closes an already-open detail')
    assert.equal(await page.locator('.app-tile').count(), 0)
    await page.evaluate(() => {window.__contentFixture.flags={discover_browser_enabled:0}})
    await page.getByRole('button', {name:'刷新',exact:true}).click()
    await page.locator('.app-tile').first().waitFor()
    assert.equal(await address.count(), 0)
    await page.locator('.app-tile').first().click()
    await external.waitFor()
    assert.equal(await external.getAttribute('href'), 'https://example.invalid/team', 'Apps do not inherit the browser input flag')
    await page.evaluate(() => window.__discover.openRoute('/pages/discover/browser/index', {url:'https://example.invalid/forbidden'}))
    assert.equal(await page.locator('.pc-discover-detail').count(), 0)
    await page.getByText('这项服务暂未开放', {exact:true}).waitFor()
    await page.evaluate(() => {window.__contentFixture.flags={};window.__contentFixture.failures=['apps']})
    await page.getByRole('button', {name:'刷新',exact:true}).click()
    await page.getByText('部分内容未能加载，已保留可用内容，请稍后刷新', {exact:true}).waitFor()
    assert.equal(await page.locator('.app-tile').count(), 2, 'Content failure preserves the last usable cards')
    await screenshot(page, `discover-partial-error-${width}`)
    await page.evaluate(() => {window.__contentFixture.failures=[];window.__contentFixture.news=[]})
    await page.getByRole('button', {name:'刷新',exact:true}).click()
    await page.getByRole('button', {name:/离线入门指南（合成）/}).click()
    await page.getByRole('heading', {name:'离线入门指南（合成）',exact:true}).waitFor()
    await noOverflow(page, width)
    await screenshot(page, `discover-article-${width}`)

    await page.evaluate(() => window.__contentFixture.hold('favorite-list'))
    await page.getByRole('navigation', {name:'离线页面选择'}).getByRole('button', {name:'收藏',exact:true}).click()
    await page.getByRole('heading', {name:'正在加载收藏…',exact:true}).waitFor()
    assert.equal(await page.getByRole('button', {name:'搜索',exact:true}).isDisabled(), true)
    await page.evaluate(() => window.__contentFixture.release('favorite-list'))
    await page.locator('.favorite').first().waitFor()
    assert.equal(await page.locator('.favorite').count(), 3)
    await noOverflow(page, width)
    await screenshot(page, `favorites-${width}`)
    await page.locator('.favorite').first().getByRole('button', {name:'复制文字',exact:true}).click()
    await page.getByText('文字已复制', {exact:true}).waitFor()
    assert.deepEqual(await page.evaluate(() => window.__contentFixture.clipboard), ['离线合成收藏文字 1'])
    await page.evaluate(() => {window.__contentFixture.clipboardFailure=true})
    await page.locator('.favorite').first().getByRole('button', {name:'复制文字',exact:true}).click()
    await page.getByText('复制失败，请检查浏览器权限后重试', {exact:true}).waitFor()
    await page.evaluate(() => {window.__contentFixture.clipboardFailure=false})
    await page.getByRole('textbox', {name:'搜索收藏',exact:true}).fill('重要讨论')
    await page.getByRole('button', {name:'搜索',exact:true}).click()
    await page.waitForFunction(() => document.querySelectorAll('.favorite').length === 1)
    await page.getByRole('textbox', {name:'搜索收藏',exact:true}).fill('')
    await page.getByRole('button', {name:'搜索',exact:true}).click()
    await page.waitForFunction(() => document.querySelectorAll('.favorite').length === 3)

    await page.locator('.favorite').first().getByRole('button', {name:'查看原消息',exact:true}).click()
    await page.waitForFunction(() => window.__contentFixture.conversations.length===1)
    assert.equal(await page.evaluate(() => window.__contentFixture.conversations[0].messageID), 'fixture-message-1')
    await page.locator('.favorite').first().getByRole('button', {name:'转发',exact:true}).click()
    await page.getByRole('dialog', {name:'离线转发占位（不验证发送）',exact:true}).waitFor()
    await page.keyboard.press('Escape')
    assert.equal(await page.getByRole('dialog').count(), 0)
    await page.locator('.favorite').first().getByRole('button', {name:'转发',exact:true}).click()
    await page.evaluate(() => window.__contentFixture.emitRevoked('fixture-message-1'))
    await page.getByText('原消息已撤回，不能继续转发', {exact:true}).waitFor()
    assert.equal(await page.getByRole('dialog').count(), 0)
    assert.equal(await page.locator('.favorite').first().getByRole('button', {name:'转发',exact:true}).count(), 0)

    const deletion = page.locator('.favorite').last().getByRole('button', {name:'删除',exact:true})
    await deletion.click()
    const modal = page.getByRole('dialog', {name:'离线确认窗口（模拟 uni.showModal）',exact:true})
    await modal.waitFor()
    assert.equal(await page.getByRole('button', {name:'搜索',exact:true}).isDisabled(), true)
    await screenshot(page, `favorites-confirm-stub-${width}`)
    await page.keyboard.press('Escape')
    assert.equal(await page.evaluate(() => window.__contentFixture.writes.length), 0)
    assert.equal(await page.getByRole('button', {name:'搜索',exact:true}).isEnabled(), true)
    await page.evaluate(() => {window.__contentFixture.hold('delete');window.__contentFixture.hold('favorite-list')})
    await deletion.click(); await modal.getByRole('button', {name:'删除',exact:true}).click()
    await page.getByRole('button', {name:'删除中…',exact:true}).waitFor()
    assert.equal(await page.getByRole('textbox', {name:'搜索收藏',exact:true}).isDisabled(), true)
    assert.equal(await page.locator('.favorite footer button:enabled').count(), 0)
    const before = await page.evaluate(() => window.__contentFixture.calls.filter(item=>item.url==='/front/api/favorite/list').length)
    await page.locator('.favorite-search').dispatchEvent('submit')
    assert.equal(await page.evaluate(() => window.__contentFixture.calls.filter(item=>item.url==='/front/api/favorite/list').length), before, 'Programmatic submit cannot race a pending delete')
    await screenshot(page, `favorites-delete-pending-${width}`)
    await page.evaluate(() => window.__contentFixture.release('delete'))
    await page.waitForFunction(() => document.querySelectorAll('.favorite').length===2)
    assert.equal(await page.getByRole('button', {name:'搜索',exact:true}).isDisabled(), true, 'Delete lock covers the following list refresh')
    await page.evaluate(() => window.__contentFixture.release('favorite-list'))
    await page.waitForFunction(() => !document.querySelector('.favorite-search button').disabled)
    await page.getByText('收藏已删除', {exact:true}).waitFor()
    assert.deepEqual(await page.evaluate(() => window.__contentFixture.writes), [{url:'/front/api/favorite/delete',data:{id:3}}])
    assert.equal(await page.locator('.favorite').count(), 2)
    await page.evaluate(() => {window.__contentFixture.failures=['favorite-list']})
    await page.getByRole('button', {name:'搜索',exact:true}).click()
    await page.getByText('收藏加载失败，已保留当前内容，请重试', {exact:true}).waitFor()
    assert.equal(await page.locator('.favorite').count(), 2)
    await noOverflow(page, width)
    await screenshot(page, `favorites-partial-error-${width}`)
    await page.evaluate(() => {window.__contentFixture.failures=[]})
    await page.getByRole('button', {name:'重新加载',exact:true}).click()
    await page.waitForFunction(() => !document.querySelector('.favorite-search button').disabled)
    assert.equal(await page.getByRole('alert').count(), 0)
    results.push({width,passed:true,syntheticDeletes:1,conversationEvents:1,forwarding:'stub only; no sending verified'})
  }
  assert.deepEqual(errors, [], 'No browser runtime errors')
  assert.deepEqual(blockedRequests, [], 'No attempted external or business network')
  const report = {fixture:true,scope:'Actual Discover/Favorites SFCs with production CSS; synthetic HTTP/SDK/identity/clipboard and confirmation/forward stubs',realAccountVerified:false,realSendingVerified:false,results,screenshots,browserErrors:errors,blockedRequests}
  writeFileSync(path.join(artifacts,'content-fixture-results.json'), JSON.stringify(report,null,2))
  console.log(JSON.stringify(report,null,2))
} finally { await browser?.close(); await new Promise(resolve=>server.close(resolve)) }
