import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import { createDesktopCompiler } from '../build/native-controls.mjs'
const source = readFileSync(new URL('../services/desktopCallDevices.js', import.meta.url), 'utf8')
const { createDesktopCallDevices, desktopDeviceError } = await import(`data:text/javascript;base64,${Buffer.from(source).toString('base64')}`)
const deferred = () => { let resolve, reject; const promise = new Promise((a, b) => { resolve = a; reject = b }); return {promise, resolve, reject} }
const devices = [
  {kind:'audioinput',deviceId:'mic-1',label:'USB 麦克风'},
  {kind:'videoinput',deviceId:'cam-1',label:'USB 摄像头'},
  {kind:'audiooutput',deviceId:'speaker-1',label:'USB 耳机'},
]
function fixture(options={}) {
 const calls=[], committed=[]
 const client={async updateLocalAudio(value){calls.push(['audio',value])},async updateLocalVideo(value){calls.push(['video',value])},async switchActiveDevice(...value){calls.push(['switch',...value]);return true},...options.client}
 let context={native:false,connected:true,visible:true,owner:'self',sdkOwner:'self',session:'session-1',call:'call-1',provider:'tencent',client,video:true,cameraEnabled:true,muted:true,...options.context}
 const media={async enumerateDevices(){calls.push(['list']);return devices},...options.media}
 const sdk={async setCurrentSpeaker(value){calls.push(['output',value])},...options.sdk}
 const adapter=createDesktopCallDevices({context:()=>context,mediaDevices:()=>media,tencent:()=>sdk,outputSupported:()=>options.outputSupported!==false,commit:(...value)=>committed.push(value)})
 return {adapter,calls,committed,client,media,sdk,get context(){return context},set context(value){context=value}}
}
let groups=0
async function test(name,fn){await fn();groups++;console.log(`PASS ${name}`)}
await test('capability inspection never enumerates or requests capture',async()=>{
 const f=fixture();assert.deepEqual(f.adapter.capabilities(),{enumerate:true,audioinput:true,videoinput:true,audiooutput:true});assert.deepEqual(f.calls,[])
 assert.doesNotMatch(source,/getUserMedia|getMicrophoneList|getSpeakerList|getCameraList/)
})
await test('native, disconnected and mismatched SDK sessions have no device controls',async()=>{
 for(const context of [{native:true},{connected:false},{sdkOwner:'other'},{client:null},{owner:''}]){const f=fixture({context});assert.equal(f.adapter.capabilities().enumerate,false);await assert.rejects(f.adapter.list());assert.deepEqual(f.calls,[])}
})
await test('browser output capability and actual SDK method are both mandatory',async()=>{
 assert.equal(fixture({outputSupported:false}).adapter.capabilities().audiooutput,false)
 assert.equal(fixture({sdk:{setCurrentSpeaker:undefined}}).adapter.capabilities().audiooutput,false)
 assert.equal(fixture({media:{enumerateDevices:undefined}}).adapter.capabilities().enumerate,false)
 assert.equal(fixture({context:{video:false}}).adapter.capabilities().videoinput,false)
 const f=fixture({outputSupported:false});await assert.rejects(f.adapter.select('audiooutput','speaker-1'),/不支持/);assert.deepEqual(f.calls,[])
})
await test('device listing filters unknown kinds, duplicate/empty IDs and unsupported outputs',async()=>{
 const f=fixture({outputSupported:false,media:{async enumerateDevices(){return [...devices,devices[0],{kind:'audioinput',deviceId:'mic-2',label:''},{kind:'other',deviceId:'x'},{kind:'videoinput',deviceId:''},null]}}})
 assert.deepEqual(await f.adapter.list(),[{kind:'audioinput',id:'mic-1',label:'USB 麦克风'},{kind:'videoinput',id:'cam-1',label:'USB 摄像头'},{kind:'audioinput',id:'mic-2',label:'麦克风 1'}])
})
await test('TRTC microphone uses incremental configuration without changing mute',async()=>{
 const f=fixture();await f.adapter.select('audioinput','mic-1');assert.deepEqual(f.calls,[['list'],['audio',{option:{microphoneId:'mic-1'}}]]);assert.equal(f.committed[0][1],'mic-1')
})
await test('TRTC camera and output use actual SDK acknowledged methods',async()=>{
 const f=fixture();await f.adapter.select('videoinput','cam-1');await f.adapter.select('audiooutput','speaker-1')
 assert.deepEqual(f.calls,[['list'],['video',{option:{cameraId:'cam-1'}}],['list'],['output','speaker-1']]);assert.equal(f.committed.length,2)
})
await test('off camera remains off and device choice cannot secretly turn it on',async()=>{
 const f=fixture({context:{cameraEnabled:false}});await assert.rejects(f.adapter.select('videoinput','cam-1'),/开启摄像头/);assert.deepEqual(f.calls,[])
 const gate=deferred(),pending=fixture({media:{enumerateDevices:()=>gate.promise}});const change=pending.adapter.select('videoinput','cam-1');pending.context.cameraEnabled=false;gate.resolve(devices);await assert.rejects(change,/开启摄像头/);assert.deepEqual(pending.committed,[]);assert.deepEqual(pending.calls,[])
})
await test('device disappearing before selection cannot call the SDK',async()=>{
 const f=fixture({media:{async enumerateDevices(){return []}}});await assert.rejects(f.adapter.select('audioinput','mic-1'),/已断开/);assert.deepEqual(f.calls,[]);assert.deepEqual(f.committed,[])
})
await test('LiveKit requires an explicit true result, not void or false',async()=>{
 for(const result of [undefined,false,null]){const f=fixture({context:{provider:'livekit'},client:{async switchActiveDevice(){return result}}});await assert.rejects(f.adapter.select('audioinput','mic-1'),/未成功/);assert.equal(f.committed.length,0)}
 const f=fixture({context:{provider:'livekit'}});await f.adapter.select('audioinput','mic-1');assert.deepEqual(f.calls,[['list'],['switch','audioinput','mic-1']]);assert.equal(f.committed.length,1)
})
await test('SDK rejection never commits selection and retry is manual only',async()=>{
 let attempted=0;const f=fixture({client:{async updateLocalAudio(){attempted++;throw Error('sensitive SDK URL')}}})
 await assert.rejects(f.adapter.select('audioinput','mic-1'));assert.equal(attempted,1);assert.equal(f.committed.length,0)
 await assert.rejects(f.adapter.select('audioinput','mic-1'));assert.equal(attempted,2)
})
await test('single-flight switching waits for SDK completion before success',async()=>{
 const gate=deferred(),f=fixture({client:{updateLocalAudio:()=>gate.promise}}),changing=f.adapter.select('audioinput','mic-1')
 await Promise.resolve();await Promise.resolve();assert.equal(f.committed.length,0)
 await assert.rejects(f.adapter.select('audioinput','mic-1'),/尚未完成/);gate.resolve();await changing;assert.equal(f.committed.length,1)
})
await test('owner, auth session, SDK, provider, call and visibility changes stop post-enumeration SDK writes',async()=>{
 for(const change of [{owner:'other'},{sdkOwner:'other'},{session:'new'},{call:'new'},{provider:'livekit'},{client:{}},{visible:false},{connected:false},{native:true}]){
  const gate=deferred(),f=fixture({media:{enumerateDevices:()=>gate.promise}}),promise=f.adapter.select('audioinput','mic-1');Object.assign(f.context,change);gate.resolve(devices);await assert.rejects(promise,/通话或账号已改变/);assert.deepEqual(f.calls,[]);assert.deepEqual(f.committed,[])
 }
})
await test('late SDK completion after account or call change cannot commit success',async()=>{
 for(const change of [{owner:'other'},{sdkOwner:'other'},{session:'new'},{call:'new'},{visible:false},{client:{}}]){
  const gate=deferred(),f=fixture({client:{updateLocalAudio:()=>gate.promise}}),promise=f.adapter.select('audioinput','mic-1');await Promise.resolve();await Promise.resolve();Object.assign(f.context,change);gate.resolve();await assert.rejects(promise,/通话或账号已改变/);assert.deepEqual(f.committed,[])
 }
})
await test('component cancellation invalidates enumeration and SDK completion',async()=>{
 for(const step of ['list','sdk']){const gate=deferred(),f=fixture(step==='list'?{media:{enumerateDevices:()=>gate.promise}}:{client:{updateLocalAudio:()=>gate.promise}});let current=true;const promise=f.adapter.select('audioinput','mic-1',()=>current);await Promise.resolve();await Promise.resolve();current=false;gate.resolve(step==='list'?devices:undefined);await assert.rejects(promise,/已停止/);assert.deepEqual(f.committed,[])}
})
await test('malformed/null context and malformed device lists fail closed',async()=>{
 const f=fixture();f.context=null;await assert.rejects(f.adapter.list(),/已停止/)
 await assert.rejects(fixture({media:{async enumerateDevices(){return null}}}).adapter.list(),/未能加载/)
})
await test('user-facing errors never expose raw SDK diagnostics',async()=>{
 assert.equal(desktopDeviceError(Error('https://private.example?token=secret')),'设备切换失败，请检查连接后重试')
 assert.match(desktopDeviceError({name:'NotAllowedError'}),/未允许/);assert.match(desktopDeviceError({name:'NotFoundError'}),/不可用/)
})
await test('real device component compiles and choices wait on real controller completion',async()=>{
 const compiler=createDesktopCompiler(),filename='DesktopCallDevices.vue',source=readFileSync(new URL('../components/DesktopCallDevices.vue',import.meta.url),'utf8'),{descriptor,errors}=compiler.parse(source,{filename});assert.deepEqual(errors,[]);assert.ok(compiler.compileScript(descriptor,{id:'devices-fixture',inlineTemplate:true}).content)
 assert.match(source,/await props\.controller\.selectDesktopDevice/);assert.match(source,/visibilitychange/);assert.match(source,/onBeforeUnmount/);assert.match(source,/已切换到/)
})
console.log(`${groups} desktop call-device behavior groups passed; mocked SDK only, no capture, network, real call or real-device acceptance.`)
