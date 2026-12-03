import { get, post } from './request.js'

export function initiateCall(data, options = {}) {
  return post('/front/api/call/initiate', data, options)
}

export function respondCall(data) {
  return post('/front/api/call/respond', data)
}

export function getCallToken(roomName, options = {}) {
  return post('/front/api/call/getToken', { roomName }, options)
}

export function fallbackCall(roomName, reason = '', options = {}) {
  return post('/front/api/call/fallback', {
    roomName,
    failedProvider: 'tencent',
    reasonCode: 'tencent-region-unavailable',
    reason,
  }, options)
}

export function endCall(roomName, options = {}) {
  return post('/front/api/call/end', { roomName }, options)
}

export function getCallStatus() {
  return get('/front/api/call/status')
}

export function getCallRecords(params = {}) {
  return get('/front/api/call/records', params)
}

export function sendCallSignal(data, options = {}) {
  return post('/front/api/call/signal', data, options)
}
