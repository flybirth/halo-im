import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import * as vue from 'vue'
import { createDesktopMessageSearch, searchableMessageText } from '../desktop/services/desktopMessageSearch.js'

let count = 0
const test = async (name, task) => { await task(); count++; console.log(`PASS ${name}`) }
const deferred = () => { let resolve; const promise = new Promise(r => {resolve=r}); return {promise,resolve} }
const msg = (id, patch={}) => ({clientMsgID:id,conversationID:'chat',contentType:101,status:2,sendID:'peer',recvID:'me',sessionType:1,sendTime:100,textElem:{content:'hello 世界'},...patch})
const response = (list, isEnd=true, lastMinSeq=0) => ({errCode:0,data:{messageList:list,isEnd,lastMinSeq}})
const conversation = {conversationID:'chat',conversationType:1,userID:'peer'}
function setup(history=async()=>response([msg('a')])) {
  const env={owner:'me',sdkOwner:'me',ready:true,active:true,context:'me:chat'}; let state;const calls=[]
  const api=createDesktopMessageSearch({sdk:{getAdvancedHistoryMessageList:p=>{calls.push(p);return history(p,calls.length)}},getOwner:()=>env.owner,getSDKOwner:()=>env.sdkOwner,ready:()=>env.ready,current:()=>env.active,getContext:()=>env.context,onChange:v=>{state=v}})
  return {api,env,calls,get state(){return state},search:(patch={})=>api.start({conversation,keyword:'世界',...patch})}
}
await test('requires keyword or explicit type; no eager history traffic',async()=>{const h=setup();assert.equal(h.calls.length,0);assert.equal(await h.search({keyword:''}),false);assert.equal(h.calls.length,0)})
await test('uses unchanged history contract and Chinese/unicode text matching',async()=>{const h=setup();await h.search();assert.equal(h.state.results[0].clientMsgID,'a');assert.deepEqual(h.calls[0],{conversationID:'chat',startClientMsgID:'',count:50,lastMinSeq:0});assert.equal(h.state.hasMore,false)})
await test('normalizes JSON text, quotes, mentions and file-name text',async()=>{assert.match(searchableMessageText({textElem:JSON.stringify({content:JSON.stringify({text:'nested'})}),contentType:101}),/nested/);for(const patch of [{contentType:106,atTextElem:{text:'成员'}},{contentType:114,quoteElem:{text:'成员'}},{contentType:105,fileElem:{fileName:'成员.pdf'}}])assert.match(searchableMessageText(patch),/成员/)})
await test('type-only file search rejects unrelated conversation and revoked/system records',async()=>{const h=setup(async()=>response([msg('file',{contentType:105}),msg('other',{conversationID:'other',contentType:105}),msg('revoked',{contentType:111}),msg('system',{contentType:1403})]));await h.search({keyword:'',types:[105]});assert.deepEqual(h.state.results.map(m=>m.clientMsgID),['file'])})
await test('searches four pages per explicit request and continues with cursor and sequence',async()=>{const h=setup(async(p,n)=>response([msg(`page${n}`)],n===5,n));await h.search();assert.equal(h.calls.length,4);assert.equal(h.state.hasMore,true);await h.api.more();assert.equal(h.calls.length,5);assert.equal(h.calls[4].startClientMsgID,'page4');assert.equal(h.calls[4].lastMinSeq,4);assert.equal(h.state.scanned,5)})
await test('page loop fails visibly rather than infinite scanning',async()=>{const h=setup(async()=>response([msg('same')],false));assert.equal(await h.search(),false);assert.equal(h.calls.length,2);assert.equal(h.state.status,'error')})
await test('empty or malformed acknowledgements are not successful searches',async()=>{for(const value of [undefined,{data:{}},{errCode:1002,errMsg:'NoPermissionError'}]){const h=setup(async()=>value);await h.search();assert.equal(h.state.status,'error');assert.equal(h.state.results.length,0)}})
await test('SDK account mismatch and disconnect do not read history',async()=>{for(const update of [{sdkOwner:'old'},{ready:false},{owner:''},{active:false}]){const h=setup();Object.assign(h.env,update);await h.search();assert.equal(h.calls.length,0)}})
await test('account/context/visibility changes suppress late data and next page',async()=>{for(const update of [{owner:'new'},{context:'me:other'},{active:false},{sdkOwner:'other'},{ready:false}]){const p=deferred(),h=setup(()=>p.promise);const task=h.search();Object.assign(h.env,update);p.resolve(response([msg('late')],false));await task;assert.equal(h.state.results.length,0);assert.equal(h.calls.length,1)}})
await test('reset and destroy drop late results',async()=>{for(const end of ['reset','destroy']){const p=deferred(),h=setup(()=>p.promise);const task=h.search();h.api[end]();p.resolve(response([msg('late')]));await task;assert.equal(h.state.results.length,0)}})
await test('second query wins over a slow first query',async()=>{const p=deferred(),h=setup((args,n)=>n===1?p.promise:response([msg('new',{textElem:{content:'new'}})]));const old=h.search();await h.search({keyword:'new'});p.resolve(response([msg('old')]));await old;assert.deepEqual(h.state.results.map(m=>m.clientMsgID),['new'])})
await test('double load is locked; errors retain cursor for explicit retry',async()=>{const p=deferred();let fail=true;const h=setup((args,n)=>{if(n===1)return p.promise;if(fail){fail=false;throw Error('offline')}return response([msg('older')])});const task=h.search();assert.equal(await h.api.more(),false);p.resolve(response([msg('first')],false));await task;assert.equal(h.state.status,'error');await h.api.more();assert.equal(h.calls[2].startClientMsgID,'first');assert.equal(h.state.results.length,2)})
await test('result cap does not claim whole history completed',async()=>{const h=setup(async(p,n)=>response(Array.from({length:50},(_,i)=>msg(`${n}-${i}`)),false));await h.search();assert.equal(h.state.results.length,200);assert.equal(h.state.limited,true);assert.equal(h.state.hasMore,true);assert.equal(await h.api.more(),false)})
await test('context loads preceding records without global store mutations',async()=>{const h=setup(async(p,n)=>n===1?response([msg('target')]):response([msg('before',{sendTime:90}),msg('wrong',{conversationID:'wrong'})]));await h.search();await h.api.context(h.state.results[0]);assert.equal(h.calls[1].startClientMsgID,'target');assert.equal(h.calls[1].count,20);assert.deepEqual(h.state.context.messages.map(m=>m.clientMsgID),['before','target']);h.api.closeContext();assert.equal(h.state.context,null)})
await test('revocation cannot be undone by late search or context snapshot',async()=>{const p=deferred(),h=setup((args,n)=>n===1?response([msg('target')]):p.promise);await h.search();const context=h.api.context(h.state.results[0]);h.api.revoke('target');p.resolve(response([msg('target')]));await context;assert.equal(h.state.results.length,0);assert.equal(h.state.context.messages[0].contentType,111)})
await test('continuation and context remain bound to the originating account and conversation',async()=>{
  for(const update of [{owner:'new',sdkOwner:'new',context:'new:chat'},{context:'me:other'}]){
    const h=setup(async(p,n)=>response([msg(`p${n}`)],false));await h.search();const previous=h.state.results[0],before=h.calls.length
    Object.assign(h.env,update);assert.equal(h.api.isCurrent(),false);assert.equal(await h.api.more(),false);assert.equal(await h.api.context(previous),false)
    assert.equal(h.calls.length,before);assert.deepEqual(h.state.results,[])
  }
})
await test('unknown scope fails closed before history reads, not silently treated as current',async()=>{
  for(const context of [undefined,null,'',{}]){const h=setup();h.env.context=context;assert.equal(await h.search(),false);assert.equal(h.calls.length,0)}
})
await test('SDK disconnect during a read releases the loading lock and allows explicit recovery',async()=>{
  const p=deferred(),h=setup((args,n)=>n===1?p.promise:response([msg('recovered')]));const pending=h.search();h.env.ready=false;p.resolve(response([msg('stale')],false));await pending
  assert.equal(h.state.status,'error');assert.equal(h.state.results.length,0);h.env.ready=true;await h.api.more();assert.deepEqual(h.state.results.map(message=>message.clientMsgID),['recovered'])
})
await test('revoked duplicate snapshots remove older result text even without a revoke event',async()=>{
  const h=setup((args,n)=>n===1?response([msg('target')],false):response([msg('target',{contentType:111})]));await h.search();assert.deepEqual(h.state.results,[])
  const context=setup((args,n)=>n===1?response([msg('target')]):response([msg('target',{contentType:111})]));await context.search();await context.api.context(context.state.results[0]);assert.equal(context.state.results.length,0);assert.equal(context.state.context.messages[0].contentType,111)
})
await test('revocation at result limit frees capacity for explicit continued searching',async()=>{
  const h=setup(async(p,n)=>response(Array.from({length:50},(_,i)=>msg(`${n}-${i}`)),false));await h.search();assert.equal(h.state.limited,true);h.api.revoke('1-0');assert.equal(h.state.results.length,199);assert.equal(h.state.limited,false);await h.api.more();assert.equal(h.calls.length,5)
})
await test('closing context cancels its late response without blocking the next context request',async()=>{
  const p=deferred(),h=setup((args,n)=>n===1?response([msg('target')]):n===2?p.promise:response([msg('fresh',{sendTime:90})]));await h.search();const target=h.state.results[0],old=h.api.context(target)
  h.api.closeContext();assert.equal(h.state.context,null);assert.equal(h.state.contextLoading,false);await h.api.context(target);p.resolve(response([msg('stale')]));await old
  assert.deepEqual(h.state.context.messages.map(message=>message.clientMsgID),['fresh','target']);assert.equal(h.state.contextLoading,false)
})
await test('context uses the canonical selected result and ignores forged same-ID caller text',async()=>{
  const h=setup((args,n)=>n===1?response([msg('target')]):response([]));await h.search();await h.api.context(msg('target',{conversationID:'wrong',textElem:{content:'forged'}}));assert.equal(h.state.context.messages[0].textElem.content,'hello 世界')
})
await test('nested SDK errors, malformed rows and unknown-only message scope stay explicit failures',async()=>{
  for(const data of [{data:{errCode:1002,data:{messageList:[msg('bad')]}}},response([null]),response([msg('wrong',{conversationID:'wrong'})]),response([{clientMsgID:'unknown',contentType:101,textElem:{content:'世界'}}])]){const h=setup(async()=>data);assert.equal(await h.search(),false);assert.equal(h.state.status,'error');assert.equal(h.state.results.length,0)}
})
await test('string false end flags do not terminate pagination and foreign records do not inflate coverage',async()=>{
  const h=setup((args,n)=>n===1?response([msg('wrong',{conversationID:'wrong'}),msg('target')],'false'):response([msg('older')]));await h.search();assert.equal(h.calls.length,2);assert.equal(h.calls[1].startClientMsgID,'target');assert.equal(h.state.scanned,2)
})
await test('late revoke events for an invalidated account cannot mutate a new account workspace',async()=>{
  const h=setup();await h.search();h.env.owner='new';h.env.sdkOwner='new';h.api.revoke('a');assert.equal(h.state.results.length,1);assert.equal(h.api.isCurrent(),false)
})
await test('same-account revocation evidence is retained even while SDK readiness is reconnecting',async()=>{
  const h=setup();await h.search();h.env.ready=false;h.api.revoke('a');assert.deepEqual(h.state.results,[])
})

const componentSource=readFileSync(new URL('../desktop/components/DesktopMessageSearch.vue',import.meta.url),'utf8')
function componentFixture(history=async()=>response([msg('a')])){
  const props=vue.reactive({conversation:{...conversation},active:true,contextKey:'thread'}),events=[],mount=[],unmount=[],env={owner:'me',session:'auth-a'},calls=[]
  const document={hidden:false,activeElement:null,addEventListener(){},removeEventListener(){}},trigger={isConnected:true,getClientRects:()=>[{}],focus(){document.activeElement=this}};trigger.focus()
  const sdk={getAdvancedHistoryMessageList:params=>{calls.push(params);return history(params,calls.length)},on(){},off(){}}
  const deps={ref:vue.ref,shallowRef:vue.shallowRef,watch:vue.watch,nextTick:vue.nextTick,onMounted:callback=>mount.push(callback),onBeforeUnmount:callback=>unmount.push(callback),defineProps:()=>props,defineEmits:()=> (...event)=>events.push(event),IMSDK:sdk,IMEvents:{OnNewRecvMessageRevoked:'revoked'},getLoginUserIDSync:()=>env.owner,isIMSessionReady:()=>true,getIMUserID:()=>env.owner,getAuthSessionID:()=>env.session,isLoggedIn:()=>true,unwrapIMData:value=>value,formatMessageTime:value=>String(value),messageID:message=>message?.clientMsgID||'',createDesktopMessageSearch,searchableMessageText,document}
  const script=componentSource.match(/<script setup>([\s\S]*?)<\/script>/)[1].replace(/^import .*? from .*?\r?\n/gm,'')
  const instance=new Function(...Object.keys(deps),`${script}\nreturn {service,state,keyword,search,close,openResult}`)(...Object.values(deps));mount.forEach(callback=>callback())
  return {props,events,env,calls,document,trigger,instance,unmount:()=>unmount.forEach(callback=>callback())}
}
await test('real component resets on conversation-ID changes even when contextKey is unchanged',async()=>{
  const f=componentFixture();f.instance.keyword.value='世界';await f.instance.search();assert.equal(f.instance.state.value.results.length,1);f.props.conversation={...conversation,conversationID:'other'};assert.equal(f.instance.state.value.results.length,0);assert.equal(f.instance.keyword.value,'');f.unmount()
})
await test('real component close invalidates pending work before the parent unmounts and restores focus',async()=>{
  const p=deferred(),f=componentFixture(()=>p.promise);f.instance.keyword.value='世界';const pending=f.instance.search();f.instance.close();p.resolve(response([msg('late')]));await pending;assert.equal(f.instance.state.value.results.length,0);assert.deepEqual(f.events,[['close']]);assert.equal(f.document.activeElement,f.trigger);f.unmount()
})
await test('real component cannot locate or continue a prior-auth-session result',async()=>{
  const f=componentFixture();f.instance.keyword.value='世界';await f.instance.search();const previous=f.instance.state.value.results[0];f.env.session='auth-b';f.instance.openResult(previous);assert.deepEqual(f.events,[]);assert.equal(await f.instance.service.more(),false);assert.equal(f.calls.length,1);f.unmount()
})
await test('favorites target locator matches client or server ID without keyword and stops only on actual target',async()=>{
  for(const targetID of ['target','server-target']){const h=setup((p,n)=>response([msg(n===2?'target':'other',{serverMsgID:n===2?'server-target':'server-other'})],false,n));assert.equal(await h.search({keyword:'',targetID}),true);assert.deepEqual(h.state.results.map(m=>m.clientMsgID),['target']);assert.equal(h.calls.length,2);assert.equal(h.state.hasMore,false)}
})
await test('missing favorite target scans bounded batches with explicit continuation, never invents a hit',async()=>{
  const h=setup((p,n)=>response([msg(`p${n}`)],n===5,n));await h.search({keyword:'',targetID:'missing'});assert.equal(h.calls.length,4);assert.equal(h.state.hasMore,true);assert.equal(h.state.results.length,0);await h.api.more();assert.equal(h.state.hasMore,false);assert.equal(h.state.results.length,0)
})
await test('context combines verified newer neighbours and historical earlier rows, expanding both sides to 200',async()=>{
  const rows=Array.from({length:50},(_,i)=>msg('row'+i,{sendTime:i+100,textElem:{content:i===10?'target-key':'other'}}))
  const h=setup((p,n)=>n===1?response(rows):response([msg('before',{sendTime:1})],false));await h.search({keyword:'target-key'});await h.api.context(h.state.results[0]);assert.equal(h.state.context.messages.length,22);assert.equal(h.state.context.count,20);assert.equal(h.state.context.messages.at(-1).clientMsgID,'row30')
  await h.api.moreContext();assert.equal(h.calls.at(-1).count,40);assert.ok(h.state.context.messages.some(item=>item.clientMsgID==='row49'));for(let i=0;i<10;i++)await h.api.moreContext();assert.equal(h.state.context.count,200);assert.equal(h.state.context.hasMore,false)
})
await test('newer neighbour revocation is retained when expanding context from an older search snapshot',async()=>{
  const h=setup((p,n)=>n===1?response([msg('target',{sendTime:1}),msg('newer',{sendTime:2})]):response([]));await h.search({targetID:'target'});h.api.revoke('newer');await h.api.context(h.state.results[0]);assert.equal(h.state.context.messages.find(item=>item.clientMsgID==='newer').contentType,111)
})
console.log(`Desktop message search: ${count} offline behavioral groups passed.`)
