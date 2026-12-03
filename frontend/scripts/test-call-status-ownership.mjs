import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'

const source=readFileSync(new URL('../store/call.js',import.meta.url),'utf8')
const start=source.indexOf('  async function pollCallStatus()'),end=source.indexOf('  async function connectRoom(',start)
assert.ok(start>=0 && end>start)
const deferred=()=>{let resolve;const promise=new Promise(done=>{resolve=done});return {promise,resolve}}
function fixture() {
  const statusReply=deferred(),profileReply=deferred(),events=[]
  const app=new Function('deps', `
    let statusPollInFlight=false,callSession=1,auth='account-a';
    const roomName={value:''},isActive={value:false};
    const getBusinessToken=()=>'test-only',getAuthSessionID=()=>auth;
    const getCallStatus=()=>deps.statusReply.promise;
    const getUsersInfo=()=>{deps.events.push('profile');return deps.profileReply.promise};
    const useContactStore=()=>({friendList:[]});
    const resetState=()=>deps.events.push('reset');
    const console={warn:()=>deps.events.push('warning')};
    ${source.slice(start,end)}
    return {pollCallStatus,replaceAuth:()=>{auth='account-b'},replaceCall:()=>{callSession++},isActive,
      inFlight:()=>statusPollInFlight};
  `)({statusReply,profileReply,events})
  return {app,statusReply,profileReply,events}
}
let passed=0
async function test(name,run){await run();passed++;console.log('PASS '+name)}
const pending={data:{status:'ringing',roomName:'owned-test-room',peerID:'test-peer'}}
for(const change of ['replaceAuth','replaceCall']) {
  await test(`late status after ${change} cannot restore a stale invitation`,async()=>{
    const f=fixture(),work=f.app.pollCallStatus();f.app[change]();f.statusReply.resolve(pending);await work
    assert.deepEqual(f.events,[]);assert.equal(f.app.inFlight(),false)
  })
  await test(`late peer profile after ${change} cannot restore a stale invitation`,async()=>{
    const f=fixture(),work=f.app.pollCallStatus();f.statusReply.resolve(pending);await Promise.resolve()
    assert.deepEqual(f.events,['profile']);f.app[change]();f.profileReply.resolve({data:[]});await work
    assert.deepEqual(f.events,['profile']);assert.equal(f.app.inFlight(),false)
  })
}
await test('current idle status remains idle and unlocks the next poll',async()=>{
  const f=fixture(),work=f.app.pollCallStatus();f.statusReply.resolve({data:{status:'idle'}});await work
  assert.deepEqual(f.events,[]);assert.equal(f.app.inFlight(),false)
})
console.log(`Call status ownership: ${passed} actual-source groups passed; synthetic replies only.`)
