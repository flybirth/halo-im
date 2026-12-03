import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'

const service = readFileSync(new URL('../../backend/app/service/GroupService.php', import.meta.url), 'utf8')
const openIm = readFileSync(new URL('../../backend/app/service/OpenImService.php', import.meta.url), 'utf8')
const manage = readFileSync(new URL('../pages/conversation/groupManage/index.vue', import.meta.url), 'utf8')
const block = service.match(/public static function setAllMute[\s\S]*?(?=\n\s*private static function requireManager)/)?.[0] || ''

assert.ok(block, 'whole-group mute service must exist')
assert.match(openIm, /function getGroupInfo[\s\S]*?getGroupsInfo/, 'business services must be able to inspect authoritative OpenIM group status')
assert.match(block, /\$targetStatus = \$isMuted \? 3 : 0/, 'whole-group mute must map to the authoritative OpenIM statuses')
assert.match(block, /\$remote = OpenImService::getGroupInfo[\s\S]*?\$remote\['status'\]/, 'legacy groups must reconcile from their remote status before mutation')
assert.match(block, /catch \(\\Throwable \$operationError\)[\s\S]*?\$confirmed = OpenImService::getGroupInfo/, 'ambiguous remote failures must be confirmed against final state')
assert.match(block, /\$remoteChanged[\s\S]*?if \(\$remoteChanged\)/, 'database rollback must not invert an already-reconciled legacy remote state')
assert.match(service, /reconcileRemoteAuthority[\s\S]*?OpenImService::getGroupMember/, 'manager checks must reconcile delayed owner transfers from OpenIM')
assert.match(manage, /error\?\.message \|\| '全员禁言设置失败'/, 'mute failures must expose the actionable backend reason')

console.log('Group mute reconciliation tests: PASS')
