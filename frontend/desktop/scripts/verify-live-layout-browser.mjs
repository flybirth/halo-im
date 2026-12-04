import assert from 'node:assert/strict'
import { mkdirSync, readFileSync, writeFileSync } from 'node:fs'
import path from 'node:path'
import { fileURLToPath, pathToFileURL } from 'node:url'

// Run against the canonical `npm run dev:h5` server. Only this isolated browser
// context receives fixtures. The actual Uni-compiled live pages, controls,
// templates, styles and discussion component are retained, not media-shell stubs.
// State is synthetic: this is layout/input regression, NOT streaming acceptance.
const frontend = fileURLToPath(new URL('../../', import.meta.url))
const origin = process.env.LINKX_LAYOUT_ORIGIN || 'http://127.0.0.1:5173'
assert.ok(/^http:\/\/127\.0\.0\.1:\d+$/.test(origin), 'Only a loopback H5 development server is allowed')
const artifactRoot = path.join(frontend, 'dist/desktop-verification')
mkdirSync(artifactRoot, { recursive: true })
const apiNames = [...readFileSync(path.join(frontend, 'api/live.js'), 'utf8').matchAll(/export const (\w+)/g)].map(match => match[1])
const fixtures = {
  '/__live-layout/api.js': apiNames.map(name => `export const ${name}=()=>{throw Error('Legacy API prohibited in layout fixture')};`).join('\n'),
  '/__live-layout/business.js': `
    export function createDesktopMediaBusiness(){return {dispose(){},async get(url){
      window.fixture.reads.push(url);
      if(url.endsWith('/access'))return {code:0,data:{can_start:true,active:null}};
      if(url.endsWith('/list'))return {code:0,data:[]};
      if(url.endsWith('/status'))return {code:0,data:{stream_id:'live_layout_fixture',title:'合成直播布局检查',status:'pending'}};
      if(url.endsWith('/chat'))return {code:0,data:{messages:[]}};
      if(url.endsWith('/interaction'))return {code:0,data:{status:'pending',participants:[]}};
      throw Error('Unexpected fixture read '+url);
    },async post(){window.fixture.writes++;throw Error('Layout fixture prohibits writes')}}}
  `,
  '/__live-layout/runtime.js': `
    export const getIMUserID=()=> 'layout-user',getAuthSessionID=()=> 'layout-session';
    export const isNativeAppRuntime=()=>false;
    export const captureLiveScreen=()=>{window.fixture.media++;throw Error('No capture in layout fixture')},stopCapture=()=>{};
    export const shareLiveSession=()=>{window.fixture.writes++;throw Error('No sharing in layout fixture')};
    export default {isConnected:()=>true,on:()=>()=>{},subscribe:async()=>()=>{}};
  `,
  '/__live-layout/sdk.js': `const deny=()=>{window.fixture.media++;throw Error('No SDK in layout fixture')};export default {create:deny,TYPE:{},EVENT:{}};export const CDNStreaming={},PublishMode={},LEBPlayer={};`,
}
const html = `<!doctype html><html lang="zh-CN"><head><meta charset="utf-8">
  <link rel="stylesheet" href="/styles/linkx.css"><link rel="stylesheet" href="/desktop/desktop.css">
  <style>html,body,#app{height:100%;margin:0;overflow:hidden}.pc-workspace{height:100%;display:grid;grid-template-columns:160px minmax(0,1fr)}.fixture-sidebar{padding:24px;background:#f7f9fc;border-right:1px solid #e5eaf1}.fixture-main{display:flex;flex-direction:column;min-width:0;min-height:0}.fixture-heading{height:68px;padding:20px;flex:none;border-bottom:1px solid #e5eaf1}.fixture-body{min-height:0;flex:1;overflow:hidden}@media(max-width:1180px){.pc-workspace{grid-template-columns:82px minmax(0,1fr)}}</style>
  </head><body><div id="app"></div><script type="module">
  import '/pages-json-js';
  import {createVueApp,h,ref,nextTick} from '/node_modules/@dcloudio/uni-h5-vue/dist/vue.runtime.esm.js';
  import Studio from '/pages/live/index.vue';import Watch from '/pages/live/watch.vue';
  const kind=ref('studio');window.fixture.switchTo=async value=>{kind.value=value;await nextTick()};
  createVueApp({setup(){return()=>h('main',{class:'pc-workspace'},[
    h('aside',{class:'fixture-sidebar'},'布局回归'),h('section',{class:'fixture-main'},[
      h('header',{class:'fixture-heading'},'真实直播组件 · 合成状态 · 不采集、不推流'),
      h('div',{class:'fixture-body'},[kind.value==='studio'?h(Studio,{desktopMode:true}):h(Watch,{desktopMode:true,desktopOptions:{stream_id:'live_layout_fixture'}})])])])}}).mount('#app');
  </script></body></html>`

const { chromium } = await import(process.env.LINKX_BROWSER_MODULE ? pathToFileURL(process.env.LINKX_BROWSER_MODULE).href : 'playwright-core')
const browser = await chromium.launch({headless:true,...(process.env.LINKX_BROWSER_EXECUTABLE ? {executablePath:process.env.LINKX_BROWSER_EXECUTABLE} : {executablePath:'C:/Program Files/Google/Chrome/Application/chrome.exe'})})
const results = [], errors = [], blocked = []
let page
try {
  const context = await browser.newContext({viewport:{width:1440,height:960},locale:'zh-CN',serviceWorkers:'block'})
  await context.addInitScript(() => {
    window.fixture={refs:{},reads:[],writes:0,media:0}
    const deny=()=>{window.fixture.media++;throw Error('Layout fixture prohibits media')}
    Object.defineProperty(navigator,'mediaDevices',{configurable:true,value:{getUserMedia:deny,getDisplayMedia:deny,enumerateDevices:deny}})
    window.RTCPeerConnection=class{constructor(){deny()}}
  })
  await context.route('**/*', async route => {
    const url = new URL(route.request().url())
    if (url.origin !== origin) { blocked.push(url.origin); return route.abort() }
    if (url.pathname === '/__live-layout') return route.fulfill({contentType:'text/html; charset=utf-8',body:html})
    if (fixtures[url.pathname]) return route.fulfill({contentType:'text/javascript',body:fixtures[url.pathname]})
    if (url.pathname.startsWith('/front/') || !['GET','HEAD'].includes(route.request().method())) { blocked.push(url.pathname); return route.abort() }
    if (/^\/pages\/live\/(index|watch)\.vue$/.test(url.pathname) && !url.searchParams.has('vue')) {
      const response = await route.fetch()
      let body = await response.text()
      const aliases = {
        '/api/live.js':'/__live-layout/api.js',
        '/desktop/services/desktopMediaBusiness.js':'/__live-layout/business.js',
        '/utils/storage.js':'/__live-layout/runtime.js',
        '/services/system-realtime.js':'/__live-layout/runtime.js',
        '/services/native-trtc.js':'/__live-layout/runtime.js',
        '/utils/liveCapture.js':'/__live-layout/runtime.js',
        '/utils/liveShare.js':'/__live-layout/runtime.js',
      }
      body = body.replace(/(from\s+)(['"])([^'"]+)\2/g, (whole,prefix,quote,dependency) => {
        const pathname=dependency.split('?')[0]
        if(aliases[pathname])return `${prefix}${quote}${aliases[pathname]}${quote}`
        if(/trtc-sdk-v5/.test(pathname))return `${prefix}${quote}/__live-layout/sdk.js${quote}`
        return whole
      })
      assert.ok(body.includes('return __returned__'), 'Expected Uni development SFC state; do not replace the real component with a stub')
      body=body.replace('return __returned__',`window.fixture.refs.${url.pathname.includes('/index.')?'studio':'watch'}=__returned__;return __returned__`)
      return route.fulfill({response,body})
    }
    return route.continue()
  })
  page = await context.newPage()
  page.on('pageerror', error => errors.push(error.message))
  page.setDefaultTimeout(15000)
  const screenshot = async (name,width) => {
    const filename=`live-layout-${name}-${width}.png`
    await page.screenshot({path:path.join(artifactRoot,filename),fullPage:true})
    return filename
  }
  const noOverflow = async () => {
    const overflow=await page.evaluate(()=>({window:innerWidth,document:document.documentElement.scrollWidth,body:document.body.scrollWidth}))
    assert.ok(overflow.document<=overflow.window+1 && overflow.body<=overflow.window+1,JSON.stringify(overflow))
  }
  const inside = (child,parent,label) => assert.ok(child.x>=parent.x-1 && child.x+child.width<=parent.x+parent.width+1,`${label} escapes parent: ${JSON.stringify({child,parent})}`)
  for (const width of [1440,1024]) {
    await page.setViewportSize({width,height:960})
    await page.goto(`${origin}/__live-layout`,{waitUntil:'networkidle'})
    await page.locator('.studio-card').waitFor()
    const card = await page.locator('.studio-card').boundingBox()
    const content = await page.locator('.live-content').boundingBox()
    const top = await page.locator('.studio-top').boundingBox()
    assert.ok(card.width>=content.width-42,'Studio must use full content width, not the old right-hand grid cell')
    assert.ok(top.width>=700,'Idle studio must not reserve an empty discussion column')
    const title = page.locator('.title-input input')
    await title.fill('电脑开播布局回归标题')
    assert.equal(await title.inputValue(),'电脑开播布局回归标题')
    assert.equal(await page.evaluate(()=>window.fixture.refs.studio.title.value),'电脑开播布局回归标题','Actual Uni input v-model must update the real page state')
    assert.ok((await title.boundingBox()).width>=280)
    assert.ok((await page.locator('.studio-heading .card-title').boundingBox()).height<=30)
    const buttons=await page.locator('.studio-actions uni-button,.desktop-device-row uni-button').evaluateAll(nodes=>nodes.map(node=>({text:node.textContent,client:node.clientWidth,scroll:node.scrollWidth})))
    for(const button of buttons)assert.ok(button.scroll<=button.client+1,JSON.stringify(button))
    await noOverflow()
    results.push({width,state:'studio-idle',screenshot:await screenshot('studio-idle',width)})

    await page.evaluate(()=>{
      const state=window.fixture.refs.studio
      state.liveSession.value={id:'layout-only',stream_id:'live_layout_fixture',title:'合成直播布局检查'}
      state.clientState.value='live';state.cameraEnabled.value=true;state.microphoneEnabled.value=true
      state.participants.value=[{user_id:'layout-guest',name:'合成连麦嘉宾',status:'pending'}]
      state.chatMessages.value=[{id:1,userName:'合成观众',text:'布局回归，不向真实直播发送',time:'10:00'}]
    })
    await page.locator('.studio-card.has-live-session').waitFor()
    const liveCard=await page.locator('.studio-card').boundingBox(),liveTop=await page.locator('.studio-top').boundingBox(),panels=await page.locator('.studio-panels').boundingBox()
    assert.ok(liveTop.width>=450,'Live preview must remain wide enough at 1024px')
    inside(liveTop,liveCard,'studio top');inside(panels,liveCard,'studio panels')
    assert.ok(panels.x>=liveTop.x+liveTop.width,'Discussion must be alongside the preview')
    await page.getByRole('textbox',{name:'直播讨论内容'}).fill('本地草稿，不发送')
    await noOverflow()
    results.push({width,state:'studio-live',screenshot:await screenshot('studio-live',width)})
    await page.evaluate(()=>{const s=window.fixture.refs.studio;s.clientState.value='idle';s.publisherNotice.value='直播服务暂不可用，请检查云端直播配置。'})
    await page.locator('.resume-banner').waitFor()
    await page.getByText('恢复直播',{exact:true}).scrollIntoViewIfNeeded()
    await noOverflow()
    results.push({width,state:'studio-error',screenshot:await screenshot('studio-error',width)})

    await page.evaluate(()=>window.fixture.switchTo('watch'))
    await page.locator('.desktop-live-watch').waitFor()
    await page.waitForFunction(()=>window.fixture.refs.watch && !window.fixture.refs.watch.loading.value)
    await page.evaluate(()=>{
      const s=window.fixture.refs.watch;s.stopWatchPolls();s.liveStatus.value='live';s.playing.value=true;s.canCohost.value=true;s.error.value='';
      s.chatMessages.value=[{id:1,userName:'合成主播',text:'观看页布局检查',time:'10:00'}]
    })
    await page.getByText('申请连麦',{exact:true}).waitFor()
    const player=await page.locator('.player-shell').boundingBox(),side=await page.locator('.watch-side').boundingBox(),actions=await page.locator('.watch-actions').boundingBox()
    assert.ok(player.width>=550 && player.height>=500,'Watch viewport must keep a useful size')
    assert.ok(side.x>=player.x+player.width,'Discussion must not cover the video')
    assert.ok(actions.y>=player.y+player.height-1,'Watch actions must remain below the video')
    await page.getByRole('textbox',{name:'直播讨论内容'}).fill('观看端本地草稿')
    await noOverflow()
    results.push({width,state:'watch-live',screenshot:await screenshot('watch-live',width)})
    await page.evaluate(()=>{const s=window.fixture.refs.watch;s.playing.value=false;s.error.value='合成连接异常，请重新连接';s.loading.value=false})
    const retry=page.getByText('重新连接',{exact:true})
    await retry.waitFor()
    const retryBox=await retry.boundingBox()
    inside(retryBox,player,'Retry button');assert.ok(retryBox.y>=player.y && retryBox.y+retryBox.height<=player.y+player.height)
    assert.ok(retryBox.y+retryBox.height<actions.y,'Error actions must not overlap bottom actions')
    await noOverflow()
    results.push({width,state:'watch-error',screenshot:await screenshot('watch-error',width)})
    assert.deepEqual(await page.evaluate(()=>({writes:window.fixture.writes,media:window.fixture.media})),{writes:0,media:0})
    console.log(`PASS ${width}px actual Uni studio/watch: idle/live/error, input v-model, usable preview/discussion, no horizontal overflow`)
  }
  assert.deepEqual(errors,[])
  assert.deepEqual(blocked,[])
  writeFileSync(path.join(artifactRoot,'live-layout-results.json'),JSON.stringify({scope:'Real Uni-compiled live pages and discussion; synthetic business/state only; no streaming acceptance',results,errors,blocked},null,2))
} catch (error) {
  if (page) await page.screenshot({path:path.join(artifactRoot,'live-layout-failure.png'),fullPage:true}).catch(()=>{})
  writeFileSync(path.join(artifactRoot,'live-layout-results.json'),JSON.stringify({scope:'Actual Uni pages with isolated synthetic API/state; not streaming acceptance',status:'FAIL',failure:error.message,results,errors,blocked},null,2))
  throw error
} finally { await browser.close() }
