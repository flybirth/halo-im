import fs from 'node:fs'
import path from 'node:path'

const root = process.cwd()
const read = (file) => fs.readFileSync(path.join(root, file), 'utf8')
const failures = []
const check = (condition, message) => { if (!condition) failures.push(message) }

const members = read('pages/conversation/groupMembers/index.vue')
const manage = read('pages/conversation/groupManage/index.vue')
const chat = read('pages/conversation/chat/index.vue')
const groupSettings = read('pages/conversation/groupSettings/index.vue')
const userCard = read('pages/common/userCard/index.vue')
const createGroup = read('pages/common/createGroup/index.vue')
const groupService = read('../backend/app/service/GroupService.php')
const userController = read('../backend/app/controller/UserController.php')
const openImWebhook = read('../backend/app/service/OpenImWebhookService.php')
const groupSchema = read('../backend/database/openim.sql')
const groupMuteMigration = read('../backend/database/migrations/20260806_group_mute_controls.sql')
const backendCompose = read('../backend/docker-compose.yml')
const productionCompose = read('../deploy/compose.prod.yml')

check(/function roleAllowsMode\s*\(/.test(members), 'group member modes need a centralized role matrix')
const roleAllowsModeSource = members.match(/function roleAllowsMode\s*\([^)]*\)\s*\{[\s\S]*?\n\}/)?.[0]
if (roleAllowsModeSource) {
  const roleAllowsMode = new Function(`${roleAllowsModeSource}; return roleAllowsMode`)()
  const matrix = [
    ['normal', 0, true],
    ['invite', 0, false],
    ['invite', 20, true],
    ['invite', 60, true],
    ['invite', '100', true],
    ['transfer', 60, false],
    ['transfer', '100', true],
    ['setAdmin', 100, true],
    ['setAdmin', 20, false],
    ['unknown', 100, false],
  ]
  for (const [mode, role, expected] of matrix) {
    check(roleAllowsMode(mode, role) === expected, `role matrix mismatch for ${mode}/${role}`)
  }
}
const addMemberBlock = groupService.match(/public static function addMember[\s\S]*?(?=\n\s*public static function removeMember)/)?.[0] || ''
check(/memberContext\(\$groupId, \$actorId\)/.test(addMemberBlock), 'backend group invitation must authorize any current group member')
check(!/requireManager\(\$groupId, \$actorId\)/.test(addMemberBlock), 'backend group invitation must not be limited to managers')
check(/function requireModePermission\s*\(/.test(members), 'protected member actions need a fail-closed permission guard')
const retryBlock = members.match(/async function retryLoadMembers\s*\([^)]*\)\s*\{[\s\S]*?(?=\nfunction onMemberClick)/)?.[0] || ''
check(/getCurrentMemberInGroup/.test(retryBlock) && /requireModePermission/.test(retryBlock), 'protected-mode retry must refresh and re-check the current role')
check(/watch\s*\([\s\S]{0,300}currentMemberInGroup[\s\S]{0,500}requireModePermission/.test(members), 'dynamic role changes must revoke an already-open protected mode')
for (const action of ['searchUserApi', 'confirmInvite', 'confirmTransfer', 'confirmSetAdmin']) {
  const block = members.match(new RegExp(`(?:async\\s+)?function\\s+${action}\\s*\\([^)]*\\)\\s*\\{[\\s\\S]*?(?=\\n(?:async\\s+)?function\\s+|\\n<\\/script>)`))?.[0] || ''
  check(/requireModePermission/.test(block), `${action} must re-check authorization at execution time`)
}
check(/title:\s*['"]移出群聊['"][\s\S]{0,500}confirmText:\s*['"]移出['"][\s\S]{0,900}groupApi\.removeMember/.test(members), 'removing a member must require an explicit destructive confirmation before the API call')
check(/Number\(member\?\.roleLevel/.test(members), 'target member roles must be normalized before comparison')
const friendAddBlock = groupService.match(/public static function setMemberFriendAdd[\s\S]*?(?=\n\s*public static function setAdmin)/)?.[0] || ''
check(!/applyMemberFriend|setGroupInfo/.test(friendAddBlock), 'group discovery restriction must not delegate exact friend-application permission to OpenIM')
check(/group_id[\s\S]*?can_add_from_group/.test(userController), 'group-origin profile capability must be verified server-side')
check(!/sharedGroup[\s\S]*?9002/.test(openImWebhook), 'friend application callback must not infer the UI source from shared-group membership')
check(/`is_all_muted`\s+tinyint\(1\)/.test(groupSchema), 'fresh business databases must include the whole-group mute state')
check(/COLUMN_NAME = 'is_all_muted'[\s\S]*?ADD COLUMN `is_all_muted`/.test(groupMuteMigration), 'existing business databases need an idempotent whole-group mute migration')
for (const [name, compose] of [['backend', backendCompose], ['production', productionCompose]]) {
  check(/20260806_group_mute_controls\.sql/.test(compose), `${name} database initialization must include whole-group mute controls`)
}
check(/function goUserCard\(userID\)[\s\S]*?isGroup\.value[\s\S]*?source=group[\s\S]*?group_id=/.test(chat), 'group-message avatar profiles must preserve their verified group source')
check(/function goMemberCard\(member\)[\s\S]*?source=group[\s\S]*?group_id=/.test(groupSettings), 'group-settings member profiles must preserve their verified group source')
const settingsMemberCardBlock = groupSettings.match(/function goMemberCard\(member\)[\s\S]*?(?=\nfunction goGroupManage)/)?.[0] || ''
check(!/applyMemberFriend|群内已禁止互加好友/.test(settingsMemberCardBlock), 'group settings must allow profile viewing while the user card enforces the add-friend restriction')

check(/const roleStatus\s*=\s*ref\(['"]loading['"]\)/.test(manage), 'group management needs explicit role loading/error/ready state')
check(/resolveGroupManageRoleState/.test(manage), 'group management must recover from transient role refresh states')
check(/onShow\(async[\s\S]*?getCurrentMemberInGroup/.test(manage), 'group management must revalidate the current role when returning from role changes')
check(/v-if="contextError"/.test(manage), 'unauthorized or missing group management context must render a fail-closed state')
check(/v-else-if="canManage"/.test(manage), 'management content must only render for an authorized member')
check(/query\.(?:groupID|group_id)/.test(manage), 'group management must restore context from route groupID')
for (const action of ['toggleMuteAll', 'changeJoinMode', 'toggleMemberFriendAdd', 'onAdminLongPress', 'goTransferOwner', 'goSetAdmin']) {
  const block = manage.match(new RegExp(`(?:async\\s+)?function\\s+${action}\\s*\\([^)]*\\)\\s*\\{[\\s\\S]*?(?=\\n(?:async\\s+)?function\\s+|\\n<\\/script>)`))?.[0] || ''
  check(/requireManagePermission|requireOwnerPermission/.test(block), `${action} must re-check authorization at execution time`)
}
check(/v-if="canManage && adminList\.length > 0"/.test(manage), 'administrator list must not render to ordinary members')

check(/const relationshipStatus\s*=\s*ref\(['"]loading['"]\)/.test(userCard), 'user card needs explicit relationship loading/error state')
check(/const canAddFriend\s*=\s*computed/.test(userCard), 'add-friend visibility must use a fail-closed relationship matrix')
check(/!isBlocked[\s\S]{0,120}relationshipStatus/.test(userCard), 'blocked users must not expose friend/chat actions')
check(/relationshipStatus\.value\s*=\s*['"]error['"]/.test(userCard), 'relationship lookup failure must fail closed')
check(/relationshipStatus\.value\s*=\s*['"]pending['"]/.test(userCard), 'pending friend applications need an explicit state')
check(/关系状态暂时不可用/.test(userCard), 'relationship errors need visible retry feedback')

check(/catch\s*(?:\([^)]*\))?\s*\{[\s\S]{0,180}showToast\s*\(\s*\{\s*title:\s*[^}]*创建失败/.test(createGroup), 'group creation failure must keep the form and show feedback')

if (failures.length) {
  console.error(`Permission boundary tests: FAIL (${failures.length})`)
  failures.forEach((failure) => console.error(`- ${failure}`))
  process.exit(1)
}
console.log('Permission boundary tests: PASS')
