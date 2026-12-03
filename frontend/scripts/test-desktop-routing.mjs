import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
const root = new URL('../',import.meta.url)
const load=async path=>import(`data:text/javascript;base64,${Buffer.from(readFileSync(new URL(path,root),'utf8')).toString('base64')}`)
const navigation=await load('desktop/navigation.js'), account=await load('desktop/services/desktopAccount.js')
const source=readFileSync(new URL('pages/desktop/index.vue',root),'utf8').match(/<script setup>([\s\S]*?)<\/script>/)[1].replace(/^import .*$/gm,'')
function harness(){
 const state={owner:'a',session:'s1',sdk:'a',ready:true,logged:true,closed:0,events:[],title:'',watchers:[]}
 const user={selfInfo:{nickname:'test'},isSyncing:false},conversations={unReadCount:{value:0},conversationList:[]}
 const deps={...navigation,accountRoute:account.accountRoute,ref:value=>({value}),computed:fn=>({get value(){return fn()}}),defineAsyncComponent:fn=>fn,nextTick:async()=>{},watch:(value,callback)=>state.watchers.push([value,callback]),onMounted(){},onUnmounted(){},onLoad(){},onShow(){},onHide(){},storeToRefs:obj=>obj,useUserStore:()=>user,useConversationStore:()=>conversations,getIMUserID:()=>state.owner,getAuthSessionID:()=>state.session,isLoggedIn:()=>state.logged,getLoginUserIDSync:()=>state.sdk,isIMSessionReady:()=>state.ready,authInProgress:{value:false},createDesktopNotifications:()=>({dispose:()=>state.closed++,clear(){},receive(){}}),IMSDK:{on(){},off(){}},IMEvents:{OnRecvNewMessages:'new'},extractIMArray:value=>value,DesktopLogin:{},DesktopMessages:{},DesktopContacts:{},navigator:{onLine:true},document:{hidden:false,hasFocus:()=>true,set title(value){state.title=value}},window:{location:{reload(){}},addEventListener(){},removeEventListener(){}}}
 const shell=new Function(...Object.keys(deps),`${source}\nreturn {navigate,select,openConversation,syncOwner,deliverRoute,closeMedia,active,conversationChanged,owner,ownerSession,sessionConflict,section,visited,contacts,meetings,live,discover,account,messages,media,mediaRoute,mediaVisible,mediaParams,recordsVisible,workspaceError};`)(...Object.values(deps))
 shell.syncOwner();return{shell,state}
}
let groups=0;async function test(name,run){await run();groups++;console.log(`PASS ${name}`)}
await test('contact/group settings retain explicit conversation context and stay in desktop',async()=>{
 const{shell}=harness(),routes=[];shell.contacts.value={openRoute:(path,params)=>routes.push({path,params})}
 await shell.navigate({url:'/pages/conversation/groupSettings/index',params:{conversation:{conversationID:'g1',groupID:'group'}}});assert.equal(shell.section.value,'contacts');assert.equal(routes[0].params.conversation.groupID,'group')
})
await test('deferred lazy destination is delivered once and never after owner/section changes',async()=>{
 const{shell,state}=harness(),routes=[];await shell.navigate({url:'/pages/profile/privacy/index'});shell.account.value={openRoute:(...args)=>routes.push(args)};shell.deliverRoute();shell.deliverRoute();assert.equal(routes.length,1)
 shell.account.value=null;await shell.navigate({url:'/pages/profile/invite/index'});state.session='s2';shell.account.value={openRoute:(...args)=>routes.push(args)};shell.deliverRoute();assert.equal(routes.length,1)
})
await test('favorite original resolves exact history anchor through new messages component',async()=>{
 const{shell}=harness(),opened=[];shell.messages.value={openConversation:(...args)=>opened.push(args)};await shell.openConversation({conversation:{conversationID:'c1'},messageID:'m1'});assert.deepEqual(opened,[[{conversationID:'c1'},{messageID:'m1'}]])
})
await test('meeting/live stages persist while other workspaces are selected and require leave before replacement',async()=>{
 const{shell}=harness();await shell.navigate({url:'/pages/meeting/room?meeting_code=123456'});assert.equal(shell.mediaVisible.value,true);assert.equal(shell.active('messages'),false)
 shell.select('messages');assert.equal(shell.mediaVisible.value,false);assert.equal(shell.mediaRoute.value,'/pages/meeting/room')
 shell.media.value={requestClose:async()=>{}};await shell.navigate({url:'/pages/live/watch?stream_id=live_fixture'});assert.equal(shell.mediaRoute.value,'/pages/meeting/room');assert.match(shell.workspaceError.value,/先结束/)
 shell.media.value={requestClose:async()=>shell.closeMedia()};await shell.navigate({url:'/pages/live/watch?stream_id=live_fixture'});assert.equal(shell.mediaRoute.value,'/pages/live/watch')
})
await test('call records and profile/discover routes do not switch to old mobile pages',async()=>{
 const{shell}=harness();await shell.navigate({url:'/pages/call/records'});assert.equal(shell.recordsVisible.value,true)
 await shell.navigate({url:'/pages/discover/article/index?id=security-guide'});assert.equal(shell.section.value,'discover');assert.equal(shell.recordsVisible.value,false)
 await shell.navigate({url:'javascript:alert(1)'});assert.match(shell.workspaceError.value,/无法打开/)
})
await test('late leave confirmation cannot open old media parameters for a replacement login',async()=>{
 const{shell,state}=harness();await shell.navigate({url:'/pages/meeting/room?meeting_code=old'})
 shell.media.value={requestClose:async()=>{shell.closeMedia();state.session='replacement'}}
 await shell.navigate({url:'/pages/live/watch?stream_id=live_old'});assert.equal(shell.mediaRoute.value,'')
})
await test('SDK reconnect preserves existing workspace but a new login session locks and disposes notifications',()=>{
 const{shell,state}=harness();state.ready=false;shell.syncOwner();assert.equal(shell.owner.value,'a')
 state.ready=true;state.session='s2';shell.syncOwner();assert.equal(shell.owner.value,'');assert.equal(shell.sessionConflict.value,true);assert.equal(state.closed,1)
})
await test('signed-out shell clears owned media, routes and notifications',async()=>{
 const{shell,state}=harness();await shell.navigate({url:'/pages/live/index'});state.logged=false;state.owner='';shell.syncOwner();assert.equal(shell.mediaRoute.value,'');assert.equal(shell.owner.value,'');assert.equal(state.closed,1)
})
console.log(`Desktop shell routing/lifecycle: ${groups} groups passed (isolated setup).`)
