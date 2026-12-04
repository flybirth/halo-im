import assert from 'node:assert/strict'
import { createServer } from 'node:http'
import { existsSync, mkdirSync, readFileSync, writeFileSync } from 'node:fs'
import path from 'node:path'
import { fileURLToPath, pathToFileURL } from 'node:url'
import { createDesktopCompiler, desktopStylesPlugin, nativeControlStyles } from '../build/native-controls.mjs'

// The original SFC and actual service run in Chromium. The only media source is
// an oscillator -> MediaStreamDestination, injected BEFORE mounting/importing.
// No microphone API, real SDK, credentials, business service or send is used.
const frontend = fileURLToPath(new URL('../../', import.meta.url))
const artifacts = path.join(frontend, 'dist/desktop-verification')
const filename = path.join(frontend, 'desktop/components/DesktopVoiceRecorder.vue')
const compiler = createDesktopCompiler(), scope = 'data-v-voice-browser-fixture'
const transformed = desktopStylesPlugin().transform(readFileSync(filename, 'utf8'), filename)
const { descriptor, errors } = compiler.parse(transformed.code, { filename })
assert.deepEqual(errors, [])
const component = compiler.compileScript(descriptor, { id: scope, inlineTemplate: true }).content.replace(/\bfrom\s+(['"])([^'"]+)\1/g, (_match, _quote, specifier) => {
  assert.ok(['vue', '../services/desktopVoiceCapture.js'].includes(specifier))
  return `from ${JSON.stringify(specifier === 'vue' ? 'vue' : '/capture.js')}`
})
const css = descriptor.styles.map(style => {
  const result = compiler.compileStyle({ source: style.content, filename, id: scope, scoped: style.scoped })
  assert.deepEqual(result.errors, []); return result.code
}).join('\n')
const modules = new Map([
  ['/component.js', component],
  ['/capture.js', readFileSync(path.join(frontend, 'desktop/services/desktopVoiceCapture.js'), 'utf8')],
  ['/vue.js', readFileSync(path.join(frontend, 'node_modules/vue/dist/vue.runtime.esm-browser.prod.js'), 'utf8')],
])
const html = `<!doctype html><html lang="zh-CN"><head><meta charset="utf-8"><title>合成语音离线验证</title><script type="importmap">{"imports":{"vue":"/vue.js"}}</script><link rel="stylesheet" href="/styles/linkx.css"><link rel="stylesheet" href="/desktop.css"><link rel="stylesheet" href="/voice.css"><style>html,body{margin:0;background:#f5f7fb}.fixture-label{padding:12px 24px;color:#66748b;font:12px var(--linkx-font-sans)}.fixture-workspace{width:min(760px,calc(100vw - 80px));margin:36px auto;padding:28px;border:1px solid #e5eaf1;border-radius:12px;box-sizing:border-box}.fixture-workspace h1{font-size:20px;margin-bottom:16px}.fixture-workspace>p{font-size:12px;color:#65758b}</style><script>
window.__voiceFixture={requests:0,trackStops:0,sourceCloses:0,prepared:[],closed:0,status:[],mode:'synthetic'};
Object.defineProperty(navigator.mediaDevices,'getUserMedia',{configurable:true,value:async()=>{
 const audit=window.__voiceFixture;audit.requests++;
 if(audit.mode==='denied')throw new DOMException('Synthetic permission rejection','NotAllowedError');
 const context=new AudioContext();const oscillator=context.createOscillator();const gain=context.createGain();gain.gain.value=.08;oscillator.frequency.value=440;
 const output=context.createMediaStreamDestination();oscillator.connect(gain).connect(output);oscillator.start();await context.resume();
 for(const track of output.stream.getTracks()){const original=track.stop.bind(track);let stopped=false;track.stop=()=>{if(stopped)return;stopped=true;original();audit.trackStops++;oscillator.stop();context.close().then(()=>audit.sourceCloses++);};}
 return output.stream;
}});
for(const key of ['WebSocket','EventSource'])window[key]=class{constructor(){throw new Error('Offline fixture forbids transport');}};
</script></head><body><div class="fixture-label">离线录音 UI 验证 · 浏览器生成合成音频 · 不使用真实麦克风 · 不发送消息</div><div id="app"></div><script type="module">
import{createApp,h,reactive}from'vue';import Recorder from'/component.js';Recorder.__scopeId=${JSON.stringify(scope)};
const props=reactive({active:true,disabled:false,contextKey:'fixture-owner:alice'});window.__voiceFixture.props=props;
createApp({render:()=>h('main',{class:'pc-workspace fixture-workspace'},[h('h1','桌面语音消息（合成验证）'),h('p','这是内嵌录音组件，不会弹出旧版大窗口。'),h(Recorder,{...props,onStatus:value=>window.__voiceFixture.status.push(value),onClose:()=>window.__voiceFixture.closed++,onPrepared:async value=>{const data=new Uint8Array(await value.file.arrayBuffer());window.__voiceFixture.prepared.push({name:value.file.name,type:value.file.type,declaredType:value.type,duration:value.duration,bytes:data.length,header:String.fromCharCode(...data.slice(0,4))});}})])}).mount('#app');
</script></body></html>`
const mime = { '.css': 'text/css', '.woff2': 'font/woff2', '.svg': 'image/svg+xml', '.png': 'image/png' }
const unexpectedRequests = [], errorsSeen = [], blockedRequests = []
const server = createServer((req, res) => {
  const pathname = new URL(req.url, 'http://127.0.0.1').pathname
  if (req.method !== 'GET') {unexpectedRequests.push(pathname);res.writeHead(405);res.end();return}
  if (pathname === '/') {res.setHeader('Content-Type','text/html; charset=utf-8');res.end(html);return}
  if (modules.has(pathname)) {res.setHeader('Content-Type','text/javascript');res.end(modules.get(pathname));return}
  if (pathname === '/desktop.css' || pathname === '/voice.css') {res.setHeader('Content-Type','text/css');res.end(pathname==='/voice.css'?css:nativeControlStyles(readFileSync(path.join(frontend,'desktop/desktop.css'),'utf8')));return}
  if (pathname === '/favicon.ico') {res.writeHead(204);res.end();return}
  if (/^\/(static\/fonts\/|styles\/)/.test(pathname)) {
    const file = path.resolve(frontend,'.'+decodeURIComponent(pathname)),relative=path.relative(frontend,file)
    if(!relative.startsWith('..')&&!path.isAbsolute(relative)&&existsSync(file)){res.setHeader('Content-Type',mime[path.extname(file)]||'application/octet-stream');res.end(readFileSync(file));return}
  }
  unexpectedRequests.push(pathname);res.writeHead(404);res.end()
})
await new Promise(resolve=>server.listen(0,'127.0.0.1',resolve))
const origin=`http://127.0.0.1:${server.address().port}`
const {chromium}=await import(process.env.LINKX_BROWSER_MODULE?pathToFileURL(process.env.LINKX_BROWSER_MODULE).href:'playwright-core')
let browser
const results=[]
mkdirSync(artifacts,{recursive:true})
try {
  browser=await chromium.launch({headless:true,...(process.env.LINKX_BROWSER_EXECUTABLE?{executablePath:process.env.LINKX_BROWSER_EXECUTABLE}:{})})
  const context=await browser.newContext({viewport:{width:1440,height:900},locale:'zh-CN',serviceWorkers:'block'})
  await context.route('**/*',route=>{
    const url=new URL(route.request().url());const allowed=url.origin===origin&&route.request().method()==='GET'&&(url.pathname==='/'||url.pathname==='/favicon.ico'||modules.has(url.pathname)||['/voice.css','/desktop.css'].includes(url.pathname)||/^\/(static\/fonts\/|styles\/)/.test(url.pathname))
    if(!allowed){blockedRequests.push(url.origin+url.pathname);return route.abort('blockedbyclient')}return route.continue()
  })
  const page=await context.newPage();page.setDefaultTimeout(10000);page.on('pageerror',error=>errorsSeen.push(error.message))
  for(const width of [1440,1024]){
    await page.setViewportSize({width,height:900});await page.goto(origin,{waitUntil:'networkidle'});await page.evaluate(()=>document.fonts.ready)
    assert.equal(await page.evaluate(()=>window.__voiceFixture.requests),0,'mount must not ask for microphone')
    await page.getByRole('button',{name:'开始录音',exact:true}).click()
    await page.waitForFunction(()=>Number(document.querySelector('progress')?.value)>=1.3)
    await page.screenshot({path:path.join(artifacts,`voice-fixture-recording-${width}.png`)})
    await page.getByRole('button',{name:'停止录音',exact:true}).click()
    await page.getByRole('button',{name:'使用语音',exact:true}).waitFor()
    await page.waitForFunction(()=>document.querySelector('audio')?.readyState>=1)
    const audio=await page.locator('audio').evaluate(element=>({duration:element.duration,source:element.currentSrc}))
    assert.ok(audio.duration>=1&&audio.duration<5);assert.ok(audio.source.startsWith('blob:'))
    assert.equal(await page.evaluate(()=>window.__voiceFixture.prepared.length),0,'recording stop cannot auto-send')
    assert.equal(await page.evaluate(()=>window.__voiceFixture.trackStops),1)
    await page.locator('audio').evaluate(async element=>{await element.play();element.pause()})
    await page.screenshot({path:path.join(artifacts,`voice-fixture-preview-${width}.png`)})
    assert.equal(await page.locator('.pc-voice-recorder').evaluate(element=>element.scrollWidth<=element.clientWidth+1),true)
    await page.getByRole('button',{name:'使用语音',exact:true}).click()
    await page.waitForFunction(()=>window.__voiceFixture.prepared.length===1)
    const payload=await page.evaluate(()=>window.__voiceFixture.prepared[0])
    assert.equal(payload.header,'RIFF');assert.equal(payload.type,'audio/wav');assert.equal(payload.declaredType,'audio/wav');assert.match(payload.name,/\.wav$/)
    await page.getByRole('button',{name:'开始录音',exact:true}).click()
    await page.getByRole('button',{name:'停止录音',exact:true}).waitFor()
    await page.evaluate(()=>{window.__voiceFixture.props.contextKey='fixture-owner:bob'})
    await page.getByRole('button',{name:'开始录音',exact:true}).waitFor()
    assert.equal(await page.evaluate(()=>window.__voiceFixture.trackStops),2)
    assert.equal(await page.evaluate(()=>window.__voiceFixture.prepared.length),1)
    await page.evaluate(()=>{window.__voiceFixture.mode='denied'})
    await page.getByRole('button',{name:'开始录音',exact:true}).click()
    await page.getByRole('alert').filter({hasText:'麦克风权限未开启'}).waitFor()
    await page.screenshot({path:path.join(artifacts,`voice-fixture-permission-${width}.png`)})
    assert.equal(await page.locator('uni-button,uni-audio,uni-progress').count(),0)
    results.push({width,result:'PASS',payload,syntheticStreamRequests:await page.evaluate(()=>window.__voiceFixture.requests),realMicrophoneRequests:0,realMessagesSent:0,checks:['no permission request on mount','real MediaRecorder to local WAV conversion','native audio metadata and local preview playback','explicit prepared only','context switch stops tracks','Chinese permission feedback','native controls and no horizontal overflow']})
  }
  assert.deepEqual(errorsSeen,[]);assert.deepEqual(blockedRequests,[]);assert.deepEqual(unexpectedRequests,[])
  writeFileSync(path.join(artifacts,'voice-fixture-results.json'),JSON.stringify({scope:'Original recorder component/service, synthetic oscillator only; NOT real microphone/cross-device/SDK delivery acceptance',results,errorsSeen,blockedRequests,unexpectedRequests},null,2))
  console.log('Desktop voice browser: 1440/1024 PASS; actual MediaRecorder→WAV→audio preview, synthetic input only. Evidence: dist/desktop-verification/voice-fixture-*')
}finally{if(browser)await browser.close();await new Promise(resolve=>server.close(resolve))}
