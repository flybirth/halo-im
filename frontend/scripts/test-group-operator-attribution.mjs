import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import path from 'node:path'
import { fileURLToPath } from 'node:url'

const frontendRoot = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..')
const repositoryRoot = path.resolve(frontendRoot, '..')
const openImService = readFileSync(path.join(repositoryRoot, 'backend/app/service/OpenImService.php'), 'utf8')
const groupService = readFileSync(path.join(repositoryRoot, 'backend/app/service/GroupService.php'), 'utf8')

assert.match(openImService, /private static function actingUserToken\(string \$userId\)/, 'group mutations must be attributable to the acting OpenIM user')
assert.match(openImService, /function createGroup\([^)]*\$ownerUserId[\s\S]*?actingUserToken\(\$ownerUserId\)/, 'group creation must use the owner token instead of the system administrator token')
assert.match(openImService, /function inviteToGroup\([^)]*\$actorUserId[\s\S]*?actingUserToken\(\$actorUserId\)/, 'member invitations must use the real inviter token')
assert.match(openImService, /function kickFromGroup\([^)]*\$actorUserId[\s\S]*?\$actorUserId !== ''[\s\S]*?actingUserToken\(\$actorUserId\)/, 'member removal must use the real manager token when initiated in the App')
assert.doesNotMatch(openImService, /(?:inviteToGroup|kickFromGroup)[\s\S]{0,300}'imAdmin'/, 'App group mutations must not hard-code imAdmin as the operator')
assert.match(groupService, /inviteToGroup\(\$groupId, \[\$user\['user_id'\]\], \(string\)\$context\['user'\]\['user_id'\]\)/, 'group service must pass the inviter identity to OpenIM')
assert.match(groupService, /removeMemberRecord\(\$groupId, \$user, \(string\)\$context\['user'\]\['user_id'\]\)/, 'group service must pass the manager identity to OpenIM')

console.log('Group operator attribution contract: PASS')
