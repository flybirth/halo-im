import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
const load = async file => import(`data:text/javascript;base64,${Buffer.from(readFileSync(new URL(file, import.meta.url), 'utf8')).toString('base64')}`)
const account = await load('../desktop/services/desktopAccount.js')
const { createDesktopBusinessClient, desktopBusinessError } = await load('../desktop/services/desktopBusiness.js')
const notify = await load('../desktop/services/desktopNotifications.js')
let passed = 0
async function test(name, run) { await run(); passed++; console.log(`PASS ${name}`) }
const deferred = () => { let resolve; const promise = new Promise(yes => { resolve = yes }); return { promise, resolve } }
const response = data => ({ ok: true, status: 200, json: async () => ({ code: 0, data }) })
function business(options = {}) {
  let identity = 'owner:session'; const calls = []
  const client = createDesktopBusinessClient({ getIdentity: () => identity, getToken: () => 'memory-only-token', initialize: async () => {}, getOrigin: () => 'https://fixture.invalid', fetch: async (...args) => { calls.push(args); return response({}) }, ...options })
  return { client, calls, replace: value => { identity = value } }
}
await test('profile uses existing fields and validates empty names, Unicode length, dates, and signature', () => {
  assert.deepEqual(account.profilePayload({ nickname: ' 小明 ', gender: 2, signature: ' hello ', birthday: '2020-02-29' }), { nickname: '小明', gender: 2, signature: 'hello', birthday: '2020-02-29' })
  for (const patch of [{ nickname: '' }, { nickname: '字'.repeat(21) }, { signature: 'a'.repeat(256) }, { birthday: '2023-02-29' }, { birthday: '2999-01-01' }, { birthday: '1890-01-01' }]) assert.throws(() => account.profilePayload({ nickname: '测试', ...patch }))
  assert.equal(account.profilePayload({ nickname: '😀'.repeat(20) }).nickname.length, 40)
})
await test('avatar accepts only bounded image files, not renamed HTML or empty content', () => {
  account.validateAvatar({ type: 'image/png', size: 1024 })
  for (const file of [null, {type:'text/html',size:10}, {type:'image/svg+xml',size:100}, {type:'image/png',size:0}, {type:'image/png',size:6*1024*1024}]) assert.throws(() => account.validateAvatar(file))
})
await test('password confirmation/old value and privacy enum are validated before writes', () => {
  assert.deepEqual(account.passwordPayload('old','new123','new123'), {old_password:'old',new_password:'new123'})
  for (const args of [['','new123','new123'],['old','123','123'],['same12','same12','same12'],['old','next12','next13']]) assert.throws(() => account.passwordPayload(...args))
  assert.deepEqual(account.privacyPayload({online_visibility:2,group_invite_permission:1,allow_group_friend_add:false}), {online_visibility:2,group_invite_permission:1,allow_group_friend_add:false})
  assert.throws(() => account.privacyPayload({online_visibility:3,group_invite_permission:1}))
})
await test('invite counters cannot become negative/NaN; version disclosure needs five recent clicks', () => {
  assert.deepEqual(account.inviteMetrics({stats:{total:-1,today:'bad',week:3,active:2}}).map(item=>item.value),[0,0,3,2])
  let now = 5000; const tap = account.createVersionReveal(() => now)
  for(let i=0;i<4;i++) { assert.equal(tap(),false); now+=200 }
  assert.equal(tap(),true); now+=2000; assert.equal(tap(),false)
})
await test('business request pins token/identity, encodes GET parameters and forbids redirect credential forwarding', async () => {
  const run=business(); await run.client.get('/front/api/user/info',{user_id:'a & b'})
  const [url,options]=run.calls[0]; assert.equal(new URL(url).searchParams.get('user_id'),'a & b'); assert.equal(options.headers.Authorization,'Bearer memory-only-token'); assert.equal(options.credentials,'omit'); assert.equal(options.redirect,'error')
  assert.equal(options.body,undefined); await assert.rejects(run.client.get('https://other.invalid')); await assert.rejects(run.client.get('/front/api/../secret'))
})
await test('identity change during runtime origin initialization prevents dispatch entirely', async () => {
  const wait=deferred(); const run=business({initialize:()=>wait.promise}); const pending=run.client.post('/front/api/user/privacy',{online_visibility:1}); run.replace('other:session'); wait.resolve(); await assert.rejects(pending,error=>error.stale===true); assert.equal(run.calls.length,0)
})
await test('late successful/401 responses cannot become another session result or trigger auth mutation', async () => {
  for(const status of [200,401]) { const wait=deferred(); const run=business({fetch:()=>wait.promise}); const pending=run.client.get('/front/api/user/profile'); await Promise.resolve(); run.replace('owner:new-session'); wait.resolve({ok:status===200,status,json:async()=>({code:status===200?0:401,data:{private:true}})}); await assert.rejects(pending,error=>error.stale===true) }
})
await test('business POST never auto-replays on 401 or transport failure', async () => {
  for(const code of [401,500]) { let calls=0; const run=business({fetch:async()=>{calls++;return {ok:false,status:code,json:async()=>({code,msg:'raw-secret-stack'})}}}); await assert.rejects(run.client.post('/front/api/user/feedback',{content:'synthetic'})); assert.equal(calls,1) }
  assert.doesNotMatch(desktopBusinessError({status:500,message:'raw-secret-stack'}),/raw-secret/)
})
await test('multipart preserves original avatar and group upload contracts without manually setting boundaries', async () => {
  const run=business(); await run.client.upload('/front/api/group/upload_face',new File(['fixture'],'photo.png',{type:'image/png'}),{group_id:'fixture-group'})
  const options=run.calls[0][1]; assert.ok(options.body instanceof FormData); assert.equal(options.body.get('file').name,'photo.png'); assert.equal(options.body.get('group_id'),'fixture-group'); assert.equal(options.headers['Content-Type'],undefined)
})
await test('dispose aborts owned requests and prevents newly queued work', async () => {
  let aborted=false
  const run=business({fetch:(_url,{signal})=>new Promise((resolve,reject)=>{signal.addEventListener('abort',()=>{aborted=true;reject(Object.assign(new Error('abort'),{name:'AbortError'}))})})})
  const pending=run.client.get('/front/api/user/profile'); await Promise.resolve(); run.client.dispose(); await assert.rejects(pending); assert.equal(aborted,true); await assert.rejects(run.client.get('/front/api/user/profile'))
})
await test('transport times out without leaving pending writes or controllers', async () => {
  const run=business({timeout:5,fetch:(_url,{signal})=>new Promise((resolve,reject)=>signal.addEventListener('abort',()=>reject(Object.assign(new Error('abort'),{name:'AbortError'}))))})
  await assert.rejects(run.client.post('/front/api/user/privacy',{}),error=>error.name==='AbortError')
})
function notifications(options={}) {
  let identity='a:session',foreground=false;const memory=new Map(),created=[],opened=[]
  const storage={getItem:key=>memory.get(key),setItem:(key,value)=>memory.set(key,value)}
  class Notification { static permission='granted'; constructor(title,opts){this.title=title;this.options=opts;created.push(this)} close(){this.closed=true;this.onclose?.()} }
  const environment={Notification,localStorage:storage,isSecureContext:true,focus(){}}
  const conversations=[{conversationID:'one',conversationType:1,userID:'b',recvMsgOpt:0},{conversationID:'muted',groupID:'g',recvMsgOpt:2}]
  notify.setNotificationsEnabled('a',true,storage)
  const manager=notify.createDesktopNotifications({getIdentity:()=>identity,getOwner:()=>identity.split(':')[0],getConversations:()=>conversations,isSyncing:()=>false,isForeground:()=>foreground,onOpen:row=>opened.push(row),environment,now:()=>1000000,...options})
  const message={clientMsgID:'m1',sendID:'b',sendTime:1000,contentType:101,textElem:{content:'private-body'}}
  return{manager,message,created,opened,storage,environment,setIdentity:value=>{identity=value},setForeground:value=>{foreground=value}}
}
await test('notifications require secure support, explicit permission and account-specific opt-in', async () => {
  assert.equal(notify.notificationPermission({}), 'unsupported')
  const run=notifications(); run.environment.Notification.permission='default'; run.manager.receive([run.message]);assert.equal(run.created.length,0)
  let prompts=0;run.environment.Notification.requestPermission=async()=>{prompts++;return 'granted'};await notify.requestDesktopNotifications(run.environment);assert.equal(prompts,1)
  run.environment.Notification.permission='granted';notify.setNotificationsEnabled('a',false,run.storage);run.manager.receive([run.message]);assert.equal(run.created.length,0)
})
await test('notification suppresses duplicates, foreground, own/sync/system/history and muted/unknown conversations', () => {
  const run=notifications();run.setForeground(true);run.manager.receive([run.message]);assert.equal(run.created.length,0);run.setForeground(false)
  for(const patch of [{sendID:'a'},{contentType:1403},{contentType:111},{sendTime:1},{groupID:'g'},{sendID:'unknown'}]) run.manager.receive([{...run.message,...patch}])
  assert.equal(run.created.length,0);run.manager.receive([run.message,run.message]);assert.equal(run.created.length,1)
  assert.equal(run.created[0].options.body,'你收到了一条新消息');assert.doesNotMatch(JSON.stringify(run.created),/private-body/)
})
await test('notification clicks bind to original login, logout/disposal closes notifications', () => {
  const run=notifications();run.manager.receive([run.message]);run.created[0].onclick();assert.equal(run.opened.length,1)
  run.manager.receive([{...run.message,clientMsgID:'m2'}]);run.setIdentity('a:new-session');run.created[1].onclick();assert.equal(run.opened.length,1)
  run.manager.dispose();assert.ok(run.created.every(item=>item.closed));run.manager.receive([{...run.message,clientMsgID:'m3'}]);assert.equal(run.created.length,2)
})
console.log(`Desktop account / business / notifications: ${passed} groups passed (offline).`)
