import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'

globalThis.fetch=async()=>{throw new Error('Offline contract forbids HTTP')}
globalThis.WebSocket=class{constructor(){throw new Error('Offline contract forbids sockets')}}
globalThis.window={}
let exitCode=0
try {
  const {getSDK,LoginStatus}=await import('@openim/client-sdk')
  const sdk=getSDK(),requests=[]
  sdk.loginStatus=LoginStatus.Logged;sdk.userID='synthetic-member'
  sdk.sendHttpRequest=async request=>{requests.push(request);return {}}
  const source=readFileSync(new URL('../composables/useIMSDK.js',import.meta.url),'utf8')
  const start=source.indexOf('export async function quitGroup('),end=source.indexOf('export async function setSelfInfo(',start)
  assert.ok(start>=0 && end>start)
  const quit=new Function('IMSDK',source.slice(start,end).replace('export async function','async function')+';return quitGroup')(sdk)
  await quit('synthetic-new-group')
  assert.equal(requests.length,1)
  assert.deepEqual(requests[0].data,{groupID:'synthetic-new-group',userID:'synthetic-member'})
  console.log('PASS actual wrapper and installed H5 SDK emit a scalar group ID, not a nested object (offline HTTP exit stub)')
  for(const invalid of ['',null,undefined,{}, {groupID:'synthetic-new-group'},'   ']) await assert.rejects(()=>quit(invalid),/群聊信息不完整/)
  assert.equal(requests.length,1)
  console.log('PASS invalid group context cannot submit a quit request')
  const native=readFileSync(new URL('../composables/openIMNative.js',import.meta.url),'utf8')
  const normalizeStart=native.indexOf('function normalizeArguments('),normalizeEnd=native.indexOf('\nfunction ',normalizeStart+10)
  assert.ok(normalizeStart>=0 && normalizeEnd>normalizeStart)
  const normalize=new Function('noArgumentMethods',native.slice(normalizeStart,normalizeEnd)+';return normalizeArguments')(new Set())
  assert.deepEqual(normalize('quitGroup',['synthetic-new-group']),['synthetic-new-group'])
  assert.deepEqual(normalize('quitGroup',[{groupID:'synthetic-new-group'}]),['synthetic-new-group'])
  console.log('PASS actual native bridge preserves both its existing object input and the shared scalar input')
  console.log('Group quit SDK contract: 3 offline groups passed; no accounts, membership changes or network.')
} catch(error){exitCode=1;console.error(error)}
process.exit(exitCode)
