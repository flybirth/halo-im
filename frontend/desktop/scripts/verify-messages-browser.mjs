import assert from 'node:assert/strict'
import { createServer } from 'node:http'
import { existsSync, mkdirSync, readFileSync, writeFileSync } from 'node:fs'
import path from 'node:path'
import { fileURLToPath, pathToFileURL } from 'node:url'
import { createDesktopCompiler, desktopStylesPlugin, nativeControlStyles } from '../build/native-controls.mjs'

// Compile the production SFC/template/styles and real chat service. Only SDK,
// account and stores are synthetic. No saved login, SDK transport or backend is
// imported. Text submissions are intercepted in memory, never transmitted.
const frontend = fileURLToPath(new URL('../../', import.meta.url))
const artifacts = path.join(frontend, 'dist/desktop-verification')
const filename = path.join(frontend, 'desktop/components/DesktopMessages.vue')
const compiler = createDesktopCompiler()
const scope = 'data-v-messages-browser-fixture'
const imports = new Map([
  ['vue', 'vue'],
  ['../../store/conversation.js', '/fixtures/stores.js'],
  ['../../store/user.js', '/fixtures/stores.js'],
  ['../../store/call.js', '/fixtures/stores.js'],
  ['../../composables/useIMSDK.js', '/fixtures/sdk.js'],
  ['../../utils/imResponse.js', '/utils/imResponse.js'],
  ['../../utils/conversationHistoryClear.js', '/utils/conversationHistoryClear.js'],
  ['../../utils/groupAccess.js', '/utils/groupAccess.js'],
  ['../../utils/imError.js', '/utils/imError.js'],
  ['../../utils/imCommon.js', '/utils/imCommon.js'],
  ['../../utils/storage.js', '/fixtures/storage.js'],
  ['../services/desktopChat.js', '/desktop/services/desktopChat.js'],
  ['../services/desktopVoiceCapture.js', '/desktop/services/desktopVoiceCapture.js'],
  ['../services/desktopMessageSearch.js', '/desktop/services/desktopMessageSearch.js'],
  ['../services/desktopMentions.js', '/desktop/services/desktopMentions.js'],
  ['../services/desktopForward.js', '/desktop/services/desktopForward.js'],
  ['../services/desktopInbox.js', '/desktop/services/desktopInbox.js'],
  ['../services/desktopCamera.js', '/desktop/services/desktopCamera.js'],
  ['../services/desktopMessageActions.js', '/desktop/services/desktopMessageActions.js'],
  ['../services/desktopMessagePresentation.js', '/desktop/services/desktopMessagePresentation.js'],
  ['../../config/stickers.js', '/config/stickers.js'],
  ['../../api/request.js', '/fixtures/request.js'],
  ['../../api/openim.js', '/fixtures/membership.js'],
  ['@/api/openim.js', '/fixtures/membership.js'],
  ['@/composables/useIMSDK.js', '/fixtures/sdk.js'],
  ['@/utils/storage.js', '/fixtures/storage.js'],
])
const componentNames = ['DesktopMessages', 'DesktopVoiceRecorder', 'DesktopMessageSearch', 'DesktopMentionPicker', 'DesktopForwardDialog','DesktopCameraCapture','DesktopMessageActions','DesktopRichMessage']
for (const name of componentNames) imports.set(`./${name}.vue`, `/components/${name}.js`)
const componentModules = new Map(), styles = []
for (const name of componentNames) {
  const componentFilename = path.join(frontend, `desktop/components/${name}.vue`), id = name === 'DesktopMessages' ? scope : `${scope}-${name}`
  const transformed = desktopStylesPlugin().transform(readFileSync(componentFilename, 'utf8'), componentFilename)
  assert.ok(transformed, 'Use the production desktop native style preprocessor')
  const { descriptor, errors } = compiler.parse(transformed.code, { filename: componentFilename })
  assert.deepEqual(errors, [])
  const code = compiler.compileScript(descriptor, { id, inlineTemplate: true }).content.replace(/\bfrom\s+(['"])([^'"]+)\1/g, (_match, _quote, specifier) => {
    assert.ok(imports.has(specifier), `Unexpected application dependency in ${name}: ${specifier}`)
    return `from ${JSON.stringify(imports.get(specifier))}`
  }).replace('export default ', 'const __fixtureComponent = ')
  componentModules.set(`/components/${name}.js`, `${code}\n__fixtureComponent.__scopeId=${JSON.stringify(id)};export default __fixtureComponent;`)
  for (const style of descriptor.styles) {
    const result = compiler.compileStyle({ source: style.content, filename: componentFilename, id, scoped: style.scoped })
    assert.deepEqual(result.errors, []); styles.push(result.code)
  }
}
const component = componentModules.get('/components/DesktopMessages.js'), componentCss = styles.join('\n')

const dataModule = String.raw`
export const owner='fixture-owner';
const now=Date.now()-600000;
export function record(kind,data=''){window.__messagesFixture.calls.push({kind,data});}
export function denyWrite(){window.__messagesFixture.unexpectedWriteAttempts++;throw new Error('离线验证禁止业务写入');}
export const envelope=data=>({errCode:0,data:structuredClone(data)});
function text(id,sendID,recvID,content,index=0,groupID=''){return {clientMsgID:id,sendID,recvID,groupID,sessionType:groupID?3:1,sendTime:now+index*1000,status:2,contentType:101,textElem:{content},senderNickname:sendID===owner?'我的合成账号':'产品协作（合成）'};}
export const histories={
  'fixture-alice':[
    text('alice-1','fixture-alice-user',owner,'这是一组离线合成消息，用来检查聊天界面和键盘交互。',1),
    text('alice-2',owner,'fixture-alice-user','好的，草稿、中文输入与附件取消会逐项核对。',2),
    {...text('alice-file','fixture-alice-user',owner,'',3),contentType:105,fileElem:{fileName:'产品体验核对清单（合成文件）.pdf',fileSize:286720,sourceUrl:location.origin+'/fixtures/document.txt'}},
    {...text('alice-meeting','fixture-alice-user',owner,'',4),contentType:110,customElem:{data:JSON.stringify({customType:220,protocol:'linkx.meeting.invite.v1',title:'产品体验讨论（合成邀请）',meeting_code:'123456789'})}},
    text('alice-5','fixture-alice-user',owner,'较长消息也应自然换行，不挤压会话列表、不遮住发送入口。这段内容仅用于桌面布局验证，全部为合成数据，没有登录任何账号。',5),
  ],
  'fixture-bob':[
    text('bob-1','fixture-bob-user',owner,'设计讨论的独立合成历史，不应混入另一个会话。',1),
    {...text('bob-card','fixture-bob-user',owner,'',2),contentType:108,cardElem:{userID:'fixture-card-user',nickname:'离线联系人名片'}},
    {...text('bob-merged','fixture-bob-user',owner,'',3),contentType:107,mergeElem:{title:'离线合并记录',abstractList:['合成消息摘要'],multiMessage:[text('merge-child','fixture-bob-user',owner,'这是可展开的合并消息内容。',1)]}},
    {...text('bob-location','fixture-bob-user',owner,'',4),contentType:109,locationElem:{description:'合成位置（非真实地点）',latitude:22.3,longitude:114.2}},
    {...text('bob-sticker','fixture-bob-user',owner,'',5),contentType:110,customElem:{data:JSON.stringify({customType:210,protocol:'linkx.sticker.v1',sticker_id:'happy',pack_id:'linkx-classic',version:1,name:'开心',emoji:'😊'})}},
    {...text('bob-call','fixture-bob-user',owner,'',6),contentType:110,customElem:{extension:JSON.stringify({custom_type:200,payload:{call_type:'c100',duration_seconds:65,call_result:'hangup'}})}},
  ],
  'fixture-group':[
    text('group-1','fixture-colleague',owner,'群公告与消息在同一个工作区查看。',1,'fixture-group-id'),
    {...text('group-2',owner,'','这是一条合成的群聊消息。',2,'fixture-group-id'),seq:12},
  ],
  'fixture-left':[text('left-1','fixture-colleague',owner,'退出前的历史仍可查看；退出后不得显示输入框。',1,'fixture-left-id')],
};
export const conversations=[
  {conversationID:'fixture-alice',conversationType:1,userID:'fixture-alice-user',showName:'产品协作（合成）',unreadCount:3,isPinned:true},
  {conversationID:'fixture-bob',conversationType:1,userID:'fixture-bob-user',showName:'设计讨论（合成）',unreadCount:0},
  {conversationID:'fixture-group',conversationType:3,groupID:'fixture-group-id',showName:'项目讨论群（合成）',unreadCount:2},
  {conversationID:'fixture-left',conversationType:3,groupID:'fixture-left-id',showName:'已退出群聊（合成）',unreadCount:0},
].map(item=>({...item,faceURL:'',latestMsg:JSON.stringify(histories[item.conversationID].at(-1)),latestMsgSendTime:now+5000}));
export const groups={
  'fixture-group-id':{groupID:'fixture-group-id',groupName:'项目讨论群（合成）',memberCount:28,status:0,notification:'仅用于离线验证。不要发送真实消息，也不会加入真实群聊。'},
  'fixture-left-id':{groupID:'fixture-left-id',groupName:'已退出群聊（合成）',memberCount:12,status:0,notification:''},
};
`
const storesModule = String.raw`
import{reactive}from'vue';
import{owner,conversations,groups,record,denyWrite}from'/fixtures/data.js';
const access=reactive({'fixture-group-id':'member','fixture-left-id':'left'});
const store=reactive({conversationList:conversations,currentConversation:null,currentGroup:null,currentMemberInGroup:null,conversationLoadStatus:'ready',
 groupAccessState:id=>access[id]||'unavailable',
 setCurrentConversation(value){this.currentConversation=value;},
 setChatViewActive(value){record('local-view-active',value);},
 markConversationReadLocally(id){const item=this.conversationList.find(item=>item.conversationID===id);if(item)item.unreadCount=0;},
 updateConversations(items){for(const item of items){const i=this.conversationList.findIndex(value=>value.conversationID===item.conversationID);if(i>=0)this.conversationList[i]={...this.conversationList[i],...item};}},
 addNewConversations(items){for(const item of items)if(!this.conversationList.some(row=>row.conversationID===item.conversationID))this.conversationList.push(item);},removeConversation(id){this.conversationList=this.conversationList.filter(item=>item.conversationID!==id);},
 async getConversationList(){record('in-memory-conversations');},
 async getCurrentGroup(id){this.currentGroup=groups[id]||null;return this.currentGroup;},
 async getCurrentMemberInGroup(id){this.currentMemberInGroup=access[id]==='member'?{groupID:id,userID:owner,roleLevel:20,muteEndTime:0}:null;return access[id]||'unavailable';},
});
const user=reactive({selfInfo:{userID:owner,nickname:'我的合成账号'},isSyncing:false});
window.__messagesFixture.setGroupStatus=(id,status)=>{access[id]=status;};
export const useConversationStore=()=>store,useUserStore=()=>user,useCallStore=()=>({startOutgoing:denyWrite});
`
const sdkModule = String.raw`
import{owner,histories,groups,conversations,envelope,record,denyWrite}from'/fixtures/data.js';
const listeners=new Map();let sequence=0;
export const IMEvents=Object.fromEntries(['OnConnectSuccess','OnSyncServerFinish','OnConnectFailed','OnUserTokenExpired','OnUserTokenInvalid','OnKickedOffline','OnRecvNewMessages','OnNewRecvMessageRevoked','OnRecvC2CReadReceipt','OnRecvGroupReadReceipt','OnProgress'].map(name=>[name,name]));
window.__messagesFixture.emitSDK=(name,data)=>{for(const fn of listeners.get(name)||[])fn(envelope(data));};
export const IMSDK={
 on(name,fn){if(!listeners.has(name))listeners.set(name,new Set());listeners.get(name).add(fn);},
 off(name,fn){listeners.get(name)?.delete(fn);},
 async getAdvancedHistoryMessageList(params){record('in-memory-history',params.conversationID);if(!histories[params.conversationID])throw new Error('不存在此合成会话');return envelope({messageList:histories[params.conversationID],isEnd:true,lastMinSeq:0});},
 async getConversationListSplit({offset,count}){return envelope(conversations.slice(offset,offset+count));},
};
export const getLoginUserIDSync=()=>owner,isIMSessionReady=()=>true;
export const getConversationHistoryClearBoundary=()=>0,getConversationHistoryClearedIDs=()=>[];
export const getFriendList=async()=>envelope(conversations.filter(item=>item.conversationType===1).map(item=>({friendUserID:item.userID,nickname:item.showName})));
export const getJoinedGroupList=async()=>envelope([groups['fixture-group-id']]);
export const getBlackList=async()=>envelope([]);
export const checkFriend=async ids=>envelope(ids.map(userID=>({userID,result:1})));
export const getSpecifiedGroupsInfo=async ids=>envelope(ids.map(id=>groups[id]).filter(Boolean));
export const getSpecifiedGroupMembersInfo=async({groupID,userIDList})=>envelope(userIDList.map(userID=>({groupID,userID,nickname:userID===owner?'我的合成账号':'合成群成员',roleLevel:20,muteEndTime:0})));
export const getGroupMemberList=async({groupID})=>envelope([{groupID,userID:owner,nickname:'我的合成账号'},{groupID,userID:'fixture-colleague',nickname:'项目协调（合成）'},{groupID,userID:'fixture-design',nickname:'视觉设计（合成）'}]);
export const getAtAllTag=async()=>envelope('AtAllTag');
IMSDK.getSpecifiedGroupMembersInfo=getSpecifiedGroupMembersInfo;
export async function createTextMessage(content){record('create-text',content);return envelope({clientMsgID:'fixture-send-'+(++sequence),sendID:owner,status:1,contentType:101,sendTime:Date.now(),textElem:{content}});}
export async function sendMessage(params){
 window.__messagesFixture.interceptedSubmissions.push(structuredClone(params));
 return new Promise(resolve=>{window.__messagesFixture.releaseSubmission=()=>{resolve(envelope({...params.message,status:2,recvID:params.recvID,groupID:params.groupID,sessionType:params.groupID?3:1}));window.__messagesFixture.releaseSubmission=null;};});
}
export async function markConversationMessageAsRead(id){record('read-receipt-intercepted',id);return envelope({});}
export const createQuoteMessage=denyWrite,createImageMessage=denyWrite,createFileMessage=denyWrite,createSoundMessage=denyWrite,createForwardMessage=denyWrite,createCustomMessage=denyWrite,createTextAtMessage=denyWrite,revokeMessage=denyWrite,deleteMessage=denyWrite,deleteConversationAndDeleteAllMsg=denyWrite;
`
const modules = new Map([
  ...componentModules,
  ['/messages-component.js', component],
  ['/__vue.js', readFileSync(path.join(frontend, 'node_modules/vue/dist/vue.runtime.esm-browser.prod.js'), 'utf8')],
  ['/fixtures/data.js', dataModule],
  ['/fixtures/stores.js', storesModule],
  ['/fixtures/sdk.js', sdkModule],
  ['/fixtures/storage.js', "export const getIMUserID=()=> 'fixture-owner',isLoggedIn=()=>true,isOfficialCustomerService=()=>false,getAuthSessionID=()=> 'fixture-auth-session',getHiddenCustomerServiceUserIDs=()=>[];"],
  ['/fixtures/membership.js', "export const getAuthoritativeGroupMembership=async id=>id==='fixture-group-id',getGroupMessageReadStatus=async()=>({clientMsgID:'group-2',hasReadCount:25,unreadCount:1,readUserIDs:Array.from({length:25},(_,index)=>'fixture-reader-'+index),unreadUserIDs:['fixture-unread-user']});"],
  ['/fixtures/request.js',"import{denyWrite}from'/fixtures/data.js';export const post=denyWrite;export const get=async()=>({code:0,data:null});"],
  ['/__dayjs.js', `const module={exports:{}};const exports=module.exports;${readFileSync(path.join(frontend, 'node_modules/dayjs/dayjs.min.js'), 'utf8')}\nexport default module.exports;`],
])
for (const relative of ['desktop/services/desktopChat.js', 'desktop/services/desktopMessagePresentation.js', 'desktop/services/desktopVoiceCapture.js', 'desktop/services/desktopMessageSearch.js', 'desktop/services/desktopMentions.js', 'desktop/services/desktopForward.js','desktop/services/desktopInbox.js','desktop/services/desktopCamera.js','desktop/services/desktopMessageActions.js','config/stickers.js', 'utils/imResponse.js', 'utils/conversationHistoryClear.js', 'utils/imError.js', 'utils/groupAccess.js', 'utils/imCommon.js', 'config/constants.js']) modules.set('/'+relative, readFileSync(path.join(frontend, relative), 'utf8'))
const html = `<!doctype html><html lang="zh-CN"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><title>离线消息工作区验证</title><script type="importmap">{"imports":{"vue":"/__vue.js","dayjs":"/__dayjs.js"}}</script><link rel="stylesheet" href="/styles/linkx.css"><link rel="stylesheet" href="/desktop.css"><link rel="stylesheet" href="/messages.css"><style>html,body{margin:0;height:100%;overflow:hidden}.fixture-label{height:36px;padding:7px 20px;box-sizing:border-box;color:#6b7280;background:#f5f6f8;border-bottom:1px solid #e5e7eb;font:12px var(--linkx-font-sans)}#app{min-height:0;height:calc(100dvh - 36px)}.fixture-workspace{height:100%;width:100%}</style><script>window.__messagesFixture={calls:[],interceptedSubmissions:[],unexpectedWriteAttempts:0,navigations:[],transportAttempts:[]};window.uni={showModal:()=>{window.__messagesFixture.unexpectedWriteAttempts++;throw new Error('离线验证没有授权业务弹窗');}};for(const key of ['WebSocket','EventSource'])window[key]=class{constructor(){window.__messagesFixture.transportAttempts.push(key);throw new Error('离线验证禁止网络连接');}};</script></head><body><div class="fixture-label">离线 UI 验证 · 全部为合成数据 · 文本提交仅内存截获 · 不连接业务服务</div><div id="app"></div><script type="module">import{createApp,h}from'vue';import Messages from'/messages-component.js';Messages.__scopeId=${JSON.stringify(scope)};createApp({render:()=>h('main',{class:'pc-workspace fixture-workspace'},[h(Messages,{active:true,onNavigate:value=>window.__messagesFixture.navigations.push(value)})])}).mount('#app');</script></body></html>`
const mime = { '.css': 'text/css', '.js': 'text/javascript', '.png': 'image/png', '.svg': 'image/svg+xml', '.woff2': 'font/woff2' }
const unexpectedServerRequests = []
const server = createServer((request, response) => {
  const pathname = new URL(request.url, 'http://127.0.0.1').pathname
  if (request.method !== 'GET') { unexpectedServerRequests.push({method:request.method,path:pathname}); response.writeHead(405); response.end(); return }
  if (pathname === '/') { response.setHeader('Content-Type', 'text/html; charset=utf-8'); response.end(html); return }
  if (modules.has(pathname)) { response.setHeader('Content-Type', 'text/javascript'); response.end(modules.get(pathname)); return }
  if (pathname === '/messages.css' || pathname === '/desktop.css') {
    response.setHeader('Content-Type', 'text/css'); response.end(pathname === '/messages.css' ? componentCss : nativeControlStyles(readFileSync(path.join(frontend, 'desktop/desktop.css'), 'utf8'))); return
  }
  if (pathname === '/favicon.ico') { response.writeHead(204); response.end(); return }
  if (/^\/(static\/(fonts|icons)\/|styles\/)/.test(pathname)) {
    const file = path.resolve(frontend, `.${decodeURIComponent(pathname)}`)
    const relative = path.relative(frontend, file)
    if (!relative.startsWith('..') && !path.isAbsolute(relative) && existsSync(file)) { response.setHeader('Content-Type', mime[path.extname(file)] || 'application/octet-stream'); response.end(readFileSync(file)); return }
  }
  unexpectedServerRequests.push({method:request.method,path:pathname}); response.writeHead(404); response.end()
})
await new Promise(resolve => server.listen(0, '127.0.0.1', resolve))
const origin = `http://127.0.0.1:${server.address().port}`
const modulePath = process.env.LINKX_BROWSER_MODULE
const { chromium } = await import(modulePath ? pathToFileURL(modulePath).href : 'playwright-core')
let browser
const results = [], browserErrors = [], blockedRequests = [], screenshots = [], geometry = []
mkdirSync(artifacts, { recursive: true })
async function screenshot(page, name) {
  const output = path.join(artifacts, `messages-fixture-${name}.png`)
  await page.screenshot({ path: output, fullPage: true })
  screenshots.push(path.relative(frontend, output))
}
async function expectLayout(page, width) {
  const metrics = await page.evaluate(() => {
    const rect = selector => {const element=document.querySelector(selector);if(!element)return null;const box=element.getBoundingClientRect();return {width:box.width,height:box.height,top:box.top,bottom:box.bottom,overflow:element.scrollWidth-element.clientWidth};};
    const style=selector=>{const element=document.querySelector(selector);if(!element)return null;const css=getComputedStyle(element);return {background:css.backgroundColor,color:css.color,textAlign:css.textAlign,alignItems:css.alignItems,borderRadius:css.borderRadius};};
    return {viewport:innerWidth,height:innerHeight,page:document.documentElement.scrollWidth,workspace:rect('.desktop-messages'),sidebar:rect('.inbox'),thread:rect('.thread'),composer:rect('.composer'),messages:rect('.message-viewport'),readonly:rect('.readonly-panel'),avatarStyle:style('.message-avatar'),invitationStyle:style('.invite-card')};
  })
  assert.ok(metrics.page <= metrics.viewport+1, `page overflow: ${JSON.stringify(metrics)}`)
  assert.equal(Math.round(metrics.workspace.width), width)
  assert.equal(Math.round(metrics.sidebar.width), width<=1100?270:310)
  assert.ok(metrics.thread.width > 650, `thread squeezed at ${width}`)
  assert.ok(metrics.messages.height>250, `history squeezed at ${width}`)
  assert.equal(metrics.avatarStyle.background,'rgb(233, 239, 251)','message-avatar button must retain the rounded avatar background')
  assert.equal(metrics.avatarStyle.color,'rgb(82, 109, 154)','message-avatar initials must retain avatar color')
  assert.equal(metrics.avatarStyle.borderRadius,'11px')
  if(metrics.invitationStyle){
    assert.equal(metrics.invitationStyle.textAlign,'left')
    assert.equal(metrics.invitationStyle.alignItems,'flex-start','invitation card content must align left, not inherit generic button centering')
  }
  for (const item of [metrics.thread, metrics.messages, metrics.composer, metrics.readonly].filter(Boolean)) assert.ok(item.overflow<=1, `horizontal overflow at ${width}: ${JSON.stringify(metrics)}`)
  const bottom=metrics.composer||metrics.readonly
  assert.ok(bottom && bottom.bottom<=metrics.height+1 && bottom.top>=36, `composer/read-only panel outside viewport: ${JSON.stringify(metrics)}`)
  geometry.push(metrics)
}
async function submissionCount(page) {return page.evaluate(()=>window.__messagesFixture.interceptedSubmissions.length)}
async function selectConversation(page, title) {
  await page.locator('.conversation-item').filter({hasText:title}).click()
  await page.getByRole('heading',{name:title,exact:true}).waitFor()
  await page.locator('.message-row').first().waitFor()
}
try {
  browser = await chromium.launch({ headless:true, ...(process.env.LINKX_BROWSER_EXECUTABLE?{executablePath:process.env.LINKX_BROWSER_EXECUTABLE}:{}) })
  const context = await browser.newContext({viewport:{width:1440,height:960},locale:'zh-CN',serviceWorkers:'block'})
  await context.addInitScript(() => {
    window.__offlineMicrophoneRequests=0
    if(navigator.mediaDevices)Object.defineProperty(navigator.mediaDevices,'getUserMedia',{configurable:true,value:()=>{window.__offlineMicrophoneRequests++;throw new Error('离线消息验证禁止使用麦克风')}})
  })
  await context.route('**/*', route => {
    const url=new URL(route.request().url())
    const allowed=url.origin===origin && route.request().method()==='GET' && (url.pathname==='/' || url.pathname==='/favicon.ico' || modules.has(url.pathname) || ['/desktop.css','/messages.css'].includes(url.pathname) || /^\/(static\/(fonts|icons)\/|styles\/)/.test(url.pathname))
    if (!allowed) {blockedRequests.push({method:route.request().method(),host:url.hostname,path:url.pathname});return route.abort('blockedbyclient')}
    return route.continue()
  })
  const page=await context.newPage()
  page.setDefaultTimeout(10000)
  page.on('pageerror',error=>{browserErrors.push(error.message);console.error(`Fixture page error: ${error.message}`)})
  for (const width of [1440,1024]) {
    await page.setViewportSize({width,height:960})
    await context.addInitScript(()=>localStorage.removeItem('linkx.desktop.drafts.v1:fixture-owner'))
    await page.goto(origin,{waitUntil:'networkidle'})
    await page.locator('.conversation-item').first().waitFor()
    await page.evaluate(()=>document.fonts.ready)
    assert.deepEqual(browserErrors,[])
    assert.equal(await page.locator('.conversation-item').count(),4)
    assert.equal(await page.locator('.desktop-messages uni-input,.desktop-messages uni-button,.desktop-messages uni-form,.desktop-messages uni-textarea').count(),0)
    assert.equal(await page.locator('.empty-thread').count(),1)
    const search=page.getByRole('textbox',{name:'搜索会话'})
    await search.fill('设计')
    assert.equal(await page.locator('.conversation-item').count(),1)
    await search.fill('不存在的合成会话')
    await page.getByText('没有找到相关会话',{exact:true}).waitFor()
    await page.getByRole('button',{name:'清除搜索',exact:true}).click()
    assert.equal(await page.locator('.conversation-item').count(),4)
    await page.locator('.inbox-filters button').filter({hasText:'未读'}).click()
    assert.equal(await page.locator('.conversation-item').count(),2)
    await page.locator('.inbox-filters').getByRole('button',{name:'全部',exact:true}).click()
    await selectConversation(page,'产品协作（合成）')
    assert.equal(await page.locator('.message-row').count(),5)
    assert.equal(await page.locator('.file-card').count(),1)
    assert.equal(await page.locator('.invite-card').count(),1)
    await expectLayout(page,width)
    await screenshot(page,`conversation-${width}`)
    await page.getByRole('button',{name:'拍摄',exact:true}).click()
    await page.locator('.pc-camera').waitFor()
    assert.equal(await page.evaluate(()=>window.__offlineMicrophoneRequests),0,'opening camera must not request devices')
    await page.getByRole('button',{name:'取消拍摄',exact:true}).click()
    await page.getByRole('button',{name:'贴纸',exact:true}).click()
    assert.equal(await page.locator('.sticker-panel button').count(),24)
    await screenshot(page,`stickers-${width}`)
    await page.getByRole('button',{name:'贴纸',exact:true}).click()
    await page.locator('.message-row').first().hover()
    await page.locator('.message-row').first().getByRole('button',{name:'更多消息操作'}).click()
    await page.getByRole('dialog',{name:'消息操作',exact:true}).waitFor()
    await screenshot(page,`message-actions-${width}`)
    await page.getByRole('button',{name:'关闭消息操作',exact:true}).click()
    for(const index of [0,1]){await page.locator('.message-row').nth(index).hover();await page.locator('.message-row').nth(index).getByRole('button',{name:'选择消息',exact:true}).click()}
    await page.getByRole('button',{name:'合并转发',exact:true}).click()
    await page.getByRole('dialog',{name:'转发给',exact:true}).waitFor()
    await page.getByText('合并转发 2 条消息',{exact:true}).waitFor()
    await page.keyboard.press('Escape')
    await page.getByRole('button',{name:'取消选择',exact:true}).click()
    assert.equal(await submissionCount(page),0,'new controls only prepare or cancel')

    const composer=page.getByRole('textbox',{name:'消息内容'})
    const draft='保留这份草稿，不要发出（合成）'
    await composer.fill(draft)
    await selectConversation(page,'设计讨论（合成）')
    assert.equal(await composer.inputValue(),'')
    assert.match(await page.locator('.message-viewport').innerText(),/设计讨论的独立合成历史/)
    await page.getByRole('button',{name:'个人名片 离线联系人名片 查看资料 →'}).waitFor()
    await page.locator('summary').filter({hasText:'离线合并记录'}).click()
    await page.getByText('这是可展开的合并消息内容。',{exact:true}).waitFor()
    await page.locator('summary').filter({hasText:'合成位置（非真实地点）'}).click()
    assert.match(await page.locator('.message-viewport').innerText(),/纬度 22.3/)
    assert.equal(await page.locator('.rich-sticker').count(),1)
    const redial=page.getByRole('button',{name:'视频通话 通话时长 1:05 再次呼叫 →',exact:true})
    assert.equal(await redial.isEnabled(),true,'normalized legacy call record exposes redial without making a call')
    await redial.focus()
    assert.equal(await redial.evaluate(element=>document.activeElement===element),true)
    await screenshot(page,`rich-cards-${width}`)
    assert.doesNotMatch(await page.locator('.message-viewport').innerText(),/这是一组离线合成消息/)
    await composer.fill('设计会话自己的草稿（合成）')
    await selectConversation(page,'产品协作（合成）')
    assert.equal(await composer.inputValue(),draft)
    assert.match(await page.locator('.conversation-item').filter({hasText:'设计讨论（合成）'}).innerText(),/\[草稿\]/)

    await page.getByRole('button',{name:'录制语音',exact:true}).click()
    await page.locator('.pc-voice-recorder').waitFor()
    assert.equal(await page.evaluate(()=>window.__offlineMicrophoneRequests),0,'opening recorder must not request microphone')
    assert.equal(await page.locator('.send-button').isDisabled(),true,'composer cannot send while recorder is open')
    await screenshot(page,`voice-panel-${width}`)
    await page.getByRole('button',{name:'取消语音录制',exact:true}).click()
    await page.locator('.pc-voice-recorder').waitFor({state:'hidden'})
    assert.equal(await composer.inputValue(),draft)
    assert.equal(await submissionCount(page),0)

    await page.getByRole('button',{name:'查找聊天记录',exact:true}).click()
    const historySearch=page.locator('.pc-message-search')
    await historySearch.waitFor()
    const historyInput=historySearch.getByRole('textbox',{name:'聊天记录关键词'})
    await historyInput.fill('核对清单')
    await historySearch.getByRole('button',{name:'搜索',exact:true}).click()
    await historySearch.locator('.pc-search-result').waitFor()
    assert.equal(await historySearch.locator('.pc-search-result').count(),1)
    assert.match(await historySearch.locator('.pc-search-result').innerText(),/合成文件/)
    await screenshot(page,`history-search-${width}`)
    await historySearch.locator('.pc-search-result').click()
    await historySearch.locator('.pc-search-context article').first().waitFor()
    assert.match(await historySearch.locator('.pc-search-context').innerText(),/核对清单/)
    await historySearch.getByRole('button',{name:'关闭聊天记录',exact:true}).click()
    await historySearch.waitFor({state:'hidden'})
    assert.equal(await composer.inputValue(),draft,'search must not change the composer draft')

    await page.locator('.message-row').first().hover()
    await page.locator('.message-row').first().getByRole('button',{name:'转发消息',exact:true}).click()
    const forward=page.getByRole('dialog',{name:'转发给',exact:true})
    await forward.locator('.target-row').first().waitFor()
    assert.equal(await forward.locator('.target-row').count(),3)
    const forwardSearch=forward.getByRole('searchbox',{name:'搜索转发对象'})
    await forwardSearch.fill('设计')
    assert.equal(await forward.locator('.target-row').count(),1)
    await forwardSearch.fill('')
    await forward.locator('input[type="checkbox"]').first().check()
    await screenshot(page,`forward-picker-${width}`)
    await page.keyboard.press('Escape')
    await forward.waitFor({state:'hidden'})
    assert.equal(await submissionCount(page),0,'selecting a forwarding target then cancelling must never write')

    // Real DOM key/composition events; submit transport is an in-memory stub.
    await composer.fill('中文输入中（合成）')
    await composer.dispatchEvent('compositionstart',{data:'中'})
    await composer.dispatchEvent('keydown',{key:'Enter',code:'Enter',keyCode:13,bubbles:true,cancelable:true})
    assert.equal(await submissionCount(page),0,'compositionstart must suppress Enter')
    await composer.dispatchEvent('compositionend',{data:'中文'})
    await composer.dispatchEvent('keydown',{key:'Enter',code:'Enter',keyCode:229,bubbles:true,cancelable:true})
    await composer.dispatchEvent('keydown',{key:'Enter',code:'Enter',keyCode:13,isComposing:true,bubbles:true,cancelable:true})
    assert.equal(await submissionCount(page),0,'IME keyCode/isComposing must suppress Enter')
    await composer.fill('第一行（合成）')
    await composer.press('End')
    await composer.press('Shift+Enter')
    assert.ok((await composer.inputValue()).includes('\n'),'Shift+Enter inserts a newline')
    assert.equal(await submissionCount(page),0)
    await composer.fill('仅供截获的键盘提交（合成）')
    await composer.evaluate(element=>{for(let i=0;i<2;i++)element.dispatchEvent(new KeyboardEvent('keydown',{key:'Enter',code:'Enter',keyCode:13,bubbles:true,cancelable:true}));})
    await page.waitForFunction(()=>window.__messagesFixture.interceptedSubmissions.length===1)
    assert.equal(await page.locator('.send-button').isDisabled(),true)
    assert.equal(await submissionCount(page),1,'double Enter must have one intercepted submission')
    await page.evaluate(()=>window.__messagesFixture.releaseSubmission())
    await page.waitForFunction(()=>!window.__messagesFixture.releaseSubmission)
    await page.locator('.message-delivery').filter({hasText:'已发送'}).last().waitFor()
    assert.equal(await composer.inputValue(),'')

    const chooserPromise=page.waitForEvent('filechooser')
    await page.getByRole('button',{name:'选择文件',exact:true}).click()
    const chooser=await chooserPromise
    await chooser.setFiles({name:'离线附件取消测试.txt',mimeType:'text/plain',buffer:Buffer.from('synthetic file, never uploaded')})
    await page.locator('.pending-file').waitFor()
    assert.match(await page.locator('.pending-file').innerText(),/离线附件取消测试\.txt/)
    assert.match(await page.locator('.pending-file').innerText(),/等待发送/)
    assert.equal(await page.locator('input[type="file"]:not([accept])').inputValue(),'','file input clears to allow selecting the same file again')
    await expectLayout(page,width)
    await screenshot(page,`pending-file-${width}`)
    await page.getByRole('button',{name:'移除所选文件',exact:true}).click()
    await page.locator('.pending-file').waitFor({state:'hidden'})
    assert.equal(await submissionCount(page),1,'selecting/cancelling a file must never submit')

    await selectConversation(page,'项目讨论群（合成）')
    await page.locator('.announcement').waitFor()
    assert.equal(await composer.count(),1)
    await page.evaluate(()=>window.__messagesFixture.emitSDK('OnRecvGroupReadReceipt',{groupMessageReadInfo:[{clientMsgID:'group-2',groupID:'fixture-group-id',hasReadCount:25,unreadCount:1}]}))
    await page.getByText('已读 25 · 未读 1',{exact:true}).waitFor()
    const ownGroupMessage=page.locator('.message-row').filter({hasText:'这是一条合成的群聊消息。'})
    await ownGroupMessage.hover()
    await ownGroupMessage.getByRole('button',{name:'更多消息操作'}).click()
    const readDialog=page.getByRole('dialog',{name:'消息操作',exact:true})
    await readDialog.getByRole('button',{name:'群阅读详情',exact:true}).click()
    await readDialog.locator('.read-details li').nth(19).waitFor()
    assert.equal(await readDialog.locator('.read-details li').count(),20)
    await readDialog.getByRole('button',{name:'下一页',exact:true}).click()
    await readDialog.getByText('fixture-reader-24',{exact:true}).waitFor()
    assert.equal(await readDialog.locator('.read-details li').count(),5)
    assert.equal(await readDialog.getByRole('button',{name:'下一页',exact:true}).isDisabled(),true)
    await screenshot(page,`group-read-members-${width}`)
    await readDialog.getByRole('button',{name:'未读 1 人',exact:true}).click()
    await readDialog.getByText('fixture-unread-user',{exact:true}).waitFor()
    assert.equal(await readDialog.locator('.read-details li').count(),1)
    await readDialog.getByRole('button',{name:'关闭消息操作',exact:true}).click()
    await page.getByRole('button',{name:'提醒群成员',exact:true}).click()
    const mentions=page.getByRole('dialog',{name:'提醒群成员',exact:true})
    await mentions.locator('.pc-mention-option').first().waitFor()
    assert.equal(await mentions.locator('.pc-mention-option').count(),3)
    await mentions.getByRole('searchbox',{name:'搜索已加载群成员'}).fill('视觉')
    assert.equal(await mentions.locator('.pc-mention-option').count(),1)
    assert.match(await mentions.locator('.pc-mention-option').innerText(),/视觉设计/)
    await screenshot(page,`mention-picker-${width}`)
    await page.keyboard.press('Escape')
    await mentions.waitFor({state:'hidden'})
    assert.equal(await submissionCount(page),1,'cancelling mentions cannot submit a message')
    await composer.fill('退出时尚未发送的合成草稿')
    await expectLayout(page,width)
    await screenshot(page,`group-${width}`)
    await page.evaluate(()=>window.__messagesFixture.setGroupStatus('fixture-group-id','left'))
    await page.getByText('无法在已退出群聊中发送消息',{exact:true}).waitFor()
    assert.equal(await composer.count(),0,'live membership change removes composer immediately')
    assert.equal(await page.locator('.composer').count(),0)
    assert.equal(await page.getByRole('button',{name:'选择文件',exact:true}).count(),0)
    await expectLayout(page,width)
    await screenshot(page,`left-group-${width}`)
    await selectConversation(page,'已退出群聊（合成）')
    await page.getByText('无法在已退出群聊中发送消息',{exact:true}).waitFor()
    assert.equal(await composer.count(),0,'already-left history is read-only on initial open')
    assert.match(await page.locator('.message-viewport').innerText(),/退出前的历史仍可查看/)
    const fixture=await page.evaluate(()=>({calls:window.__messagesFixture.calls,submissions:window.__messagesFixture.interceptedSubmissions,unexpectedWriteAttempts:window.__messagesFixture.unexpectedWriteAttempts,navigations:window.__messagesFixture.navigations,transportAttempts:window.__messagesFixture.transportAttempts}))
    assert.equal(fixture.unexpectedWriteAttempts,0,'no attachment creation, call, revoke or other business write')
    assert.equal(await page.evaluate(()=>window.__offlineMicrophoneRequests),0,'message fixture never requests a microphone')
    assert.deepEqual(fixture.navigations,[])
    assert.deepEqual(fixture.transportAttempts,[])
    assert.equal(fixture.submissions.length,1)
    assert.equal(fixture.submissions[0].recvID,'fixture-alice-user')
    assert.equal(fixture.submissions[0].message.textElem.content,'仅供截获的键盘提交（合成）')
    results.push({width,result:'PASS',checks:['eight original SFCs/native controls/real styles','search/empty/clear/unread filter','conversation isolation and independent drafts','recorder and camera open/cancel without device permission or send','24 original stickers and message action dialogs','real received user/merge/location/sticker cards with expandable details','nested legacy call card and keyboard-focusable redial without calling','real history search and context using in-memory history API','single and multi-merge forwarding targets then cancel with no write','group receipt live counts and 20+5 reader pagination/unread tab','group mention roster/search then cancel with no write','IME composition/isComposing/keyCode 229 suppress Enter','Shift+Enter newline; double Enter intercepted once','real file chooser/FileList staging/cancel; no upload','group announcement; reactive leave and initially-left group read-only','no horizontal overflow or clipped composer'],interceptedTextSubmissions:fixture.submissions.length,realWrites:0})
  }
  assert.deepEqual(browserErrors,[])
  assert.deepEqual(blockedRequests,[],'fixture must not attempt any business/external network')
  assert.deepEqual(unexpectedServerRequests,[])
  writeFileSync(path.join(artifacts,'messages-fixture-results.json'),JSON.stringify({scope:'Isolated offline real-component UI fixture; all identity/history/store data synthetic; NOT real-account/API/first-file-send/media acceptance',results,geometry,screenshots,browserErrors,blockedRequests,unexpectedServerRequests,realWrites:0},null,2))
  results.forEach(result=>console.log(`PASS ${result.width}px: ${result.checks.join('; ')}`))
  console.log(`Evidence: ${path.relative(frontend,artifacts)} (messages-fixture-*)`)
} catch(error) {
  if(browser){const page=browser.contexts()[0]?.pages()[0];if(page)await screenshot(page,'failure').catch(()=>{})}
  throw error
} finally {
  if(browser)await browser.close()
  await new Promise(resolve=>server.close(resolve))
}
