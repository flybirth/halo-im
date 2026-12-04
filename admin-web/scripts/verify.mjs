import fs from 'node:fs'
import path from 'node:path'

const root = path.resolve(import.meta.dirname, '..')
const app = fs.readFileSync(path.join(root, 'src/App.vue'), 'utf8')
const required = [
  '/admin/api/login', '/admin/api/user/ban', '/admin/api/group/dissolve',
  '/admin/api/invite/list', '/admin/api/client/releases', '/admin/api/discover/settings',
  '/admin/api/system/login_logs', '/admin/api/operations/health',
  '/admin/api/role/create', '/admin/api/role/update',
  '/admin/api/live/active', '/admin/api/live/sessions',
  '/admin/api/project/list',
  '/admin/api/system/notices',
]
if (!app.includes('allow_video_call') || !app.includes('allow_meeting') || !app.includes('allow_live')) {
  throw new Error('Missing project feature authorization switches')
}
for (const endpoint of required) {
  if (!app.includes(endpoint)) throw new Error(`Missing admin contract: ${endpoint}`)
}
for (const forbidden of ['在线客服', '系统公告']) {
  if (app.includes(forbidden)) throw new Error(`Retired surface returned: ${forbidden}`)
}
for (const contract of ['role_ids:[roleId]', '系统保护角色', "modal.type==='role'"]) {
  if (!app.includes(contract)) throw new Error(`Missing role management contract: ${contract}`)
}
console.log(`Admin console contract verified (${required.length} endpoints).`)
