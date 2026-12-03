import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import vm from 'node:vm'

const read = path => readFileSync(new URL(path, import.meta.url), 'utf8')
const bridge = read('../services/native-trtc.js')
const body = bridge.match(/export function setNativeMeetingTiming\([^]*?\n\}/)?.[0]
assert.ok(body)
const android = read('../uni_modules/Linkx-TRTC/utssdk/app-android/index.uts')
const ios = read('../uni_modules/Linkx-TRTC/utssdk/app-ios/index.uts')
assert.match(android, /setNativeMeetingTiming\(elapsed: string, remaining: string\) \{ nativeTRTCSession\.setNativeMeetingTiming\(elapsed, remaining\)/)
assert.match(ios, /setNativeMeetingTiming\(/)
assert.match(read('../uni_modules/Linkx-TRTC/utssdk/app-android/session.uts'), /setNativeMeetingTiming\(elapsed: string, remaining: string\)/)
assert.match(bridge, /export function getNativeTRTCEngine\(\) \{\s*if \(!isNativeAppRuntime\(\)\) return null/, 'H5 must never receive a native engine')

function invoke(platform, engine) {
  let engineReads = 0
  const context = vm.createContext({
    isIOSAppRuntime: () => platform === 'ios',
    getNativeTRTCEngine: () => { engineReads++; return platform === 'h5' ? null : engine },
  })
  vm.runInContext(body.replace('export ', ''), context)
  const result = vm.runInContext("setNativeMeetingTiming('01:23', '04:59')", context)
  return { result, engineReads }
}

// Reproduce the native bridge: absent methods still look callable to typeof.
const missingNativeMethod = new Proxy({}, { get: () => () => {
  throw new Error('method not found:[setNativeMeetingTimingByJs-setNativeMeetingTimingByJs]')
} })
assert.deepEqual(invoke('h5', missingNativeMethod), { result: false, engineReads: 1 })
for (const platform of ['android', 'ios']) {
  let received
  assert.equal(invoke(platform, { setNativeMeetingTiming: (...args) => { received = args } }).result, true)
  assert.deepEqual(received, ['01:23', '04:59'])
  assert.equal(invoke(platform, null).result, false)
  assert.equal(invoke(platform, {}).result, false)
}
console.log('Native meeting timing platform regression: PASS')
