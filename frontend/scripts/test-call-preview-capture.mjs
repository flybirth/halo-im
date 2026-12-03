import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'

const source = readFileSync(new URL('../store/call.js', import.meta.url), 'utf8')
const section = (start, end) => {
  const at = source.indexOf(start), until = source.indexOf(end, at + start.length)
  assert.ok(at >= 0 && until > at)
  return source.slice(at, until)
}
const functions = section('  function getTencentLocalVideoOption(', '  async function switchWholeCallToCN2(')
  + section('  function bindVideoElements(', '  function attachExistingTracks(')
const deferred = () => { let resolve; const promise = new Promise(done => { resolve = done }); return { promise, resolve } }
class Element {}
function fixture(client) {
  return new Function('client', 'HTMLElement', `
    let tencentClient=client, tencentLocalVideoStarted=false, tencentLocalVideoStartPromise=null;
    let videoElements={local:null,remote:null}, videoInputDeviceId='default';
    const isVideo={value:true}, cameraEnabled={value:true}, isActive={value:true}, mediaProvider={value:'tencent'};
    const TRTC={TYPE:{QOS_PREFERENCE_SMOOTH:'smooth'}}, isNativeAppRuntime=()=>false;
    const attachTencentRemoteVideo=async()=>{}, waitForTencentVideoElement=async()=>videoElements.local;
    ${functions}
    return {bindVideoElements,ensureTencentLocalVideoAttached,cameraEnabled,isActive,
      state:()=>({started:tencentLocalVideoStarted,pending:tencentLocalVideoStartPromise}),
      replace:next=>{tencentClient=next;tencentLocalVideoStarted=false;tencentLocalVideoStartPromise=null;}}
  `)(client, Element)
}
function client() {
  const pending = deferred(), starts = [], updates = []
  return { pending, starts, updates,
    startLocalVideo: options => { starts.push(options); return pending.promise },
    updateLocalVideo: async options => { updates.push(options) },
  }
}
let groups = 0
{
  const rtc=client(), app=fixture(rtc), first=new Element(), replacement=new Element(), track={kind:'video'}
  app.bindVideoElements(first,new Element())
  assert.equal(rtc.starts.length,0,'A preview mount must not preempt prepared capture')
  const publication=app.ensureTencentLocalVideoAttached(rtc,{videoTrack:track,requireElement:true})
  assert.equal(rtc.starts.length,1); assert.equal(rtc.starts[0].option.videoTrack,track)
  app.bindVideoElements(replacement,new Element())
  assert.equal(rtc.starts.length,1,'A view update during publication must not reopen the camera')
  rtc.pending.resolve(); assert.equal(await publication,true)
  assert.equal(rtc.updates.at(-1).view,replacement)
  app.bindVideoElements(first,new Element())
  assert.equal(rtc.starts.length,1); assert.equal(rtc.updates.at(-1).view,first)
  groups++; console.log('PASS prepared-track publication is the only initial capture; views rebind without reopening camera')
}
{
  const old=client(), next=client(), app=fixture(old)
  app.bindVideoElements(new Element(),new Element())
  const stale=app.ensureTencentLocalVideoAttached(old,{videoTrack:{kind:'video'}})
  app.replace(next)
  const current=app.ensureTencentLocalVideoAttached(next,{videoTrack:{kind:'video'}})
  const currentPromise=app.state().pending
  old.pending.resolve(); assert.equal(await stale,false)
  assert.equal(app.state().started,false); assert.equal(app.state().pending,currentPromise)
  next.pending.resolve(); assert.equal(await current,true)
  assert.equal(app.state().started,true); assert.equal(app.state().pending,null)
  groups++; console.log('PASS old publication completion cannot mark a new client started or clear its pending operation')
}
{
  const rtc=client(), app=fixture(rtc)
  app.bindVideoElements(new Element(),new Element())
  const pending=app.ensureTencentLocalVideoAttached(rtc,{videoTrack:{kind:'video'}})
  app.isActive.value=false; rtc.pending.resolve()
  assert.equal(await pending,false); assert.equal(app.state().started,false)
  app.isActive.value=true; app.cameraEnabled.value=false
  assert.equal(await app.ensureTencentLocalVideoAttached(rtc),false); assert.equal(rtc.starts.length,1)
  groups++; console.log('PASS hangup and disabled camera cannot be resurrected by a late preview publication')
}
console.log(`Call preview capture: ${groups} actual-source behavioral groups passed; no devices or network opened.`)
