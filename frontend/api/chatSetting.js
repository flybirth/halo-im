import { post } from './request.js'

export function setPinned(data) {
  return post('/front/api/chat/set_pinned', data)
}

export function setMute(data) {
  return post('/front/api/chat/set_mute', data)
}

export function setBackground(data) {
  return post('/front/api/chat/set_background', data)
}

export function clearHistory(data) {
  return post('/front/api/chat/clear_history', data)
}
