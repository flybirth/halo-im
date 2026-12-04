<?php

namespace app\service;

use think\facade\Db;
use think\facade\Log;

class OpenImWebhookService
{
    private const STATUS_PROCESSING = 0;
    private const STATUS_DONE = 1;
    private const STATUS_FAILED = 2;

    public static function beginEvent(string $command, string $operationId, string $payloadHash, string $body): array
    {
        $now = date('Y-m-d H:i:s');
        $exists = Db::table('openim_webhook_events')
            ->where('command', $command)
            ->where('payload_hash', $payloadHash)
            ->find();

        if ($exists) {
            if ((int)$exists['status'] === self::STATUS_DONE) {
                return ['id' => (int)$exists['id'], 'should_process' => false];
            }

            Db::table('openim_webhook_events')
                ->where('id', $exists['id'])
                ->update([
                    'status' => self::STATUS_PROCESSING,
                    'error_msg' => null,
                    'processed_at' => null,
                    'updated_at' => $now,
                ]);

            return ['id' => (int)$exists['id'], 'should_process' => true];
        }

        $id = Db::table('openim_webhook_events')->insertGetId([
            'command' => $command,
            'operation_id' => $operationId,
            'payload_hash' => $payloadHash,
            'payload_json' => $body,
            'status' => self::STATUS_PROCESSING,
            'created_at' => $now,
            'updated_at' => $now,
        ]);

        return ['id' => (int)$id, 'should_process' => true];
    }

    public static function markDone(int $eventId): void
    {
        Db::table('openim_webhook_events')
            ->where('id', $eventId)
            ->update([
                'status' => self::STATUS_DONE,
                'error_msg' => null,
                'processed_at' => date('Y-m-d H:i:s'),
                'updated_at' => date('Y-m-d H:i:s'),
            ]);
    }

    public static function markFailed(int $eventId, string $message): void
    {
        Db::table('openim_webhook_events')
            ->where('id', $eventId)
            ->update([
                'status' => self::STATUS_FAILED,
                'error_msg' => mb_substr($message, 0, 1000),
                'processed_at' => date('Y-m-d H:i:s'),
                'updated_at' => date('Y-m-d H:i:s'),
            ]);
    }

    public static function handle(string $command, array $payload): array
    {
        $response = ['errCode' => 0, 'errMsg' => 'ok'];
        Db::startTrans();
        try {
            switch ($command) {
                case 'callbackBeforeSendSingleMsgCommand':
                case 'callbackBeforeSendGroupMsgCommand':
                    $response = self::handleBeforeSendMessage($payload);
                    break;

                case 'callbackAfterSendSingleMsgCommand':
                case 'callbackAfterSendGroupMsgCommand':
                    self::handleAfterSendMessage($payload);
                    OrdinaryPublication::observe($payload);
                    if ($command === 'callbackAfterSendGroupMsgCommand') MinePublication::observe($payload);
                    break;

                case 'callbackAfterUserOnlineCommand':
                    self::handlePresence($payload, true);
                    break;

                case 'callbackAfterUserOfflineCommand':
                case 'callbackAfterUserKickOffCommand':
                    self::handlePresence($payload, false);
                    break;

                case 'callbackAfterCreateGroupCommand':
                    self::handleAfterCreateGroup($payload);
                    break;

                case 'callbackBeforeMembersJoinGroupCommand':
                    $response = self::handleMembersJoinGroup($payload);
                    break;

                case 'callbackAfterJoinGroupCommand':
                    self::handleAfterJoinGroup($payload);
                    break;

                case 'callbackAfterGroupApplicationResponseCommand':
                    self::handleAfterGroupApplicationResponse($payload);
                    break;

                case 'callbackAfterQuitGroupCommand':
                    self::handleAfterQuitGroup($payload);
                    break;

                case 'callbackAfterKickGroupCommand':
                    self::handleAfterKickGroup($payload);
                    break;

                case 'callbackAfterDisMissGroupCommand':
                case 'callbackAfterDismissGroupCommand':
                    self::handleAfterDismissGroup($payload);
                    break;

                case 'callbackAfterSetGroupInfoCommand':
                    self::handleAfterSetGroupInfo($payload, false);
                    break;

                case 'callbackAfterSetGroupInfoExCommand':
                    self::handleAfterSetGroupInfo($payload, true);
                    break;

                case 'callbackAfterSetGroupMemberInfoCommand':
                    self::handleAfterSetGroupMemberInfo($payload);
                    break;

                case 'callbackAfterTransferGroupOwnerCommand':
                    self::handleAfterTransferGroupOwner($payload);
                    break;

                case 'callbackAfterUpdateUserInfoCommand':
                    self::handleAfterUpdateUserInfo($payload, false);
                    break;

                case 'callbackAfterUpdateUserInfoExCommand':
                    self::handleAfterUpdateUserInfo($payload, true);
                    break;

                case 'callbackAfterImportFriendsCommand':
                    self::handleAfterImportFriends($payload);
                    break;

                case 'callbackAfterAddFriendCommand':
                    self::handleAfterAddFriend($payload);
                    break;

                case 'callbackBeforeAddFriendCommand':
                    $response = self::handleBeforeAddFriend($payload);
                    break;

                case 'callbackAfterAddFriendAgreeCommand':
                    self::handleAfterAddFriendAgree($payload);
                    break;

                case 'callbackAfterDeleteFriendCommand':
                    self::handleAfterDeleteFriend($payload);
                    break;

                case 'callbackAfterSetFriendRemarkCommand':
                    self::handleAfterSetFriendRemark($payload);
                    break;

                case 'callbackBeforeAddBlackCommand':
                    self::handleBeforeAddBlack($payload);
                    break;

                case 'callbackAfterRemoveBlackCommand':
                    self::handleAfterRemoveBlack($payload);
                    break;

                default:
                    Log::info('OpenIM webhook ignored command: ' . $command, ['payload' => $payload]);
                    break;
            }

            Db::commit();
            return $response;
        } catch (\Throwable $e) {
            Db::rollback();
            throw $e;
        }
    }

    private static function handleBeforeSendMessage(array $payload): array
    {
        $senderImUserId = self::stringValue($payload['sendID'] ?? '');
        $sender = null;
        if ($senderImUserId !== '') {
            $sender = Db::table('users')->where('user_id', $senderImUserId)->find();
            if ($sender && (int)$sender['status'] !== 1) {
                return [
                    'actionCode' => 0,
                    'errCode' => 9003,
                    'errMsg' => '账号已被封禁',
                    'nextCode' => 1,
                ];
            }
        }
        if ($sender) {
            $denied = self::denyCrossProjectMessage($sender, $payload);
            if ($denied) {
                return $denied;
            }
        }

        $contentType = (int)($payload['contentType'] ?? 0);
        if (!in_array($contentType, [101, 106, 114, 117, 118], true)) {
            return ['errCode' => 0, 'errMsg' => 'ok'];
        }

        $text = self::messageText((string)($payload['content'] ?? ''));
        if ($text === '') {
            return ['errCode' => 0, 'errMsg' => 'ok'];
        }

        $words = Db::table('sensitive_words')->where('status', 1)->order('id', 'asc')->select()->toArray();
        foreach ($words as $word) {
            if (!self::sensitiveWordMatches($text, $word)) {
                continue;
            }

            $action = (int)$word['action'];
            if ($action === 2) {
                self::recordSystemReport($payload, (string)$word['word']);
                continue;
            }

            self::upsertMessageRecord($payload, 2);
            return [
                'actionCode' => 0,
                'errCode' => 9001,
                'errMsg' => '消息包含敏感内容',
                'nextCode' => 1,
            ];
        }

        return ['errCode' => 0, 'errMsg' => 'ok'];
    }

    private static function handleBeforeAddFriend(array $payload): array
    {
        $fromImUserId = self::stringValue($payload['fromUserID'] ?? '');
        $toImUserId = self::stringValue($payload['toUserID'] ?? '');
        if ($fromImUserId === '' || $toImUserId === '') {
            return ['errCode' => 0, 'errMsg' => 'ok'];
        }

        $fromUser = self::findLocalUser($fromImUserId);
        $toUser = self::findLocalUser($toImUserId);
        if (!$fromUser || !$toUser) {
            return ['errCode' => 0, 'errMsg' => 'ok'];
        }
        if ((int)$fromUser['status'] !== 1 || (int)$toUser['status'] !== 1) {
            return [
                'actionCode' => 0,
                'errCode' => 9003,
                'errMsg' => '账号状态异常，无法添加好友',
                'nextCode' => 1,
            ];
        }
        if (!ProjectScope::sameProject($fromUser, $toUser)) {
            return ProjectScope::deny('不同项目的用户无法添加好友');
        }

        return ['errCode' => 0, 'errMsg' => 'ok'];
    }

    private static function handleAfterSendMessage(array $payload): void
    {
        self::upsertMessageRecord($payload, 1);
    }

    private static function upsertMessageRecord(array $payload, int $status): void
    {
        $clientMsgId = self::stringValue($payload['clientMsgID'] ?? '');
        if ($clientMsgId === '') {
            $clientMsgId = 'webhook_' . hash('sha256', json_encode($payload, JSON_UNESCAPED_UNICODE | JSON_UNESCAPED_SLASHES));
        }
        $sendTime = (int)($payload['sendTime'] ?? $payload['createTime'] ?? 0);
        if ($sendTime > 9999999999) {
            $sendTime = (int)floor($sendTime / 1000);
        }
        $data = [
            'server_msg_id' => self::stringValue($payload['serverMsgID'] ?? ''),
            'sender_im_user_id' => self::stringValue($payload['sendID'] ?? ''),
            'recv_im_user_id' => self::stringValue($payload['recvID'] ?? '') ?: null,
            'group_id' => self::stringValue($payload['groupID'] ?? '') ?: null,
            'session_type' => (int)($payload['sessionType'] ?? (!empty($payload['groupID']) ? 3 : 1)),
            'content_type' => (int)($payload['contentType'] ?? 0),
            'content' => (string)($payload['content'] ?? ''),
            'sender_nickname' => self::stringValue($payload['senderNickname'] ?? ''),
            'sender_face_url' => self::stringValue($payload['faceURL'] ?? $payload['senderFaceURL'] ?? ''),
            'status' => $status,
            'source' => 'openim',
            'send_time' => $sendTime > 0 ? date('Y-m-d H:i:s', $sendTime) : date('Y-m-d H:i:s'),
        ];

        $exists = Db::table('im_message_records')->where('client_msg_id', $clientMsgId)->find();
        if ($exists) {
            Db::table('im_message_records')->where('id', $exists['id'])->update($data);
            return;
        }
        $data['client_msg_id'] = $clientMsgId;
        $data['created_at'] = date('Y-m-d H:i:s');
        Db::table('im_message_records')->insert($data);
    }

    private static function handlePresence(array $payload, bool $online): void
    {
        $userIds = $payload['userIDList'] ?? [$payload['userID'] ?? ''];
        if (!is_array($userIds)) {
            $userIds = [$userIds];
        }
        foreach (array_unique($userIds) as $userId) {
            $userId = self::stringValue($userId);
            if ($userId === '') {
                continue;
            }
            $now = date('Y-m-d H:i:s');
            $data = [
                'is_online' => $online ? 1 : 0,
                'platform_id' => isset($payload['platformID']) ? (int)$payload['platformID'] : null,
                'updated_at' => $now,
            ];
            $data[$online ? 'last_online_at' : 'last_offline_at'] = $now;
            $exists = Db::table('user_presence')->where('user_im_id', $userId)->find();
            if ($exists) {
                Db::table('user_presence')->where('user_im_id', $userId)->update($data);
            } else {
                $data['user_im_id'] = $userId;
                Db::table('user_presence')->insert($data);
            }
        }
    }

    private static function recordSystemReport(array $payload, string $word): void
    {
        $clientMsgId = self::stringValue($payload['clientMsgID'] ?? '');
        $exists = $clientMsgId === '' ? null : Db::table('user_reports')
            ->where('source', 'sensitive_word')
            ->where('target_id', $clientMsgId)
            ->find();
        if ($exists) {
            return;
        }
        Db::table('user_reports')->insert([
            'reporter_user_id' => null,
            'reporter_im_user_id' => self::stringValue($payload['sendID'] ?? ''),
            'target_type' => 'message',
            'target_id' => $clientMsgId !== '' ? $clientMsgId : hash('sha256', json_encode($payload)),
            'reason' => '命中敏感词：' . mb_substr($word, 0, 80),
            'description' => '系统自动记录，消息未拦截',
            'snapshot_json' => json_encode($payload, JSON_UNESCAPED_UNICODE | JSON_UNESCAPED_SLASHES),
            'source' => 'sensitive_word',
            'status' => 0,
            'created_at' => date('Y-m-d H:i:s'),
            'updated_at' => date('Y-m-d H:i:s'),
        ]);
    }

    private static function sensitiveWordMatches(string $text, array $word): bool
    {
        $pattern = trim((string)($word['word'] ?? ''));
        if ($pattern === '') {
            return false;
        }
        if ((int)($word['match_type'] ?? 1) === 2) {
            $regex = '~' . str_replace('~', '\\~', $pattern) . '~iu';
            return @preg_match($regex, $text) === 1;
        }
        return mb_stripos($text, $pattern) !== false;
    }

    private static function messageText(string $content): string
    {
        $decoded = json_decode($content, true);
        if (!is_array($decoded)) {
            return trim($content);
        }
        $values = [];
        $collect = function ($value, $key = '') use (&$collect, &$values): void {
            if (is_array($value)) {
                foreach ($value as $childKey => $child) {
                    $collect($child, (string)$childKey);
                }
                return;
            }
            if (is_string($value) && in_array(strtolower($key), ['content', 'text', 'description'], true)) {
                $values[] = $value;
            }
        };
        $collect($decoded);
        return trim(implode("\n", $values));
    }

    private static function handleAfterUpdateUserInfo(array $payload, bool $isEx): void
    {
        $imUserId = self::stringValue($payload['userID'] ?? '');
        if ($imUserId === '') {
            throw new \Exception('userID is required');
        }

        $updates = ['updated_at' => date('Y-m-d H:i:s')];
        $nickname = $isEx
            ? self::wrappedValue($payload['nickName'] ?? ($payload['nickname'] ?? null))
            : self::stringValue($payload['nickName'] ?? ($payload['nickname'] ?? ''));
        if ($nickname !== null && ($isEx || $nickname !== '')) {
            $updates['nickname'] = $nickname;
        }

        $faceUrl = $isEx
            ? self::wrappedValue($payload['faceURL'] ?? null)
            : self::stringValue($payload['faceURL'] ?? '');
        if ($faceUrl !== null && ($isEx || $faceUrl !== '')) {
            $updates['avatar'] = $faceUrl;
        }

        if (count($updates) > 1) {
            Db::table('users')->where('user_id', $imUserId)->update($updates);
        }
    }

    private static function handleAfterAddFriend(array $payload): void
    {
        $fromImUserId = self::stringValue($payload['fromUserID'] ?? '');
        $toImUserId = self::stringValue($payload['toUserID'] ?? '');
        if ($fromImUserId === '' || $toImUserId === '') {
            throw new \Exception('fromUserID and toUserID are required');
        }

        self::upsertFriendApplication(
            $fromImUserId,
            $toImUserId,
            self::stringValue($payload['reqMsg'] ?? ''),
            '',
            0
        );
    }

    private static function handleAfterAddFriendAgree(array $payload): void
    {
        $fromImUserId = self::stringValue($payload['fromUserID'] ?? '');
        $toImUserId = self::stringValue($payload['toUserID'] ?? ($payload['blackUserID'] ?? ''));
        if ($fromImUserId === '' || $toImUserId === '') {
            throw new \Exception('fromUserID and toUserID are required');
        }

        self::upsertFriendApplication(
            $fromImUserId,
            $toImUserId,
            '',
            self::stringValue($payload['HandleMsg'] ?? $payload['handleMsg'] ?? ''),
            (int)($payload['HandleResult'] ?? $payload['handleResult'] ?? 1)
        );
        self::upsertFriendPair($fromImUserId, $toImUserId, 1);
    }

    private static function handleAfterImportFriends(array $payload): void
    {
        $ownerImUserId = self::stringValue($payload['ownerUserID'] ?? '');
        $friendImUserIds = $payload['friendUserIDs'] ?? [];
        if ($ownerImUserId === '') {
            throw new \Exception('ownerUserID is required');
        }
        if (!is_array($friendImUserIds)) {
            return;
        }

        foreach ($friendImUserIds as $friendImUserId) {
            $friendImUserId = self::stringValue($friendImUserId);
            if ($friendImUserId === '' || $friendImUserId === $ownerImUserId) {
                continue;
            }
            self::upsertFriendPair($ownerImUserId, $friendImUserId, 2);
        }
    }

    private static function handleAfterDeleteFriend(array $payload): void
    {
        $ownerImUserId = self::stringValue($payload['ownerUserID'] ?? '');
        $friendImUserId = self::stringValue($payload['friendUserID'] ?? '');
        if ($ownerImUserId === '' || $friendImUserId === '') {
            throw new \Exception('ownerUserID and friendUserID are required');
        }

        self::deleteFriend($ownerImUserId, $friendImUserId);
    }

    private static function handleAfterSetFriendRemark(array $payload): void
    {
        $ownerImUserId = self::stringValue($payload['ownerUserID'] ?? '');
        $friendImUserId = self::stringValue($payload['friendUserID'] ?? '');
        if ($ownerImUserId === '' || $friendImUserId === '') {
            throw new \Exception('ownerUserID and friendUserID are required');
        }

        Db::table('user_friends')
            ->where('owner_im_user_id', $ownerImUserId)
            ->where('friend_im_user_id', $friendImUserId)
            ->update([
                'remark' => self::stringValue($payload['remark'] ?? ''),
                'updated_at' => date('Y-m-d H:i:s'),
            ]);
    }

    private static function handleBeforeAddBlack(array $payload): void
    {
        $ownerImUserId = self::stringValue($payload['ownerUserID'] ?? '');
        $blackImUserId = self::stringValue($payload['blackUserID'] ?? '');
        if ($ownerImUserId === '' || $blackImUserId === '') {
            throw new \Exception('ownerUserID and blackUserID are required');
        }

        self::upsertBlack($ownerImUserId, $blackImUserId);
    }

    private static function handleAfterRemoveBlack(array $payload): void
    {
        $ownerImUserId = self::stringValue($payload['ownerUserID'] ?? '');
        $blackImUserId = self::stringValue($payload['blackUserID'] ?? '');
        if ($ownerImUserId === '' || $blackImUserId === '') {
            throw new \Exception('ownerUserID and blackUserID are required');
        }

        Db::table('user_blacklist')
            ->where('owner_im_user_id', $ownerImUserId)
            ->where('black_im_user_id', $blackImUserId)
            ->update([
                'status' => 0,
                'deleted_at' => date('Y-m-d H:i:s'),
                'updated_at' => date('Y-m-d H:i:s'),
            ]);
    }

    private static function handleAfterCreateGroup(array $payload): void
    {
        $groupId = self::stringValue($payload['groupID'] ?? '');
        if ($groupId === '') {
            throw new \Exception('groupID is required');
        }

        self::upsertGroup($payload);

        $members = $payload['initMemberList'] ?? [];
        if (is_array($members)) {
            foreach ($members as $member) {
                if (!is_array($member)) {
                    continue;
                }
                $imUserId = self::stringValue($member['userID'] ?? '');
                if ($imUserId === '') {
                    continue;
                }
                if ($imUserId === 'imAdmin' || !self::findLocalUser($imUserId)) {
                    continue;
                }
                self::upsertMember($groupId, $imUserId, self::mapRole((int)($member['roleLevel'] ?? 20)));
            }
        }

        $ownerImUserId = self::stringValue($payload['ownerUserID'] ?? '');
        if ($ownerImUserId !== '' && self::findLocalUser($ownerImUserId)) {
            self::upsertMember($groupId, $ownerImUserId, 1);
        }

        self::refreshMemberCount($groupId);
    }

    private static function handleMembersJoinGroup(array $payload): array
    {
        $groupId = self::stringValue($payload['groupID'] ?? '');
        if ($groupId === '') {
            return ['errCode' => 0, 'errMsg' => 'ok'];
        }

        $group = Db::table('groups')->where('group_id', $groupId)->find();
        $owner = self::findLocalUser(self::stringValue($payload['ownerUserID'] ?? ''));
        $projectAnchor = $group ?: $owner;

        $members = $payload['memberList'] ?? ($payload['membersList'] ?? []);
        if (!is_array($members)) {
            return ['errCode' => 0, 'errMsg' => 'ok'];
        }

        foreach ($members as $member) {
            if (!is_array($member)) {
                continue;
            }
            $imUserId = self::stringValue($member['userID'] ?? '');
            if ($imUserId === '') {
                continue;
            }
            $user = self::findLocalUser($imUserId);
            if (!$user || (int)$user['status'] !== 1) {
                return ProjectScope::deny('无效的群成员');
            }
            if ($projectAnchor && !ProjectScope::sameProject($user, $projectAnchor)) {
                return ProjectScope::deny('不能加入其他项目的群');
            }
        }
        return ['errCode' => 0, 'errMsg' => 'ok'];
    }

    private static function handleAfterJoinGroup(array $payload): void
    {
        $groupId = self::stringValue($payload['groupID'] ?? '');
        $imUserId = self::stringValue($payload['inviterUserID'] ?? '');
        if ($groupId === '' || $imUserId === '') {
            throw new \Exception('groupID and inviterUserID are required');
        }

        self::upsertMember($groupId, $imUserId, 3);
        self::refreshMemberCount($groupId);
    }

    private static function handleAfterGroupApplicationResponse(array $payload): void
    {
        $groupId = self::stringValue($payload['groupID'] ?? '');
        $imUserId = self::stringValue($payload['fromUserID'] ?? '');
        $handleResult = (int)($payload['handleResult'] ?? 0);
        if ($groupId === '' || $imUserId === '' || !in_array($handleResult, [1, -1], true)) {
            throw new \Exception('groupID, fromUserID and valid handleResult are required');
        }

        // Rejection does not change membership. Agreement is projected only
        // after OpenIM has committed its group request transaction.
        if ($handleResult === 1) {
            self::upsertMember($groupId, $imUserId, 3);
            self::refreshMemberCount($groupId);
        }
    }

    private static function handleAfterQuitGroup(array $payload): void
    {
        $groupId = self::stringValue($payload['groupID'] ?? '');
        $imUserId = self::stringValue($payload['userID'] ?? '');
        if ($groupId === '' || $imUserId === '') {
            throw new \Exception('groupID and userID are required');
        }

        self::removeMembers($groupId, [$imUserId]);
    }

    private static function handleAfterKickGroup(array $payload): void
    {
        $groupId = self::stringValue($payload['groupID'] ?? '');
        $imUserIds = $payload['kickedUserIDs'] ?? [];
        if ($groupId === '') {
            throw new \Exception('groupID is required');
        }
        if (!is_array($imUserIds)) {
            $imUserIds = [];
        }

        self::removeMembers($groupId, $imUserIds);
    }

    private static function handleAfterDismissGroup(array $payload): void
    {
        $groupId = self::stringValue($payload['groupID'] ?? '');
        if ($groupId === '') {
            throw new \Exception('groupID is required');
        }

        Db::table('groups')
            ->where('group_id', $groupId)
            ->update([
                'status' => 0,
                'member_count' => 0,
                'updated_at' => date('Y-m-d H:i:s'),
            ]);

        Db::table('group_members')
            ->where('group_id', $groupId)
            ->delete();
        Db::execute('INSERT IGNORE INTO ordinary_packet_dismissed_groups (group_id) VALUES (?)', [$groupId]);
    }

    private static function handleAfterSetGroupInfo(array $payload, bool $isEx): void
    {
        $groupId = self::stringValue($payload['groupID'] ?? '');
        if ($groupId === '') {
            throw new \Exception('groupID is required');
        }

        $updates = ['updated_at' => date('Y-m-d H:i:s')];
        $groupName = $isEx ? self::wrappedValue($payload['groupName'] ?? null) : self::stringValue($payload['groupName'] ?? '');
        if ($groupName !== null && $groupName !== '') {
            $updates['name'] = $groupName;
        }

        $faceUrl = $isEx ? self::wrappedValue($payload['faceURL'] ?? null) : self::stringValue($payload['faceURL'] ?? '');
        if ($faceUrl !== null && $faceUrl !== '') {
            $updates['avatar'] = $faceUrl;
        }

        $notification = $isEx ? self::wrappedValue($payload['notification'] ?? null) : self::stringValue($payload['notification'] ?? '');
        if ($notification !== null && ($isEx || $notification !== '')) {
            $updates['announcement'] = $notification;
            $updates['announcement_time'] = date('Y-m-d H:i:s');
        }

        $needVerification = $isEx
            ? self::wrappedValue($payload['needVerification'] ?? null)
            : ($payload['needVerification'] ?? null);
        if ($needVerification !== null) {
            $openImJoinMode = (int)$needVerification;
            $updates['join_approval'] = $openImJoinMode === 2 ? 0 : ($openImJoinMode === 1 ? 1 : 2);
        }

        if (count($updates) > 1) {
            Db::table('groups')->where('group_id', $groupId)->update($updates);
        }
    }

    private static function handleAfterSetGroupMemberInfo(array $payload): void
    {
        $groupId = self::stringValue($payload['groupID'] ?? '');
        $imUserId = self::stringValue($payload['userID'] ?? '');
        if ($groupId === '' || $imUserId === '') {
            throw new \Exception('groupID and userID are required');
        }

        $user = self::findLocalUser($imUserId);
        if (!$user) {
            throw new \Exception('local user not found: ' . $imUserId);
        }

        $updates = [];
        $role = null;
        $nickname = null;
        if (array_key_exists('nickName', $payload) && $payload['nickName'] !== null) {
            $nickname = self::stringValue($payload['nickName']);
        } elseif (array_key_exists('nickname', $payload) && $payload['nickname'] !== null) {
            // OpenIM versions differ in the casing used by the callback.
            $nickname = self::stringValue($payload['nickname']);
        }
        if (array_key_exists('roleLevel', $payload) && $payload['roleLevel'] !== null) {
            $role = self::mapRole((int)$payload['roleLevel']);
        }
        if (array_key_exists('muteEndTime', $payload) && $payload['muteEndTime']) {
            $updates['mute_until'] = date('Y-m-d H:i:s', (int)$payload['muteEndTime']);
        }

        if ($role !== null || $nickname !== null) {
            self::upsertMember($groupId, $imUserId, $role ?? 3, $nickname);
        }
        if ($updates) {
            Db::table('group_members')
                ->where('group_id', $groupId)
                ->where('user_id', $user['id'])
                ->update($updates);
        }
    }

    private static function handleAfterTransferGroupOwner(array $payload): void
    {
        $groupId = self::stringValue($payload['groupID'] ?? '');
        $oldOwnerImId = self::stringValue($payload['oldOwnerUserID'] ?? '');
        $newOwnerImId = self::stringValue($payload['newOwnerUserID'] ?? '');
        if ($groupId === '' || $newOwnerImId === '') {
            throw new \Exception('groupID and newOwnerUserID are required');
        }

        $newOwner = self::findLocalUser($newOwnerImId);
        if (!$newOwner) {
            throw new \Exception('new owner local user not found: ' . $newOwnerImId);
        }

        Db::table('groups')
            ->where('group_id', $groupId)
            ->update([
                'owner_id' => $newOwner['id'],
                'updated_at' => date('Y-m-d H:i:s'),
            ]);

        self::upsertMember($groupId, $newOwnerImId, 1);

        if ($oldOwnerImId !== '') {
            $oldOwner = self::findLocalUser($oldOwnerImId);
            if ($oldOwner) {
                Db::table('group_members')
                    ->where('group_id', $groupId)
                    ->where('user_id', $oldOwner['id'])
                    ->update(['role' => 3]);
            }
        }
    }

    private static function upsertFriendApplication(
        string $fromImUserId,
        string $toImUserId,
        string $reqMsg,
        string $handleMsg,
        int $handleResult
    ): void {
        $fromUser = self::findLocalUser($fromImUserId);
        $toUser = self::findLocalUser($toImUserId);
        $now = date('Y-m-d H:i:s');
        $data = [
            'from_user_id' => $fromUser['id'] ?? null,
            'to_user_id' => $toUser['id'] ?? null,
            'req_msg' => $reqMsg,
            'handle_msg' => $handleMsg,
            'handle_result' => $handleResult,
            'updated_at' => $now,
        ];

        $exists = Db::table('user_friend_applications')
            ->where('from_im_user_id', $fromImUserId)
            ->where('to_im_user_id', $toImUserId)
            ->find();

        if ($exists) {
            if ($reqMsg === '') {
                unset($data['req_msg']);
            }
            Db::table('user_friend_applications')->where('id', $exists['id'])->update($data);
            return;
        }

        $data['from_im_user_id'] = $fromImUserId;
        $data['to_im_user_id'] = $toImUserId;
        $data['created_at'] = $now;
        Db::table('user_friend_applications')->insert($data);
    }

    private static function upsertFriendPair(string $userA, string $userB, int $source, string $reqMsg = ''): void
    {
        self::upsertFriend($userA, $userB, $source, $reqMsg);
        self::upsertFriend($userB, $userA, $source, $reqMsg);
    }

    private static function upsertFriend(string $ownerImUserId, string $friendImUserId, int $source, string $reqMsg = ''): void
    {
        $owner = self::findLocalUser($ownerImUserId);
        $friend = self::findLocalUser($friendImUserId);
        $now = date('Y-m-d H:i:s');
        $data = [
            'owner_user_id' => $owner['id'] ?? null,
            'friend_user_id' => $friend['id'] ?? null,
            'req_msg' => $reqMsg,
            'add_source' => $source,
            'status' => 1,
            'deleted_at' => null,
            'updated_at' => $now,
        ];

        $exists = Db::table('user_friends')
            ->where('owner_im_user_id', $ownerImUserId)
            ->where('friend_im_user_id', $friendImUserId)
            ->find();

        if ($exists) {
            Db::table('user_friends')->where('id', $exists['id'])->update($data);
            return;
        }

        $data['owner_im_user_id'] = $ownerImUserId;
        $data['friend_im_user_id'] = $friendImUserId;
        $data['created_at'] = $now;
        Db::table('user_friends')->insert($data);
    }

    private static function upsertBlack(string $ownerImUserId, string $blackImUserId): void
    {
        $owner = self::findLocalUser($ownerImUserId);
        $black = self::findLocalUser($blackImUserId);
        $now = date('Y-m-d H:i:s');
        $data = [
            'owner_user_id' => $owner['id'] ?? null,
            'black_user_id' => $black['id'] ?? null,
            'status' => 1,
            'deleted_at' => null,
            'updated_at' => $now,
        ];

        $exists = Db::table('user_blacklist')
            ->where('owner_im_user_id', $ownerImUserId)
            ->where('black_im_user_id', $blackImUserId)
            ->find();

        if ($exists) {
            Db::table('user_blacklist')->where('id', $exists['id'])->update($data);
            return;
        }

        $data['owner_im_user_id'] = $ownerImUserId;
        $data['black_im_user_id'] = $blackImUserId;
        $data['created_at'] = $now;
        Db::table('user_blacklist')->insert($data);
    }

    private static function deleteFriend(string $ownerImUserId, string $friendImUserId): void
    {
        $now = date('Y-m-d H:i:s');
        Db::table('user_friends')
            ->where('owner_im_user_id', $ownerImUserId)
            ->where('friend_im_user_id', $friendImUserId)
            ->update([
                'status' => 0,
                'deleted_at' => $now,
                'updated_at' => $now,
            ]);
    }

    public static function importMissingGroup(array $group): bool
    {
        $id = self::stringValue($group['groupID'] ?? '');
        $owner = self::stringValue($group['ownerUserID'] ?? '');
        if ($id === '' || $owner === '' || !self::findLocalUser($owner)) return false;
        if (Db::table('groups')->where('group_id', $id)->find()) return false;
        self::upsertGroup($group, true);
        return true;
    }

    private static function upsertGroup(array $payload, bool $insertOnly = false): void
    {
        $groupId = self::stringValue($payload['groupID'] ?? '');
        $ownerImId = self::stringValue($payload['ownerUserID'] ?? '');
        $owner = $ownerImId !== '' ? self::findLocalUser($ownerImId) : null;
        if (!$owner) {
            throw new \Exception('group owner local user not found: ' . $ownerImId);
        }

        $now = date('Y-m-d H:i:s');
        $data = [
            'name' => self::stringValue($payload['groupName'] ?? $groupId),
            'avatar' => self::stringValue($payload['faceURL'] ?? ''),
            'owner_id' => $owner['id'],
            'project_id' => (int)($owner['project_id'] ?? 0) ?: null,
            'status' => ((int)($payload['status'] ?? 1) === 2) ? 0 : 1,
            'join_approval' => ((int)($payload['needVerification'] ?? 2) === 2)
                ? 0
                : (((int)($payload['needVerification'] ?? 2) === 1) ? 1 : 2),
            'announcement' => self::stringValue($payload['notification'] ?? ''),
            'updated_at' => $now,
        ];

        $exists = Db::table('groups')->where('group_id', $groupId)->find();
        if ($exists) {
            if ($insertOnly) return;
            if (empty($exists['invite_code'])) {
                $data['invite_code'] = GroupService::generateInviteCode();
            }
            Db::table('groups')->where('group_id', $groupId)->update($data);
            return;
        }

        $data['group_id'] = $groupId;
        $data['invite_code'] = GroupService::generateInviteCode();
        $data['member_count'] = max(0, (int)($payload['memberCount'] ?? 0));
        // This is a LINKX presentation policy, deliberately independent of
        // OpenIM's applyMemberFriend field. Set the default only for a new
        // local mirror; never reset an existing administrator setting.
        $data['allow_member_friend_add'] = 1;
        $created = (int)($payload['createTime'] ?? 0);
        $data['created_at'] = $created > 0 ? date('Y-m-d H:i:s', intdiv($created, 1000)) : $now;
        Db::table('groups')->insert($data);
    }

    private static function upsertMember(string $groupId, string $imUserId, int $role = 3, ?string $nickname = null): void
    {
        $user = self::findLocalUser($imUserId);
        if (!$user) {
            throw new \Exception('local user not found: ' . $imUserId);
        }

        $exists = Db::table('group_members')
            ->where('group_id', $groupId)
            ->where('user_id', $user['id'])
            ->find();

        $data = ['role' => $role];
        if ($nickname !== null) {
            $data['nickname'] = $nickname;
        }

        if ($exists) {
            Db::table('group_members')
                ->where('id', $exists['id'])
                ->update($data);
            return;
        }

        $data['group_id'] = $groupId;
        $data['user_id'] = $user['id'];
        $data['join_time'] = date('Y-m-d H:i:s');
        Db::table('group_members')->insert($data);
    }

    private static function removeMembers(string $groupId, array $imUserIds): void
    {
        $imUserIds = array_values(array_unique(array_filter(array_map([self::class, 'stringValue'], $imUserIds))));
        if (!$imUserIds) {
            self::refreshMemberCount($groupId);
            return;
        }

        $localIds = Db::table('users')
            ->whereIn('user_id', $imUserIds)
            ->column('id');

        if ($localIds) {
            Db::table('group_members')
                ->where('group_id', $groupId)
                ->whereIn('user_id', $localIds)
                ->delete();
        }

        self::refreshMemberCount($groupId);
    }

    private static function refreshMemberCount(string $groupId): void
    {
        $count = Db::table('group_members')
            ->where('group_id', $groupId)
            ->count();

        Db::table('groups')
            ->where('group_id', $groupId)
            ->update([
                'member_count' => $count,
                'updated_at' => date('Y-m-d H:i:s'),
            ]);
    }

    private static function denyCrossProjectMessage(array $sender, array $payload): ?array
    {
        $groupId = self::stringValue($payload['groupID'] ?? '');
        $recvId = self::stringValue($payload['recvID'] ?? '');
        if ($groupId !== '') {
            $group = Db::table('groups')->where('group_id', $groupId)->find();
            if ($group && !ProjectScope::sameProject($sender, $group)) {
                return ProjectScope::deny('不能向其他项目的群发送消息');
            }
            return null;
        }
        if ($recvId === '') {
            return null;
        }
        $recv = self::findLocalUser($recvId);
        if ($recv) {
            if (!ProjectScope::sameProject($sender, $recv)) {
                return ProjectScope::deny('不同项目的用户无法互通');
            }
            return null;
        }
        $group = Db::table('groups')->where('group_id', $recvId)->find();
        if ($group && !ProjectScope::sameProject($sender, $group)) {
            return ProjectScope::deny('不能向其他项目的群发送消息');
        }
        return null;
    }

    private static function findLocalUser(string $imUserId): ?array
    {
        if ($imUserId === '') {
            return null;
        }

        $user = Db::table('users')->where('user_id', $imUserId)->find();
        return $user ?: null;
    }

    private static function mapRole(int $openImRole): int
    {
        if ($openImRole === 100 || $openImRole === 1) {
            return 1;
        }
        if ($openImRole === 60 || $openImRole === 2) {
            return 2;
        }
        return 3;
    }

    private static function wrappedValue($value)
    {
        if ($value === null) {
            return null;
        }
        if (is_array($value) && array_key_exists('value', $value)) {
            return $value['value'];
        }
        return $value;
    }

    private static function stringValue($value): string
    {
        if ($value === null) {
            return '';
        }
        if (is_scalar($value)) {
            return trim((string)$value);
        }
        return '';
    }
}
