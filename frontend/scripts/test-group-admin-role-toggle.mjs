import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'

const source = readFileSync(new URL('../pages/conversation/groupMembers/index.vue', import.meta.url), 'utf8')
const block = source.match(/function confirmSetAdmin\(member\)[\s\S]*?(?=\n\/\/ 长按管理成员)/)?.[0] || ''

assert.ok(block, 'group administrator role handler must exist')
assert.match(block, /role === 100[\s\S]*?不能修改群主角色/, 'the owner role must remain immutable')
assert.match(block, /const isAdmin = role === 60/, 'existing administrators must be recognized as a removable role')
assert.match(block, /const nextAdminValue = isAdmin \? 0 : 1/, 'the same action must support granting and revoking administrator status')
assert.match(block, /is_admin: nextAdminValue/, 'the backend request must receive the selected administrator state')
assert.match(block, /await loadMembers\(\)/, 'successful role changes must refresh the visible member roles')
assert.doesNotMatch(block, /navigateBack/, 'role management must stay open for consecutive changes')

console.log('Group administrator role toggle tests: PASS')
