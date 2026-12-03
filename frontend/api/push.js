import { post } from './request.js'

export function bindPushClient(data) {
  return post('/front/api/push/bind', data, { silent: true, ignoreAuthExpired: true })
}

export function unbindPushClient(data) {
  return post('/front/api/push/unbind', data, { silent: true, ignoreAuthExpired: true })
}

export function updatePushPresence(data) {
  return post('/front/api/push/presence', data, { silent: true, ignoreAuthExpired: true, timeout: 5000 })
}
