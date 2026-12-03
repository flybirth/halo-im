import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import path from 'node:path'
import { fileURLToPath } from 'node:url'

const frontendRoot = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..')
const repoRoot = path.resolve(frontendRoot, '..')
const readFrontend = (file) => readFileSync(path.join(frontendRoot, file), 'utf8')
const readRepo = (file) => readFileSync(path.join(repoRoot, file), 'utf8')

const pages = readFrontend('pages.json')
const sdk = readFrontend('composables/useIMSDK.js')
const userCard = readFrontend('pages/common/userCard/index.vue')
const chat = readFrontend('pages/conversation/chat/index.vue')
const favorites = readFrontend('pages/profile/favorites/index.vue')
const groupSettings = readFrontend('pages/conversation/groupSettings/index.vue')
const groupQr = readFrontend('pages/conversation/groupQr/index.vue')
const addContact = readFrontend('pages/contact/addContact/index.vue')
const routes = readRepo('backend/route/app.php')
const userController = readRepo('backend/app/controller/UserController.php')
const friendSdk = readRepo('backend/OpenImSdk/src/Api/Friend.php')
const groupService = readRepo('backend/app/service/GroupService.php')

for (const page of ['pages/conversation/search/index', 'pages/conversation/groupQr/index', 'pages/profile/favorites/index']) {
  assert.match(pages, new RegExp(page.replaceAll('/', '\\/')), `${page} must be registered`)
}

assert.match(userCard, /updateFriendRemark\(targetUserID\.value, remark\)/, 'friend remarks must use the cross-platform backend path')
assert.match(userCard, /await updateFriendRemark\(targetUserID\.value, remark\)[\s\S]*?await contactStore\.getFriendList\(\)[\s\S]*?updateFriendInfo/, 'friend remark success must reconcile the OpenIM friend list before updating local presentation')
assert.match(routes, /front\/api\/user\/friend_remark/, 'friend remark API must be authenticated')
assert.match(friendSdk, /setFriendRemark[\s\S]*?\['ownerUserID'\s*=>\s*\$ownerUserID,\s*'friendUserID'\s*=>\s*\$friendUserID,\s*'remark'\s*=>\s*\$remark\]/, 'friend remark requests must use the current OpenIM owner/friend field contract')
assert.ok(
  userController.indexOf('OpenImService::setFriendRemark') < userController.indexOf("Db::table('user_friends')->where('id', $friendship['id'])->update"),
  'friend remarks must update OpenIM before the local mirror',
)

assert.match(sdk, /export async function searchLocalMessages[\s\S]*?fallbackSearchLocalMessages/, 'message search must include a local-history fallback')
assert.match(chat, /linkx:locate-message/, 'chat must locate messages opened from search or favorites')

assert.match(chat, /items\.push\('引用', '转发', '收藏'\)/, 'chat long-press menu must expose favorites')
assert.match(favorites, /getFavoriteList[\s\S]*?deleteFavorite[\s\S]*?openOriginal/, 'favorites page must list, delete, and open original messages')

assert.match(groupSettings, /editMyGroupNickname[\s\S]*?setGroupNickname/, 'group members must be able to edit their nickname')
assert.ok(
  groupService.indexOf('OpenImService::setGroupMemberNickname') < groupService.indexOf("->update(['nickname' =>"),
  'group nicknames must update OpenIM before the local mirror',
)
assert.match(groupService, /getInviteCode[\s\S]*?memberContext/, 'every current group member must be allowed to read the invite code')

assert.doesNotMatch(groupQr, /qrcode-generator|createCanvasContext|canvasToTempFilePath|保存二维码/, 'group invitation must not expose unused QR generation or saving')
assert.match(groupQr, /class="invite-code-panel"[^>]*@click="copyInviteCode"[\s\S]*?function copyInviteCode\(\)[\s\S]*?uni\.setClipboardData\([\s\S]*?inviteCode\.value/, 'group invite code must copy when tapped')
assert.doesNotMatch(groupQr, /copyInviteLink|复制邀请链接|邀请链接已复制/, 'group invitation must not expose invite link copying')
assert.match(groupSettings, /群邀请[\s\S]*?goGroupInvite/, 'group settings must expose the invitation entry without QR wording')
assert.doesNotMatch(addContact, /uni\.scanCode|scanGroupCode|扫描群二维码/, 'add-contact must not expose QR scanning')
assert.match(addContact, /normalizeInviteCode[\s\S]*?resolveGroupInviteCode/, 'group invite links and manual codes must reuse group lookup')

console.log('Social feature contracts: PASS')
