import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'

// Import the actual dependency-free product source, not a copied implementation.
const source = readFileSync(new URL('../utils/callMediaError.js', import.meta.url), 'utf8')
const { classifyCallMediaError: kind, callMediaErrorMessage: message } = await import(`data:text/javascript;base64,${Buffer.from(source).toString('base64')}`)
let passed = 0
function test(name, run) { run(); passed++; console.log(`PASS ${name}`) }
const camera = { device: 'camera', stage: 'capture' }

test('actual installed TRTC device codes agree with the adapter mapping', () => {
  const sdk = readFileSync(new URL('../node_modules/trtc-sdk-v5/trtc.esm.js', import.meta.url), 'utf8')
  for (const [symbol, code, expected] of [
    ['DEVICE_NOT_FOUND_ERROR', 5301, 'device-not-found'], ['DEVICE_NOT_ALLOWED_ERROR', 5302, 'permission'],
    ['DEVICE_NOT_READABLE_ERROR', 5303, 'device-unavailable'], ['DEVICE_OVERCONSTRAINED_ERROR', 5304, 'constraints'],
    ['DEVICE_INVALID_STATE_ERROR', 5305, 'invalid-state'], ['DEVICE_SECURITY_ERROR', 5306, 'security'], ['DEVICE_ABORT_ERROR', 5307, 'aborted'],
  ]) { assert.ok(sdk.includes(`${symbol}=${code}`)); assert.equal(kind({ code: 5300, extraCode: code }), expected) }
})
test('TRTC wrapped 5300 retains nested original NotFoundError rather than becoming a network failure', () => {
  const error = { name: 'RtcError', code: 5300, message: 'startLocalVideo failed', originError: new DOMException('Requested device not found', 'NotFoundError') }
  assert.equal(kind(error), 'device-not-found')
  assert.equal(message(error, camera), '未检测到可用的摄像头，请连接设备或重新选择后重试')
})
test('wrapped names, cause, originError and serialized SDK extraCode are recognized', () => {
  for (const error of [
    { code: 5300, cause: { originalError: { name: 'NotAllowedError' } } },
    { message: 'RtcError(code: 5300): NotAllowedError: Permission denied' },
    { errMsg: 'startLocalAudio failed; code: 5300, extraCode: 5302' },
    { data: { error: { extraCode: '5302', message: 'device request failed' } } },
    '{"code":5300,"extraCode":5302}',
  ]) assert.equal(kind(error), 'permission')
})
test('bare device error is not falsely classified as permission denial or connection failure', () => {
  assert.equal(kind({ code: 5300 }), 'device')
  assert.equal(message({ code: 5300 }, camera), '摄像头启动失败，请检查设备连接和权限后重试')
  assert.equal(kind({ name: 'TypeError', message: 'getUserMedia failed' }), 'unknown')
})
test('device-not-found aliases and known native wording map to Chinese without original details', () => {
  for (const error of [{ name: 'DevicesNotFoundError' }, 'Requested device not found', 'No available microphone', '未检测到麦克风']) {
    assert.equal(kind(error), 'device-not-found')
    assert.match(message(error, { device: 'microphone' }), /^未检测到可用的麦克风/)
  }
})
test('permission denial covers browser and system permissions, not an automatic retry', () => {
  for (const error of [{ name: 'PermissionDeniedError' }, { name: 'NotAllowedError' }, { message: 'Permission denied by system' }]) {
    assert.equal(message(error, { device: 'both' }), '麦克风或摄像头权限未开启，请在浏览器及系统设置中允许后重试')
  }
})
test('unreadable devices are described as possibly occupied, not definitely occupied', () => {
  for (const error of [{ name: 'NotReadableError' }, { name: 'TrackStartError' }, 'Could not start video source', { code: 5300, extraCode: 5308 }]) {
    assert.equal(kind(error), 'device-unavailable')
    assert.match(message(error, camera), /可能被其他应用占用/)
  }
})
test('overconstrained input tells the user to change device or capture settings', () => {
  for (const name of ['OverconstrainedError', 'ConstraintNotSatisfiedError']) {
    assert.equal(kind({ name, constraint: 'width' }), 'constraints')
    assert.match(message({ name }, camera), /不支持当前采集设置/)
  }
})
test('security and unsupported environments are distinct from connectivity', () => {
  assert.equal(kind({ name: 'SecurityError' }), 'security')
  assert.match(message({ message: 'secure context required' }, camera), /安全连接/)
  assert.equal(kind({ code: 5200 }), 'unsupported')
  assert.match(message({ name: 'NotSupportedError' }, camera), /不支持此通话功能/)
})
test('abort and invalid lifecycle state do not falsely blame the network', () => {
  assert.equal(message({ name: 'AbortError' }, camera), '摄像头启动已中断，请重试')
  assert.equal(message({ code: 5998 }, { stage: 'connect' }), '通话连接已中断，请重新进入通话')
  assert.equal(message({ name: 'InvalidStateError' }), '通话页面状态已变化，请返回通话页面后重试')
})
test('connection, timeout, service failure and unknown errors have separate feedback', () => {
  for (const error of [{ name: 'NetworkError' }, 'WebSocket connection closed', 'ICE connection failed', 'Failed to connect to signaling']) assert.equal(kind(error), 'connection')
  assert.equal(message(new Error('WebSocket failed'), { stage: 'connect' }), '暂时无法连接通话服务，请检查网络后重试')
  assert.equal(message({ name: 'TimeoutError' }, { stage: 'connect' }), '通话连接超时，请检查网络后重试')
  assert.equal(message({ name: 'TimeoutError' }, camera), '摄像头启动超时，请检查设备后重试')
  assert.equal(message({ code: 5400 }, { stage: 'connect' }), '通话服务暂时不可用，请稍后重试')
  assert.equal(message(new Error('unexpected internal exception'), { stage: 'connect' }), '暂时无法接通，请稍后重试')
})
test('playback permission denial requests a user gesture rather than microphone access', () => {
  assert.equal(message({ name: 'NotAllowedError' }, { stage: 'playback' }), '浏览器已阻止自动播放，请点击恢复声音')
  assert.match(message({ name: 'NotSupportedError' }, { stage: 'playback' }), /无法播放通话音频/)
  assert.match(message({ name: 'NotFoundError' }, { stage: 'playback' }), /扬声器或耳机/)
  assert.equal(message({ name: 'AbortError' }, { stage: 'playback' }), '通话声音播放已中断，请点击恢复声音')
})
test('unknown strings, English diagnostics, URL credentials and arbitrary Chinese server text never appear in user feedback', () => {
  for (const error of [new Error('secret-token https://example.invalid/?userSig=SECRET'), '内部私有配置错误: confidential', { code: 9001, message: 'raw provider stack private-id' }]) {
    const result = message(error, camera)
    assert.equal(result, '摄像头启动失败，请检查设备后重试')
    assert.doesNotMatch(result, /secret|userSig|https|9001|confidential|private|stack/i)
  }
})
test('malformed primitives, cycles, throwing getters and unbounded wrappers cannot crash the error path', () => {
  const cyclic = { code: 5300 }; cyclic.cause = cyclic
  const throwing = new Proxy({}, { get() { throw new Error('private getter') } })
  let deep = { name: 'NotFoundError' }; for (let i = 0; i < 100; i++) deep = { cause: deep }
  for (const error of [null, undefined, 0, 5300, Symbol('private'), [], cyclic, throwing, deep]) assert.equal(typeof message(error), 'string')
  assert.equal(kind(deep), 'unknown')
})
test('original frozen error, nested cause and stack remain unchanged for diagnostic logging', () => {
  const cause = Object.freeze({ name: 'NotFoundError', message: 'raw vendor error', stack: 'original-stack' })
  const error = Object.freeze({ code: 5300, originError: cause, stack: 'wrapper-stack' })
  assert.equal(kind(error), 'device-not-found'); message(error, camera)
  assert.equal(error.originError, cause); assert.equal(error.stack, 'wrapper-stack'); assert.equal(cause.stack, 'original-stack'); assert.equal(cause.message, 'raw vendor error')
})
test('invalid options and inherited property names cannot inject output or crash formatting', () => {
  for (const options of [null, undefined, 'raw-option', { stage: 'secret', device: 'secret' }, { device: '__proto__' }, { device: 'constructor' }, { device: { toString() { throw new Error('untrusted option') } } }]) {
    assert.equal(message(null, options), '麦克风或摄像头启动失败，请检查设备后重试')
  }
})
test('specific wrapped device errors outrank generic network wording and SDK handlers are never executed', () => {
  let invoked = false
  const error = { code: 5300, message: 'network failed during setup', originError: { name: 'NotReadableError' }, handler() { invoked = true } }
  assert.equal(kind(error), 'device-unavailable'); message(error, camera); assert.equal(invoked, false)
})

console.log(`Call media error normalization: ${passed} behavioral groups passed (actual helper source; no devices, SDK connections or network).`)
