import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'

const validator = readFileSync(new URL('../../backend/OpenImSdk/src/Core/Validator.php', import.meta.url), 'utf8')
const groupSettings = readFileSync(new URL('../pages/conversation/groupSettings/index.vue', import.meta.url), 'utf8')

assert.match(validator, /'notification'\s*=>\s*'max:500'/, 'the backend SDK must accept the product 500-character announcement limit')
assert.match(validator, /mb_strlen\(\(string\)\$value, 'UTF-8'\)/, 'announcement validation must count Unicode characters when mbstring is available')
assert.match(validator, /preg_match_all\('\/\.\/us'/, 'announcement validation must retain a Unicode-safe fallback')
assert.doesNotMatch(validator, /if \(strlen\(\$value\) >/, 'multibyte announcements must not be rejected by their UTF-8 byte count')
assert.match(groupSettings, /maxlength="500"/, 'the announcement editor and backend must share the same limit')
assert.match(groupSettings, /error\?\.message \|\| '群公告设置失败'/, 'announcement failures must expose the actionable backend reason')
assert.match(groupSettings, /isCurrentGroupOwner[\s\S]*?canCurrentUserManageGroup/, 'announcement editing must preserve owner and administrator permission sources')
assert.match(groupSettings, /onShow\(async[\s\S]*?getCurrentGroup[\s\S]*?getCurrentMemberInGroup/, 'group settings must refresh owner and member roles when returning from role changes')

console.log('Group announcement contract tests: PASS')
