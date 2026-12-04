import { post } from './request.js'

export function login(data) {
  return post('/front/api/login', data)
}

export function registerByEmail(data) {
  return post('/front/api/register/email', data)
}

export function sendRegistrationCode(email) {
  return post('/front/api/register/send_code', { email })
}

export function logout() {
  return post('/front/api/logout')
}

export function sendResetCode(email) {
  return post('/front/api/password/send_code', { email })
}

export function resetPassword(data) {
  return post('/front/api/password/reset', data)
}
