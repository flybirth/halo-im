import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
const code = name => readFileSync(new URL(`../${name}`,import.meta.url),'utf8').replace(/import[\s\S]*?from ['"][^'"]+['"]\r?\n/g,'').replace(/^export default request\s*$/gm,'').replace(/^export /gm,'')
const deferred = () => { let resolve,reject;const promise=new Promise((a,b)=>{resolve=a;reject=b});return{promise,resolve,reject} }
const drain=async()=>{for(let i=0;i<12;i++)await Promise.resolve()}
let groups=0;async function test(name,run){await run();groups++;console.log(`PASS ${name}`)}
function requestHarness(options={}){
 const state={owner:'a',session:'s1',requests:[],actions:[],token:'a-token'}
 const deps={config:{initializeRuntimeOrigin:async()=>{},getBusinessUrl:()=> 'https://fixture.invalid'},getIMUserID:()=>state.owner,getAuthSessionID:()=>state.session,getBusinessToken:()=>state.token,refreshSession:async()=>{state.actions.push('refresh')},logoutSDK:async()=>{state.actions.push('logout')},exitExpiredSession:()=>state.actions.push('exit'),console:{error(){}},uni:{request:request=>state.requests.push(request),setStorageSync(){},showToast:()=>state.actions.push('toast')},...options}
 return{state,request:new Function(...Object.keys(deps),`${code('api/request.js')}\nreturn request;`)(...Object.values(deps))}
}
await test('shared business transport blocks account changes before request dispatch',async()=>{
 const wait=deferred(),run=requestHarness({config:{initializeRuntimeOrigin:()=>wait.promise,getBusinessUrl:()=> 'https://fixture.invalid'}})
 const pending=run.request({url:'/front/api/user/profile'});run.state.owner='b';wait.resolve();await assert.rejects(pending,error=>error.authSessionSuperseded);assert.equal(run.state.requests.length,0)
})
await test('shared transport rejects late success, transport failure and both 401 forms without touching new login',async()=>{
 for(const result of ['success','fail','http401','body401']){
  const run=requestHarness(),pending=run.request({url:'/front/api/user/profile'});await drain();run.state.session='s2'
  if(result==='fail')run.state.requests[0].fail({errMsg:'network'})
  else run.state.requests[0].success({statusCode:result==='http401'?401:200,data:{code:result==='body401'?401:0,data:{private:true}}})
  await assert.rejects(pending,error=>error.authSessionSuperseded);assert.deepEqual(run.state.actions,[])
 }
})
await test('shared 401 refresh completion cannot replay or exit a replacement login',async()=>{
 const wait=deferred(),run=requestHarness({refreshSession:()=>wait.promise}),pending=run.request({url:'/front/api/user/profile'});await drain()
 void run.state.requests[0].success({statusCode:401,data:{code:401}});await drain();run.state.owner='b';wait.reject(Object.assign(new Error('expired'),{authSessionInvalid:true}))
 await assert.rejects(pending,error=>error.authSessionSuperseded);assert.equal(run.state.requests.length,1);assert.deepEqual(run.state.actions,[])
})
function refreshHarness(){
 const state={owner:'a',session:'s1',refresh:'r1',requests:[],saved:[]}
 const deps={config:{initializeRuntimeOrigin:async()=>{},getBusinessUrl:()=> 'https://fixture.invalid'},getRefreshToken:()=>state.refresh,getIMUserID:()=>state.owner,getAuthSessionID:()=>state.session,getClientDeviceID:()=> 'fixture-device',getOpenIMPlatformID:()=>5,
 setAuthSession:data=>{state.saved.push(data);state.refresh=data.refresh_token||state.refresh},setBusinessToken(){},setIMToken(){},setIMUserID(){},setUserID(){},setUserInfo(){},uni:{request:options=>state.requests.push(options)}}
 return{state,refresh:new Function(...Object.keys(deps),`${code('services/auth-session.js')}\nreturn refreshSession;`)(...Object.values(deps))}
}
const refreshed=owner=>({statusCode:200,data:{code:0,data:{user_id:owner,token:'synthetic',refresh_token:'new-'+owner}}})
await test('refresh rejects late credentials and late invalid-session response from previous login',async()=>{
 for(const success of [true,false]){const run=refreshHarness(),pending=run.refresh();await drain();run.state.owner='b';run.state.session='s2';run.state.requests[0].success(success?refreshed('a'):{statusCode:401,data:{code:401}});await assert.rejects(pending,error=>error.authSessionSuperseded&&error.authSessionInvalid===false);assert.equal(run.state.saved.length,0)}
})
await test('new login refresh starts independently and old finally cannot clear its single-flight lock',async()=>{
 const run=refreshHarness(),old=run.refresh();await drain();run.state.owner='b';run.state.session='s2';run.state.refresh='r2';const newer=run.refresh();await drain();assert.equal(run.state.requests.length,2)
 run.state.requests[0].success(refreshed('a'));await assert.rejects(old);assert.equal(run.refresh(),newer)
 run.state.requests[1].success(refreshed('b'));await newer;assert.equal(run.state.saved.length,1);assert.equal(run.state.saved[0].user_id,'b')
})
await test('refresh refuses payload credentials for a different user',async()=>{
 const run=refreshHarness(),pending=run.refresh();await drain();run.state.requests[0].success(refreshed('wrong'));await assert.rejects(pending,error=>error.authSessionSuperseded);assert.equal(run.state.saved.length,0)
})
await test('queued force refresh cannot run under an account installed by another continuation',async()=>{
 const run=refreshHarness(),pending=run.refresh(),force=run.refresh({forceIMToken:true});await drain();run.state.owner='b';run.state.session='s2';run.state.requests[0].success(refreshed('a'));await assert.rejects(pending);await assert.rejects(force);assert.equal(run.state.requests.length,1)
})
console.log(`Desktop shared authentication isolation: ${groups} groups passed (memory-only).`)
