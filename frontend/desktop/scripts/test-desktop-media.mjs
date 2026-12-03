import assert from 'node:assert/strict'
import {readFile} from 'node:fs/promises'
import {parse,compileScript,compileTemplate} from '@vue/compiler-sfc'
const load = async path => import(`data:text/javascript;base64,${Buffer.from(await readFile(new URL(path,import.meta.url),'utf8')).toString('base64')}`)
const {createDesktopMediaApi} = await load('../services/desktopMediaApi.js')
const {createDesktopMeetings} = await load('../services/desktopMeetings.js')
const {createDesktopCallRecords,callRecordPeer,callRecordStatus,filterCallRecords} = await load('../services/desktopCalls.js')
const {createDesktopBusinessClient} = await load('../services/desktopBusiness.js')
let passed = 0
const test = async (name,run) => {await run(); passed++; console.log(`PASS ${name}`)}
const deferred = () => {let resolve; const promise=new Promise(r=>resolve=r); return {promise,resolve}}
await test('desktop media uses same endpoint and disables credential replay of writes',async()=>{
 let call; const api=createDesktopMediaApi({legacy:{sendLiveChat:()=>assert.fail('legacy')},desktop:()=>true,current:()=>true,post:async(...args)=>{call=args;return {data:{id:1}}}})
 await api.sendLiveChat('live_abc','hello'); assert.equal(call[0],'/front/api/live/chat/send'); assert.deepEqual(call[1],{stream_id:'live_abc',content:'hello'}); assert.equal(call[2].ignoreAuthExpired,true)
})
await test('runtime media client pins identity before origin initialization and never fetches stale credentials',async()=>{
 const source=await readFile(new URL('../services/desktopMediaBusiness.js',import.meta.url),'utf8'),body=source.replace(/^import .+\n/gm,'').replace('export function','function');let owner='self',session='old',fetches=0;const gate=deferred()
 const make=new Function('config','getIMUserID','getAuthSessionID','getBusinessToken','createDesktopBusinessClient',`${body}; return createDesktopMediaBusiness`)(
  {initializeRuntimeOrigin:()=>gate.promise,getBusinessUrl:()=> 'https://fixture.invalid'},()=>owner,()=>session,()=> 'fixture-token',options=>createDesktopBusinessClient({...options,fetch:async()=>{fetches++;return {ok:true,status:200,json:async()=>({code:0,data:{}})}}}))
 const client=make(),pending=client.get('/front/api/live/access');session='new';gate.resolve();await assert.rejects(pending,error=>error.stale===true);assert.equal(fetches,0);client.dispose()
})
await test('native and original H5 retain exact legacy call arguments',async()=>{
 let received; const api=createDesktopMediaApi({legacy:{joinMeeting:(...args)=>{received=args;return 5}},desktop:()=>false,current:()=>false,post:()=>assert.fail()}); assert.equal(await api.joinMeeting({meeting_code:'123456'},{silent:true}),5); assert.deepEqual(received,[{meeting_code:'123456'},{silent:true}])
})
await test('media rejects stale owner before any request and after pending response',async()=>{
 let current=false,writes=0; const gate=deferred(); const api=createDesktopMediaApi({legacy:{startLive(){}},desktop:()=>true,current:()=>current,post:()=>{writes++;return gate.promise}}); await assert.rejects(api.startLive('x')); assert.equal(writes,0); current=true;const pending=api.startLive('x');current=false;gate.resolve({data:{id:1}});await assert.rejects(pending,/账号/);assert.equal(writes,1)
})
await test('media null/error acknowledgement is not reported as success',async()=>{
 for(const value of [null,undefined,{}, {code:401},{code:500}]){ const api=createDesktopMediaApi({legacy:{stopLive(){}},desktop:()=>true,current:()=>true,post:async()=>value}); await assert.rejects(api.stopLive(1,'live_x')) }
})
await test('media writes are single-flight and never replay after a rejection',async()=>{
 const gate=deferred();let count=0;const api=createDesktopMediaApi({legacy:{startLive(){}},desktop:()=>true,current:()=>true,post:()=>{count++;return gate.promise}});const first=api.startLive('one');await assert.rejects(api.startLive('two'),/上一项/);assert.equal(count,1);gate.resolve({code:401});await assert.rejects(first);assert.equal(count,1)
})
await test('meeting joining preflight rejects terminated sessions without media join',async()=>{
 const api=createDesktopMediaApi({legacy:{getMeetingStatus(){},ensureJoinableMeeting(){}},desktop:()=>true,current:()=>true,get:async()=>({data:{meeting_id:'1',status:'ended'}})});await assert.rejects(api.ensureJoinableMeeting('123456'),/会议已结束/)
})
await test('scheduled guest waits for the appointment and the host can enter',async()=>{
 const row={meeting_id:'9',status:'scheduled',created_mode:'scheduled',creator_id:'host',scheduled_start_at:'2099-01-01 09:00:00'}
 const guest=createDesktopMediaApi({legacy:{getMeetingStatus(){},ensureJoinableMeeting(){}},desktop:()=>true,current:()=>true,userId:()=>'guest',get:async()=>({data:row})})
 await assert.rejects(guest.ensureJoinableMeeting('123456789'),/会议尚未开始/)
 const host=createDesktopMediaApi({legacy:{getMeetingStatus(){},ensureJoinableMeeting(){}},desktop:()=>true,current:()=>true,userId:()=>'host',get:async()=>({data:row})})
 assert.equal((await host.ensureJoinableMeeting('123456789')).data.meeting_id,'9')
})
const config={data:{permissions:{can_start:true,can_join:false,can_schedule:true}}}
const row={meeting_id:'9',meeting_code:'123456789',creator_id:'self',status:'scheduled',created_mode:'scheduled'}
await test('scheduled host checks start permission, ownership and preserves delayed lifecycle',async()=>{
 let calls=[];const api=createDesktopMeetings({getOwner:()=> 'self',get:async path=>path.endsWith('/config')?config:{data:row},post:async(...args)=>{calls.push(args);return {data:row}}}); const result=await api.startScheduled(row);assert.equal(result.status,'scheduled');assert.equal(calls[0][0],'/front/api/meeting/start');assert.deepEqual(calls[0][1],{meeting_id:'9'});assert.equal(calls[0][2].ignoreAuthExpired,true)
})
await test('scheduled start refuses missing permission or wrong owner before writes',async()=>{
 for(const [permissions,owner] of [[{},'self'],[config.data.permissions,'other']]){let writes=0;const api=createDesktopMeetings({getOwner:()=>owner,get:async path=>path.endsWith('/config')?{data:{permissions}}:{data:row},post:async()=>{writes++}});await assert.rejects(api.startScheduled(row));assert.equal(writes,0)}
})
await test('permission application only requests unowned abilities and validates pending ACK',async()=>{
 let payload;const api=createDesktopMeetings({get:async path=>path.endsWith('/config')?config:{data:{data:[]}},post:async(path,data)=>{payload=data;return {data:{id:3,status:'pending'}}}});await api.applyPermission({want_start:true,want_join:true,description:'  access  '});assert.deepEqual(payload,{want_start:0,want_join:1,want_schedule:0,description:'access'})
})
await test('existing pending application and no unowned selection do not create duplicates',async()=>{
 let writes=0;const api=createDesktopMeetings({get:async path=>path.endsWith('/config')?config:{data:{data:[{status:'pending'}]}},post:async()=>{writes++}});await assert.rejects(api.applyPermission({want_join:true,description:'x'}),/待审核/);await assert.rejects(api.applyPermission({want_start:true,description:'x'}),/未开通/);assert.equal(writes,0)
})
await test('permission write uncertainty does not retry',async()=>{
 let writes=0;const api=createDesktopMeetings({get:async path=>path.endsWith('/config')?config:{data:[]},post:async()=>{writes++;return {data:null}}});await assert.rejects(api.applyPermission({want_join:true,description:'x'}),/未确认/);assert.equal(writes,1)
})
await test('call records respect original pagination and stale response ownership',async()=>{
 let current=true;const gate=deferred();const read=createDesktopCallRecords({current:()=>current,get:()=>gate.promise});const pending=read(1);current=false;gate.resolve({data:{records:[],total:0}});await assert.rejects(pending);let args;const good=createDesktopCallRecords({get:async(...a)=>{args=a;return {data:{records:[{id:1}],total:1}}}});assert.deepEqual(await good(1),{items:[{id:1}],hasMore:false});assert.deepEqual(args[1],{page:1,pageSize:20})
})
await test('call display and filters follow caller/receiver and status contract',()=>{
 const record={id:1,caller_id:'other',receiver_id:'self',caller_nickname:'Friend',status:0,call_type:'c100'};assert.equal(callRecordPeer(record,'self').userID,'other');assert.equal(callRecordStatus(record,'self'),'未接来电');assert.equal(filterCallRecords([record],'audio').length,0);assert.equal(filterCallRecords([record],'missed').length,1)
})
// Uni preprocessing: these fixtures inspect only H5 code; do not run lifecycle,
// log in, start RTC, ask media permission or create a real stream.
function h5(source){const active=[true],lines=[];for(const line of source.split(/\r?\n/)){const open=line.match(/(?:\/\/|<!--)\s*#(ifdef|ifndef)\s+([\w\s|+-]+)/);if(open){if(active.at(-1)&&open.index>0)lines.push(line.slice(0,open.index));const on=open[2].replace(/--$/,'').trim().split(/\s*\|\|\s*/).includes('H5');active.push(active.at(-1)&&(open[1]==='ifdef'?on:!on));continue}if(/(?:\/\/|<!--)\s*#endif/.test(line)){active.pop();continue}if(active.at(-1))lines.push(line)}return lines.join('\n')}
await test('new desktop media components and existing H5-only branches compile',async()=>{
 for(const path of ['../components/DesktopMediaWorkspace.vue','../components/DesktopMediaInvitation.vue','../components/DesktopMeetingAccess.vue','../components/DesktopCallRecords.vue','../../pages/meeting/room.vue','../../pages/live/index.vue','../../pages/live/watch.vue','../../pages/call/index.vue']){
  const raw=await readFile(new URL(path,import.meta.url),'utf8'),source=h5(raw).replace(/<script[^>]*lang="renderjs"[^>]*>[\s\S]*?<\/script>/g,''),{descriptor,errors}=parse(source);assert.deepEqual(errors,[],path);const script=compileScript(descriptor,{id:path});const output=compileTemplate({source:descriptor.template.content,filename:path,id:path,compilerOptions:{bindingMetadata:script.bindings}});assert.deepEqual(output.errors,[],path)
 }
})
await test('desktop live remains WebRTC low-latency and entry never captures devices',async()=>{
 const watch=await readFile(new URL('../../pages/live/watch.vue',import.meta.url),'utf8');assert.match(watch,/LEBPlayer/);assert.match(watch,/直播播放地址不是快直播协议/);const studio=await readFile(new URL('../../pages/live/index.vue',import.meta.url),'utf8');const mount=studio.match(/onMounted\(\(\) => \{([\s\S]*?)\n\}\)/)[1];assert.doesNotMatch(mount,/beginLive|resumeLive|startLocal|getUserMedia|loadDesktopDevices/);assert.match(studio,/enumerateDevices\(\)/);assert.match(studio,/requestDesktopClose/)
})
await test('desktop call navigation is opt-in and media invitations never leave the shell',async()=>{
 const call=await readFile(new URL('../../store/call.js',import.meta.url),'utf8');assert.match(call,/currentRoute === 'pages\/desktop\/index' && wantsDesktopClient\(\) && hasCallPresentationContext\(\)/);assert.match(call,/CustomEvent\('linkx:desktop-navigate'/);assert.match(call,/getElementById\('desktop-call-surface'\)/)
 const invitation=await readFile(new URL('../components/DesktopMediaInvitation.vue',import.meta.url),'utf8');assert.doesNotMatch(invitation,/uni\.navigateTo|contactChoose|sdk\.sendMessage/);assert.match(invitation,/createMeetingInvitationSender/);assert.match(invitation,/createDesktopLiveShare/);assert.match(invitation,/visibilitychange/)
})
await test('desktop studio close waits for confirmed stop and keeps failed or canceled sessions open',async()=>{
 const studio=await readFile(new URL('../../pages/live/index.vue',import.meta.url),'utf8');const body=studio.match(/async function requestDesktopClose\(\) \{([^\n]+)\}/)[1];let stopped=false,closes=0;const liveSession={value:{id:1}},needsLiveRefresh={value:false},starting={value:false},stopping={value:false};const close=new Function('starting','stopping','liveSession','needsLiveRefresh','endLive','desktopEmit',`return async()=>{${body}}`)(starting,stopping,liveSession,needsLiveRefresh,async()=>{if(stopped)liveSession.value=null},()=>closes++);await close();assert.equal(closes,0);stopped=true;await close();assert.equal(closes,1)
})
console.log(`Desktop media: ${passed} offline groups passed; real audio/video acceptance remains pending.`)
