<?php

namespace app\service;

use OpenImSdk\Api\Auth;
use OpenImSdk\Api\Group;
use OpenImSdk\Api\Message;
use OpenImSdk\Api\User;
use OpenImSdk\Api\Friend;
use OpenImSdk\Api\Conversation;
use OpenImSdk\Core\Config as SdkConfig;
use OpenImSdk\Core\Utils as SdkUtils;
use OpenImSdk\Core\Url as SdkUrl;
use think\facade\Cache;
use think\facade\Log;

class OpenImService
{
    private static $initialized = false;

    public static function init()
    {
        if (self::$initialized) return;

        $apiUrl = env('openim.api_url', 'http://openim-server:10002');
        $secret = env('openim.secret', 'CHANGE_ME_OPENIM_SECRET');

        SdkConfig::setConfig([
            'host' => $apiUrl,
            'secret' => $secret,
            'connect_timeout' => max(0.5, (float)env('openim.connect_timeout', 2.0)),
            'timeout' => max(1.0, (float)env('openim.timeout', 6.0)),
        ]);

        self::$initialized = true;
    }

    private static function adminToken(): string
    {
        $token = SdkUtils::getAdminToken();
        if (!$token) {
            throw new \Exception('Failed to get admin token');
        }
        return $token;
    }

    public static function listGroupsForAdmin(int $page, int $limit): array
    {
        self::init();
        $response = SdkUtils::send('/group/get_groups', [
            'pagination' => ['pageNumber' => $page, 'showNumber' => $limit],
        ], '查询 OpenIM 群列表失败', self::adminToken());
        if (($response['errCode'] ?? null) !== 0) throw new \RuntimeException('查询 OpenIM 群列表失败');
        return $response['data'] ?? [];
    }

    private static function actingUserToken(string $userId): string
    {
        // Share the business-login per-user/platform cache. The SDK's
        // independent file cache can mint a second platform-5 token and
        // invalidate an already connected browser session.
        $token = self::getUserToken($userId, 5);
        if (!$token) {
            throw new \Exception("Failed to get acting user token: {$userId}");
        }
        return $token;
    }

    private static function checkResult(array $result, string $action): void
    {
        if (!isset($result['errCode']) || $result['errCode'] !== 0) {
            throw new \Exception("{$action} failed: " . json_encode($result));
        }
    }

    public static function registerUser($userId, $nickname, $faceURL = '')
    {
        self::init();
        $result = (new User())->userRegister($userId, $nickname, $faceURL);
        self::checkResult($result, 'registerUser');
        return $result;
    }

    public static function ensureUserRegistered(string $userId, string $nickname, string $faceURL = ''): void
    {
        if (self::userExists($userId)) {
            return;
        }

        try {
            self::registerUser($userId, $nickname, $faceURL);
        } catch (\Throwable $e) {
            // A timeout or a concurrent retry can report failure after OpenIM
            // has already committed the identity. Confirm the public state
            // before deciding that registration actually failed.
            if (self::userExists($userId)) {
                return;
            }
            throw $e;
        }
    }

    public static function importFriend($ownerUserID, $friendUserIDs){
        self::init();
        $token = self::adminToken();
        $result = (new Friend())->importFriend($token, $ownerUserID, $friendUserIDs);
        self::checkResult($result, 'importFriend');
        return $result;
    }

    public static function ensureFriends(string $left, string $right): void
    {
        if ($left === '' || $right === '' || $left === $right) return;
        try {
            self::importFriend($left, [$right]);
        } catch (\Throwable) {
        }
        try {
            self::importFriend($right, [$left]);
        } catch (\Throwable) {
        }
    }

    public static function deleteFriend(string $ownerUserID, string $friendUserID): array
    {
        self::init();
        $token = self::adminToken();
        $result = (new Friend())->deleteFriend($token, $ownerUserID, $friendUserID);
        self::checkResult($result, 'deleteFriend');
        return $result;
    }

    public static function createGroup($groupId, $groupName, $ownerUserId, $memberUserIds = [])
    {
        self::init();
        // Preserve the actual creator in OpenIM's operator notifications,
        // using the same cached token supplied by business login.
        $token = self::actingUserToken($ownerUserId);
        $group = new Group();
        $result = $group->createGroup($token, $ownerUserId, $memberUserIds, [], $groupName, $groupId);
        self::checkResult($result, 'createGroup');
        return $result;
    }

    public static function inviteToGroup($groupId, $userIds, string $actorUserId)
    {
        self::init();
        $token = self::actingUserToken($actorUserId);
        $group = new Group();
        $result = $group->inviteUserToGroup($token, $groupId, $actorUserId, $userIds);
        self::checkResult($result, 'inviteToGroup');
        return $result;
    }

    public static function kickFromGroup($groupId, $userIds, string $actorUserId = '')
    {
        self::init();
        $token = $actorUserId !== '' ? self::actingUserToken($actorUserId) : self::adminToken();
        $group = new Group();
        $result = $group->kickGroupMember($token, $groupId, $actorUserId, $userIds);
        self::checkResult($result, 'kickFromGroup');
        return $result;
    }

    public static function getGroupMember(string $groupId, string $userId): ?array
    {
        self::init();
        $token = self::adminToken();
        $result = (new Group())->getGroupMembersInfo($token, $groupId, [$userId]);
        self::checkResult($result, 'getGroupMembersInfo');
        $members = $result['data']['members'] ?? $result['data'] ?? [];
        if (!is_array($members)) {
            return null;
        }
        foreach ($members as $member) {
            if (is_array($member) && (string)($member['userID'] ?? '') === $userId) {
                return $member;
            }
        }
        return null;
    }

    public static function getGroupInfo(string $groupId): ?array
    {
        self::init();
        $token = self::adminToken();
        $result = (new Group())->getGroupsInfo($token, [$groupId]);
        self::checkResult($result, 'getGroupsInfo');
        $groups = $result['data']['groupInfos'] ?? $result['data'] ?? [];
        if (isset($groups['groupID'])) {
            return $groups;
        }
        return is_array($groups) ? ($groups[0] ?? null) : null;
    }

    public static function getGroupMembers(string $groupId): array
    {
        self::init();
        $token = self::adminToken();
        $members = [];
        $offset = 0;
        $pageSize = 500;
        do {
            $result = (new Group())->getGroupMemberList($token, $groupId, 0, $offset, $pageSize);
            self::checkResult($result, 'getGroupMemberList');
            $page = $result['data']['members'] ?? $result['data'] ?? [];
            if (!is_array($page)) {
                break;
            }
            $previousCount = count($members);
            foreach ($page as $member) {
                $members[$member['userID']] = $member;
            }
            if ($page && count($members) === $previousCount) {
                throw new \RuntimeException('OpenIM returned a repeated group member page');
            }
            $offset += count($page);
            $total = $result['data']['total'] ?? null;
        } while (count($page) === $pageSize && (!is_numeric($total) || $offset < (int)$total));
        return array_values($members);
    }

    public static function dismissGroup($groupId)
    {
        self::init();
        $token = self::adminToken();
        $group = new Group();
        $result = $group->dismissGroup($token, $groupId);
        self::checkResult($result, 'dismissGroup');
        return $result;
    }

    public static function muteGroup($groupId)
    {
        self::init();
        $token = self::adminToken();
        $group = new Group();
        $result = $group->muteGroup($token, $groupId);
        self::checkResult($result, 'muteGroup');
        return $result;
    }

    public static function setGroupInfo($groupId, $info = [])
    {
        self::init();
        $token = self::adminToken();
        $data = ['groupID' => $groupId];
        foreach ([
            'groupName',
            'faceURL',
            'introduction',
            'notification',
            'ex',
            'needVerification',
            'lookMemberInfo',
            'applyMemberFriend',
        ] as $field) {
            if (array_key_exists($field, $info)) {
                $data[$field] = $info[$field];
            }
        }
        $result = SdkUtils::send(SdkUrl::$setGroupInfoEx, $data, 'setGroupInfo failed', $token);
        self::checkResult($result, 'setGroupInfo');
        return $result;
    }

    /**
     * 鑾峰彇鐢ㄦ埛 IM Token锛堜緵瀹㈡埛绔?SDK 鐧诲綍浣跨敤锛?
     */
    public static function getUserToken($userId, $platformId = 2, bool $forceRefresh = false)
    {
        self::init();
        $cacheKey = self::userTokenCacheKey((string)$userId, (int)$platformId);
        if (!$forceRefresh) {
            $cached = trim((string)Cache::get($cacheKey, ''));
            if ($cached !== '') return $cached;
        }
        $auth = new Auth();
        $result = $auth->getUserToken($userId, $platformId);
        if (!isset($result['data']['token'])) {
            throw new \Exception('Failed to get user IM token: ' . json_encode($result));
        }
        $token = (string)$result['data']['token'];
        if ($token === '') throw new \Exception('OpenIM returned an empty user token');
        Cache::set($cacheKey, $token, 7 * 24 * 3600);
        return $token;
    }

    public static function clearUserTokenCache(string $userId, ?int $platformId = null): void
    {
        if ($platformId !== null) {
            Cache::delete(self::userTokenCacheKey($userId, $platformId));
        } else {
            foreach ([1, 2, 5, 8, 9] as $supportedPlatformId) {
                Cache::delete(self::userTokenCacheKey($userId, $supportedPlatformId));
            }
        }
        Cache::delete('im_token:' . $userId);
    }

    private static function userTokenCacheKey(string $userId, int $platformId): string
    {
        return 'im_token:' . $userId . ':' . $platformId;
    }

    public static function forceLogoutAllPlatforms(string $userId, ?int $exceptPlatformId = null): void
    {
        self::init();
        $auth = new Auth();
        for ($platformId = 1; $platformId <= 14; $platformId++) {
            if ($exceptPlatformId !== null && $platformId === $exceptPlatformId) {
                continue;
            }
            try {
                $result = $auth->forceLogout($userId, $platformId);
                if (isset($result['errCode']) && (int)$result['errCode'] !== 0) {
                    Log::warning('OpenIM force logout failed', [
                        'user_id' => $userId,
                        'platform_id' => $platformId,
                        'result' => $result,
                    ]);
                }
            } catch (\Throwable $e) {
                Log::warning('OpenIM force logout exception: ' . $e->getMessage(), [
                    'user_id' => $userId,
                    'platform_id' => $platformId,
                ]);
            }
        }
    }

    public static function updatePushToken(string $userId, int $platformId, string $pushToken, int $expireTime = 31536000): array
    {
        self::init();
        $token = self::adminToken();
        $result = SdkUtils::send('/third/fcm_update_token', [
            'account' => $userId,
            'platformID' => $platformId,
            'fcmToken' => $pushToken,
            'expireTime' => $expireTime,
        ], 'update push token failed', $token);
        self::checkResult($result, 'updatePushToken');
        return $result;
    }

    public static function sendMessage($senderId, $recvId, $groupId, $content, $msgType = 1)
    {
        self::init();
        $token = self::adminToken();
        $msg = new Message();
        $sessionType = empty($groupId) ? 1 : 3;
        $contentData = is_array($content) ? $content : ['content' => $content];
        self::logInfo('OpenIM sendMessage request', [
            'sender_id' => $senderId,
            'recv_id' => $recvId ?: '',
            'group_id' => $groupId ?: '',
            'msg_type' => $msgType,
            'session_type' => $sessionType,
            'content' => $contentData,
        ]);
        $result = $msg->sendMsg(
            $token, $senderId, $recvId ?: '', $groupId ?: '',
            '', '', 1, $contentData, $msgType, $sessionType
        );
        self::logInfo('OpenIM sendMessage response', [
            'sender_id' => $senderId,
            'recv_id' => $recvId ?: '',
            'group_id' => $groupId ?: '',
            'msg_type' => $msgType,
            'session_type' => $sessionType,
            'result' => $result,
        ]);
        self::checkResult($result, 'sendMessage');
        return $result;
    }

    public static function deleteConversations($ownerUserID, array $conversationIDs)
    {
        self::init();
        $conversationIDs = array_values(array_filter($conversationIDs));
        if (empty($conversationIDs)) {
            throw new \Exception('conversationIDs cannot be empty');
        }

        $token = self::adminToken();
        $result = (new Conversation())->deleteConversations($token, (string)$ownerUserID, $conversationIDs);
        self::checkResult($result, 'deleteConversations');
        return $result;
    }

    public static function setGroupMemberNickname(string $groupId, string $userId, string $nickname): array
    {
        self::init();
        $token = self::adminToken();
        // OpenIM no longer exposes the legacy set_group_member_nickname
        // route.  The supported v3 endpoint updates the same field through
        // set_group_member_info and accepts a batch-shaped members payload.
        $result = (new Group())->setGroupMemberInfo($token, $groupId, $userId, [
            'nickname' => $nickname,
        ]);
        self::checkResult($result, 'setGroupMemberNickname');
        return $result;
    }

    public static function setGroupMemberRole(string $groupId, string $userId, int $roleLevel): array
    {
        self::init();
        $token = self::adminToken();
        $result = (new Group())->setGroupMemberInfo($token, $groupId, $userId, [
            'roleLevel' => $roleLevel,
        ]);
        self::checkResult($result, 'setGroupMemberRole');
        return $result;
    }

    public static function setFriendRemark(string $ownerUserID, string $friendUserID, string $remark): array
    {
        self::init();
        $token = self::adminToken();
        $result = (new Friend())->setFriendRemark($token, $ownerUserID, $friendUserID, $remark);
        self::checkResult($result, 'setFriendRemark');
        return $result;
    }

    public static function transferGroupOwner(string $groupId, string $oldOwnerUserId, string $newOwnerUserId): array
    {
        self::init();
        $token = self::adminToken();
        $result = (new Group())->transferGroupOwner(
            $token,
            $groupId,
            $oldOwnerUserId,
            $newOwnerUserId
        );
        self::checkResult($result, 'transferGroupOwner');
        return $result;
    }

    public static function cancelMuteGroup($groupId)
    {
        self::init();
        $token = self::adminToken();
        $result = (new Group())->cancelMuteGroup($token, $groupId);
        self::checkResult($result, 'cancelMuteGroup');
        return $result;
    }

    public static function muteGroupMember($groupId, $userId, int $mutedSeconds)
    {
        self::init();
        $token = self::adminToken();
        $result = (new Group())->muteGroupMember($token, $groupId, $userId, $mutedSeconds);
        self::checkResult($result, 'muteGroupMember');
        return $result;
    }

    public static function cancelMuteGroupMember($groupId, $userId)
    {
        self::init();
        $token = self::adminToken();
        $result = (new Group())->cancelMuteGroupMember($token, $groupId, $userId);
        self::checkResult($result, 'cancelMuteGroupMember');
        return $result;
    }

    public static function userExists(string $userId): bool
    {
        self::init();
        $token = self::adminToken();
        $result = SdkUtils::send(
            SdkUrl::$accountCheck,
            ['checkUserIDs' => [$userId]],
            'accountCheck failed',
            $token
        );
        self::checkResult($result, 'accountCheck');
        return (int)($result['data']['results'][0]['accountStatus'] ?? 0) === 1;
    }

    public static function updateUserInfo(string $userId, array $data): array
    {
        self::init();
        $token = self::adminToken();
        $userInfo = array_merge(['userID' => $userId], $data);
        $result = SdkUtils::send(
            SdkUrl::$updateUserInfo,
            ['userInfo' => $userInfo],
            'updateUserInfo failed',
            $token
        );
        self::checkResult($result, 'updateUserInfo');
        return $result;
    }

    private static function logInfo(string $message, array $context = []): void
    {
        if (!empty($context)) {
            $message .= ' ' . json_encode($context, JSON_UNESCAPED_UNICODE | JSON_UNESCAPED_SLASHES);
        }

        Log::info($message);
    }
}
