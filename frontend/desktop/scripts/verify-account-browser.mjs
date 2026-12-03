import assert from 'node:assert/strict'
import { createServer } from 'node:http'
import { existsSync, mkdirSync, readFileSync, writeFileSync } from 'node:fs'
import path from 'node:path'
import { fileURLToPath, pathToFileURL } from 'node:url'
import { createDesktopCompiler, desktopStylesPlugin, nativeControlStyles } from '../build/native-controls.mjs'
const root = fileURLToPath(new URL('../../', import.meta.url)), artifacts = path.join(root, 'dist/desktop-verification')
const compiler = createDesktopCompiler(), filename = path.join(root, 'desktop/components/DesktopAccount.vue'), scope = 'data-v-account-fixture'
const { descriptor, errors } = compiler.parse(desktopStylesPlugin().transform(readFileSync(filename,'utf8'),filename).code,{filename})
assert.deepEqual(errors,[])
const imports = new Map([
  ['vue','vue'],['@/config/index.js','/config.js'],['@/utils/storage.js','/storage.js'],['@/composables/useIMSDK.js','/sdk.js'],
  ['@/store/user.js','/stores.js'],['@/store/conversation.js','/stores.js'],['@/store/message.js','/stores.js'],['@/store/contact.js','/stores.js'],
  ['@/utils/appVersion.js','/version.js'],['../navigation.js','/navigation.js'],['../services/desktopBusiness.js','/business.js'],
  ['../services/desktopAccount.js','/account.js'],['../services/desktopNotifications.js','/notifications.js'],
])
const component = compiler.compileScript(descriptor,{id:scope,inlineTemplate:true}).content.replace(/\bfrom\s+(['"])([^'"]+)\1/g,(_match,_quote,specifier)=>{assert.ok(imports.has(specifier),`Unexpected import: ${specifier}`);return `from ${JSON.stringify(imports.get(specifier))}`})
const css = descriptor.styles.map(style=>compiler.compileStyle({source:style.content,filename,id:scope,scoped:style.scoped}).code).join('\n')
const modules = new Map([
  ['/component.js',component],['/__vue.js',readFileSync(path.join(root,'node_modules/vue/dist/vue.runtime.esm-browser.prod.js'),'utf8')],
  ['/business.js',readFileSync(path.join(root,'desktop/services/desktopBusiness.js'),'utf8')],['/account.js',readFileSync(path.join(root,'desktop/services/desktopAccount.js'),'utf8')],
  ['/notifications.js',readFileSync(path.join(root,'desktop/services/desktopNotifications.js'),'utf8')],['/navigation.js',readFileSync(path.join(root,'desktop/navigation.js'),'utf8')],
  ['/config.js',`export default {initializeRuntimeOrigin:async()=>{},getBusinessUrl:()=> 'https://fixture.invalid'};`],
  ['/version.js',`export const getBundledAppVersionName=()=> 'fixture';`],
  ['/storage.js',`export const getIMUserID=()=>window.__accountFixture.owner,getAuthSessionID=()=>window.__accountFixture.session,getBusinessToken=()=> 'synthetic-token',clearAuth=()=>{window.__accountFixture.owner=''};`],
  ['/sdk.js',`export const getLoginUserIDSync=()=>window.__accountFixture.owner,isIMSessionReady=()=>true,setSelfInfo=async value=>window.__accountFixture.sdk.push(value),logoutSDK=async()=>{};`],
  ['/stores.js',`import {reactive} from 'vue';const state=reactive({selfInfo:{nickname:'合成用户'},resetUserState(){this.selfInfo={}},resetConversationState(){},resetMessageState(){},resetContactState(){}});export const useUserStore=()=>state,useConversationStore=()=>state,useMessageStore=()=>state,useContactStore=()=>state;`],
])
const html = `<!doctype html><html lang="zh-CN"><head><meta charset="utf-8"><script type="importmap">{"imports":{"vue":"/__vue.js"}}</script><link rel="stylesheet" href="/styles/linkx.css"><link rel="stylesheet" href="/desktop.css"><link rel="stylesheet" href="/component.css"><style>html,body,#app{margin:0;height:100%;overflow:hidden}.fixture-root{height:100%;overflow:hidden}</style></head><body><div id="app"></div><script type="module">
import {createApp,h,ref} from 'vue';import Account from '/component.js';
window.__accountFixture={owner:'synthetic-owner',session:'synthetic-session',calls:[],sdk:[],clipboard:'',permission:'default'};
const state=window.__accountFixture;
Object.defineProperty(navigator,'clipboard',{configurable:true,value:{writeText:async text=>{state.clipboard=text}}});
class FixtureNotification{static get permission(){return state.permission}static async requestPermission(){state.permission='granted';return 'granted'}};window.Notification=FixtureNotification;
window.uni={showModal:async()=>({confirm:false}),$emit(){},reLaunch(){throw new Error('Real navigation prohibited')}};
const profile={nickname:'合成用户',registration_no:'1234567890',gender:0,birthday:'2000-01-01',signature:'仅用于本机离线验证'};
window.fetch=async (url,options)=>{
 if(new URL(url).origin!=='https://fixture.invalid') throw new Error('Unexpected fetch origin');
 const route=new URL(url).pathname, data=options.body instanceof FormData?Object.fromEntries(options.body):options.body?JSON.parse(options.body):{};
 state.calls.push({route,method:options.method,data});
 if(state.delay===route) await new Promise(resolve=>{state.resolve=resolve});
 let value={};
 if(route==='/front/api/user/profile')value={...profile};
 else if(route==='/front/api/user/update_profile'){Object.assign(profile,data);value={...profile}}
 else if(route==='/front/api/user/upload_avatar')value={avatar:'https://fixture.invalid/synthetic-avatar.png'};
 else if(route==='/front/api/user/privacy')value={online_visibility:1,group_invite_permission:1,allow_group_friend_add:0,...data};
 else if(route==='/front/api/user/invite_info')value={invite_code:'FIXTURE12',invite_link:'https://fixture.invalid/register?invitation_code=FIXTURE12',stats:{total:12,today:2,week:5,active:10},trend:[{date:'2026-10-18',label:'10/18',count:2},{date:'2026-10-19',label:'10/19',count:3}],records:[{id:1,nickname:'受邀好友（合成）',registration_no_masked:'123****890',status_label:'有效',created_at:'2026-10-19 10:00'}]};
 else if(!['/front/api/user/change_password','/front/api/user/feedback','/front/api/logout'].includes(route))throw new Error('Unexpected fixture operation '+route);
 return {ok:true,status:200,json:async()=>({code:0,data:value})};
};
Account.__scopeId=${JSON.stringify(scope)};const active=ref(true);state.setActive=value=>active.value=value;
createApp({render:()=>h('main',{class:'pc-workspace fixture-root'},[h(Account,{active:active.value})])}).mount('#app');
</script></body></html>`
const mime={'.css':'text/css','.js':'text/javascript','.png':'image/png','.woff2':'font/woff2'}
const server=createServer((req,res)=>{
 const name=new URL(req.url,'http://127.0.0.1').pathname
 if(name==='/'){res.setHeader('Content-Type','text/html; charset=utf-8');res.end(html);return}
 if(modules.has(name)){res.setHeader('Content-Type','text/javascript');res.end(modules.get(name));return}
 if(name==='/component.css'||name==='/desktop.css'){res.setHeader('Content-Type','text/css');res.end(name==='/component.css'?css:nativeControlStyles(readFileSync(path.join(root,'desktop/desktop.css'),'utf8')));return}
 if(/^\/(styles|static\/(fonts|images|icons))\//.test(name)){const file=path.resolve(root,`.${decodeURIComponent(name)}`);if(!path.relative(root,file).startsWith('..')&&existsSync(file)){res.setHeader('Content-Type',mime[path.extname(file)]||'application/octet-stream');res.end(readFileSync(file));return}}
 res.writeHead(404);res.end()
})
await new Promise(resolve=>server.listen(0,'127.0.0.1',resolve));const origin=`http://127.0.0.1:${server.address().port}`
const {chromium}=await import(process.env.LINKX_BROWSER_MODULE?pathToFileURL(process.env.LINKX_BROWSER_MODULE).href:'playwright-core')
let browser;const failures=[],blocked=[],screenshots=[],checks=[]
mkdirSync(artifacts,{recursive:true})
try{
 browser=await chromium.launch({headless:true,...(process.env.LINKX_BROWSER_EXECUTABLE?{executablePath:process.env.LINKX_BROWSER_EXECUTABLE}:{})})
 const context=await browser.newContext({locale:'zh-CN',serviceWorkers:'block'})
 await context.route('**/*',route=>{if(new URL(route.request().url()).origin!==origin){blocked.push(route.request().url());return route.abort('blockedbyclient')}return route.continue()})
 const page=await context.newPage();page.on('pageerror',error=>failures.push(error.message))
 for(const width of [1440,1024,780]){
  await page.setViewportSize({width,height:960});await page.goto(origin,{waitUntil:'networkidle'});await page.getByRole('heading',{name:'个人资料',exact:true}).waitFor()
  await page.getByLabel('昵称',{exact:true}).fill('修改后的合成昵称');await page.getByRole('button',{name:'保存修改',exact:true}).click();await page.getByRole('status').filter({hasText:'个人资料已保存'}).waitFor()
  assert.equal(await page.locator('uni-input,uni-button,uni-textarea,uni-form').count(),0)
  const overflow=await page.evaluate(()=>document.documentElement.scrollWidth>innerWidth+1);assert.equal(overflow,false)
  await page.getByRole('button',{name:'隐私',exact:true}).click();await page.getByLabel('谁可以查看我的在线状态').selectOption('2');await page.getByRole('button',{name:'保存隐私设置'}).click();await page.getByText('隐私设置已保存',{exact:true}).waitFor()
  const privacy=await page.evaluate(()=>window.__accountFixture.calls.findLast(row=>row.route.endsWith('/privacy')&&row.method==='POST').data);assert.equal(privacy.online_visibility,2);assert.equal(privacy.allow_group_friend_add,false)
  await page.getByRole('button',{name:'账号安全',exact:true}).click();await page.getByLabel('当前密码',{exact:true}).fill('old123');await page.getByLabel('新密码',{exact:true}).fill('next123');await page.getByLabel('再次输入新密码',{exact:true}).fill('wrong12');await page.getByRole('button',{name:'保存新密码'}).click();await page.getByRole('alert').filter({hasText:'两次输入的新密码不一致'}).waitFor()
  assert.equal(await page.evaluate(()=>window.__accountFixture.calls.filter(row=>row.route.endsWith('/change_password')).length),0)
  await page.getByLabel('再次输入新密码',{exact:true}).fill('next123');await page.getByRole('button',{name:'保存新密码'}).click();await page.getByText('密码已修改，请妥善保管新密码',{exact:true}).waitFor();assert.equal(await page.getByLabel('当前密码',{exact:true}).inputValue(),'')
  await page.getByRole('button',{name:'邀请好友',exact:true}).click();await page.getByRole('button',{name:'复制邀请码',exact:true}).click();await page.getByText('邀请码已复制',{exact:true}).waitFor();assert.equal(await page.evaluate(()=>window.__accountFixture.clipboard),'FIXTURE12')
  await page.getByRole('button',{name:'复制邀请链接',exact:true}).click();await page.getByText('邀请链接已复制',{exact:true}).waitFor()
  const invitationFile=path.join(artifacts,`account-invite-${width}.png`);await page.screenshot({path:invitationFile});screenshots.push(path.relative(root,invitationFile))
  await page.getByRole('button',{name:'消息通知',exact:true}).click();await page.getByRole('button',{name:'开启通知',exact:true}).click();await page.getByLabel('接收新消息提醒').waitFor();assert.equal(await page.getByLabel('接收新消息提醒').isChecked(),true);await page.getByLabel('接收新消息提醒').uncheck()
  await page.getByRole('button',{name:'帮助与反馈',exact:true}).click();await page.getByLabel('问题或建议').fill('合成反馈，不连接真实后台');await page.getByRole('button',{name:'提交反馈',exact:true}).click();await page.getByText('反馈已提交，感谢你的建议',{exact:true}).waitFor()
  await page.getByRole('button',{name:'关于 linkx',exact:true}).click();assert.equal(await page.getByText('当前线路：',{exact:false}).count(),0);await page.getByRole('button',{name:'版本信息',exact:true}).click({clickCount:5,delay:100});await page.getByText('当前线路：https://fixture.invalid',{exact:true}).waitFor()
  checks.push({width,profile:true,privacy:true,password:true,invitationCopy:true,notifications:true,feedback:true,versionHiddenReveal:true})
 }
 await page.getByRole('button',{name:'账号安全',exact:true}).click();await page.getByLabel('当前密码',{exact:true}).fill('sensitive');await page.evaluate(()=>window.__accountFixture.setActive(false));assert.equal(await page.getByLabel('当前密码',{exact:true}).inputValue(),'');await page.evaluate(()=>window.__accountFixture.setActive(true))
 assert.deepEqual(failures,[]);assert.deepEqual(blocked,[])
 writeFileSync(path.join(artifacts,'account-browser-result.json'),JSON.stringify({scope:'original desktop SFC; isolated synthetic transport, no real login or business writes',checks,screenshots,failures,blocked},null,2))
 console.log(`Desktop account original-SFC browser fixture: ${checks.length} sizes passed; no external requests.`)
}finally{await browser?.close();await new Promise(resolve=>server.close(resolve))}
