import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
const source = readFileSync(new URL('../store/call.js', import.meta.url), 'utf8')
const section = (start, end) => source.slice(source.indexOf(start), source.indexOf(end, source.indexOf(start)))
const functions = section('  async function prepareH5LocalMedia(', '  async function toggleMute(')
const deferred = () => { let resolve, reject; const promise = new Promise((a,b) => { resolve=a; reject=b }); return { promise, resolve, reject } }
const media = () => {
  const tracks = ['audio','video'].map(kind => ({ kind, readyState: 'live', stops: 0, stop(){ this.stops++; this.readyState='ended' } }))
  return { tracks, getTracks:()=>tracks }
}
function fixture() {
  const requests = []
  const capture = () => { const request=deferred(); requests.push(request); return request.promise }
  const app = new Function('capture', `
    let preparedLocalMediaStream=null, preparedMediaGeneration=0, tencentLocalMediaStream=null, callSession=1;
    const isActive={value:true},cameraEnabled={value:false},microphoneError={value:''};
    const videoInputDeviceId='default',audioInputDeviceId='default';
    const VideoPresets={h540:{resolution:{width:960,height:540}}};
    const uni={getSystemInfoSync:()=>({uniPlatform:'web'})},navigator={mediaDevices:{getUserMedia:capture}};
    const describeLocalMediaError=()=> '设备不可用';
    ${functions}
    return {prepareH5LocalMedia,releasePreparedLocalMedia,takePreparedLocalMediaStream,releaseTencentLocalMedia,
      isActive,cameraEnabled,microphoneError, current:()=>preparedLocalMediaStream,
      adopt:()=>tencentLocalMediaStream=takePreparedLocalMediaStream(),
      reset:()=>{callSession++;releasePreparedLocalMedia();releaseTencentLocalMedia();cameraEnabled.value=false;}}
  `)(capture)
  return { ...app, requests }
}
{
  const app=fixture(), value=media(), pending=app.prepareH5LocalMedia(true)
  app.isActive.value=false; app.reset(); app.requests[0].resolve(value); await pending
  assert.equal(app.current(),null); assert.equal(app.cameraEnabled.value,false)
  assert.ok(value.tracks.every(track=>track.stops===1))
  console.log('PASS delayed permission response after hangup releases every track')
}
{
  const app=fixture(), old=media(), next=media()
  const oldRequest=app.prepareH5LocalMedia(true), newRequest=app.prepareH5LocalMedia(true)
  app.requests[1].resolve(next); await newRequest
  app.requests[0].resolve(old); await oldRequest
  assert.equal(app.current(),next); assert.ok(old.tracks.every(track=>track.stops===1))
  assert.ok(next.tracks.every(track=>track.stops===0)); app.reset()
  console.log('PASS old capture completion cannot overwrite a newer prepared stream')
}
{
  const app=fixture(), value=media(), pending=app.prepareH5LocalMedia(true)
  app.requests[0].resolve(value); await pending; assert.equal(app.adopt(),value)
  assert.equal(app.current(),null); app.releaseTencentLocalMedia(); app.releaseTencentLocalMedia()
  assert.ok(value.tracks.every(track=>track.stops===1))
  console.log('PASS adopted custom TRTC tracks are retained and released exactly once')
}
{
  const app=fixture(), pending=app.prepareH5LocalMedia(true)
  app.reset(); app.requests[0].reject(new Error('old permission error')); await pending
  assert.equal(app.microphoneError.value,''); assert.equal(app.current(),null)
  const disconnect=section('  async function disconnectRoom(', '  async function waitForRoomCleanup(')
  assert.ok(disconnect.indexOf('releaseTencentLocalMedia()') < disconnect.indexOf('if (!targetRoom)'))
  assert.match(source,/const prepared = takePreparedLocalMediaStream\(\)\s+tencentLocalMediaStream = prepared/)
  console.log('PASS stale capture errors do not pollute a new call; all disconnect paths release owned tracks')
}
