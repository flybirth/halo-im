import assert from 'node:assert/strict'
import {readFileSync} from 'node:fs'
import {createDesktopCompiler} from '../build/native-controls.mjs'
const source=readFileSync(new URL('../services/desktopDiscussion.js',import.meta.url),'utf8')
const {createDiscussionTracker,discussionAcknowledgement,createDesktopDiscussionSender}=await import(`data:text/javascript;base64,${Buffer.from(source).toString('base64')}`)
const page=readFileSync(new URL('../components/DesktopDiscussion.vue',import.meta.url),'utf8')
const deferred=()=>{let resolve,reject;const promise=new Promise((a,b)=>{resolve=a;reject=b});return{promise,resolve,reject}}
let groups=0
async function test(name,run){await run();groups++;console.log(`PASS ${name}`)}
const message=(id,self=false)=>({id,self,userName:'合成参与者',text:`讨论 ${id}`,time:'10:00'})
await test('initial history is read, incoming messages while scrolled away are unread and self messages excluded',()=>{
 const tracker=createDiscussionTracker(),rows=[message(1)];assert.equal(tracker.update(rows,{following:false}),0);rows.push(message(2),message(3,true));assert.equal(tracker.update(rows,{following:false}),1);assert.equal(tracker.update(rows,{following:false}),1);assert.equal(tracker.update(rows,{following:true}),0)
})
await test('hidden workspace does not mark arrivals read; return follows latest only when already at bottom',()=>{
 const t=createDiscussionTracker();t.update([message(1)]);assert.equal(t.update([message(1),message(2)],{visible:false}),1);assert.equal(t.update([message(1),message(2)],{visible:true,following:false}),1);assert.equal(t.read(),0);t.reset();assert.equal(t.update([message(900)],{visible:false}),0)
})
await test('long discussions retain at most 500 unread IDs and no removed history',()=>{
 const t=createDiscussionTracker();t.update([]);const rows=Array.from({length:10000},(_,i)=>message(i+1));assert.equal(t.update(rows,{following:false}),500);assert.equal(t.update(rows,{following:false}),500);assert.equal(t.update([message(10000)],{following:false}),1)
})
await test('ACK requires same sender, positive server ID, exact content and successful envelope',()=>{
 const row={id:1,user_id:'self',content:'hello'};assert.equal(discussionAcknowledgement({code:0,data:row},'self','hello'),row);assert.equal(discussionAcknowledgement({data:{message:row}},'self','hello'),row)
 for(const value of [null,{}, {data:null},{code:500,data:row},{data:{...row,id:0}},{data:{...row,user_id:'other'}},{data:{...row,content:'wrong'}}])assert.throws(()=>discussionAcknowledgement(value,'self','hello'),/结果未确认/)
})
await test('discussion writes once, only append confirmed ACK and single-flight repeated submission',async()=>{
 const gate=deferred();let requests=0;const rows=[],send=createDesktopDiscussionSender({owner:'self',current:()=>true,request:()=>{requests++;return gate.promise},append:row=>rows.push(row)}),pending=send(' hello ')
 await assert.rejects(send('hello'),/正在发送/);assert.equal(rows.length,0);gate.resolve({data:{id:1,user_id:'self',content:'hello'}});await pending;assert.equal(requests,1);assert.equal(rows.length,1)
})
await test('missing/error ACK and transport timeout never silently replay or append optimism',async()=>{
 for(const response of [null,{data:{}},{code:401}]){let writes=0;const send=createDesktopDiscussionSender({owner:'self',current:()=>true,request:async()=>{writes++;return response},append:()=>assert.fail()});await assert.rejects(send('hello'));assert.equal(writes,1)}
 let writes=0;const send=createDesktopDiscussionSender({owner:'self',current:()=>true,request:async()=>{writes++;throw Error('522')},append:()=>assert.fail()});await assert.rejects(send('hello'));assert.equal(writes,1)
})
await test('ownership invalidation rejects before write and discards late ACK',async()=>{
 let current=false,writes=0;const gate=deferred(),send=createDesktopDiscussionSender({owner:'self',current:()=>current,request:()=>{writes++;return gate.promise},append:()=>assert.fail()});await assert.rejects(send('hello'));assert.equal(writes,0);current=true;const pending=send('hello');current=false;gate.resolve({data:{id:1,user_id:'self',content:'hello'}});await assert.rejects(pending,/已停止/)
})
function component(overrides={}){
 const mounted=[],unmounted=[],props={messages:[],contextKey:'self:session:room',active:true,disabled:false,send:async()=>({id:1}),...overrides}
 const deps={unmounted,defineProps:()=>props,ref:value=>({value}),watch(){},onMounted:fn=>mounted.push(fn),onBeforeUnmount:fn=>unmounted.push(fn),nextTick:async()=>{},createDiscussionTracker}
 const script=page.match(/<script setup>([\s\S]*?)<\/script>/)[1].replace(/^import .*$/gm,'')
 const state=new Function(...Object.keys(deps),`${script};return {draft,error,sending,submit,keydown,setComposing(value){composing=value},unmount(){for(const fn of unmounted)fn()}}`)(...Object.values(deps))
 return{props,state}
}
await test('real component failed send retains draft and never renders fake success',async()=>{
 const h=component({send:async()=>{throw Error('raw private diagnostics')}});h.state.draft.value='保留草稿';await h.state.submit();assert.equal(h.state.draft.value,'保留草稿');assert.match(h.state.error.value,/不会自动重发/);assert.equal(h.state.sending.value,false)
})
await test('real component confirmed send clears only the exact submitted draft',async()=>{
 const gate=deferred(),h=component({send:()=>gate.promise});h.state.draft.value='first';const pending=h.state.submit();h.state.draft.value='new draft';gate.resolve({id:1});await pending;assert.equal(h.state.draft.value,'new draft');await h.state.submit();assert.equal(h.state.draft.value,'')
})
await test('hide preserves a confirmed in-flight result, context switch/unmount do not mutate new state',async()=>{
 const gate=deferred(),h=component({send:()=>gate.promise});h.state.draft.value='sent';const pending=h.state.submit();h.props.active=false;gate.resolve({id:1});await pending;assert.equal(h.state.draft.value,'')
 for(const action of [h=>h.props.contextKey='other',h=>h.state.unmount()]){const gate=deferred(),h=component({send:()=>gate.promise});h.state.draft.value='old';const pending=h.state.submit();action(h);h.state.draft.value='new';gate.resolve({id:1});await pending;assert.equal(h.state.draft.value,'new')}
})
await test('Chinese IME composition, keyCode 229 and Shift+Enter never submit',async()=>{
 let writes=0;const h=component({send:async()=>{writes++;return{id:1}}});h.state.draft.value='中文';for(const extra of [{isComposing:true},{keyCode:229},{which:229},{shiftKey:true}])h.state.keydown({key:'Enter',preventDefault:()=>assert.fail(),...extra});h.state.setComposing(true);h.state.keydown({key:'Enter',preventDefault:()=>assert.fail()});assert.equal(writes,0);h.state.setComposing(false);h.state.keydown({key:'Enter',preventDefault(){}});await Promise.resolve();assert.equal(writes,1)
})
await test('real component compiles; both live roles and meeting use owned native discussion without replacing mobile',()=>{
 const compiler=createDesktopCompiler(),{descriptor,errors}=compiler.parse(page,{filename:'DesktopDiscussion.vue'});assert.deepEqual(errors,[]);assert.ok(compiler.compileScript(descriptor,{id:'discussion-fixture',inlineTemplate:true}).content)
 for(const path of ['pages/meeting/room.vue','pages/live/index.vue','pages/live/watch.vue']){const text=readFileSync(new URL(`../../${path}`,import.meta.url),'utf8');assert.match(text,/<DesktopDiscussion v-if="desktopMode/);assert.match(text,/createDesktopDiscussionSender/);assert.match(text,/desktopActive/);assert.match(text,/props.desktopMode && (discussionMessages|chatMessages).value.length > 500/)}
})
console.log(`${groups} desktop discussion groups passed; offline lifecycle/ACK tests, no real discussion or media acceptance.`)
