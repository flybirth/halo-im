<?php

namespace app\service;

use think\facade\Db;

class GroupService
{
    private const INVITE_CODE_CHARS = '0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZ';

    public static function generateInviteCode()
    {
        for ($attempt = 0; $attempt < 50; $attempt++) {
            $code = '';
            for ($i = 0; $i < 6; $i++) {
                $code .= self::INVITE_CODE_CHARS[random_int(0, strlen(self::INVITE_CODE_CHARS) - 1)];
            }

            $exists = Db::table('groups')->where('invite_code', $code)->find();
            if (!$exists) {
                return $code;
            }
        }

        throw new \Exception('Failed to generate invite code');
    }

    public static function ensureInviteCode($groupId)
    {
        $group = Db::table('groups')->where('group_id', $groupId)->find();
        if (!$group) {
            throw new \Exception('Group not found');
        }
        if (!empty($group['invite_code'])) {
            return $group['invite_code'];
        }

        for ($attempt = 0; $attempt < 50; $attempt++) {
            $code = self::generateInviteCode();
            try {
                Db::table('groups')
                    ->where('group_id', $groupId)
                    ->whereRaw("(invite_code IS NULL OR invite_code = '')")
                    ->update([
                        'invite_code' => $code,
                        'updated_at' => date('Y-m-d H:i:s'),
                    ]);
            } catch (\Throwable $e) {
                continue;
            }

            $currentCode = Db::table('groups')->where('group_id', $groupId)->value('invite_code');
            if (!empty($currentCode)) {
                return $currentCode;
            }
        }

        throw new \Exception('Failed to generate invite code');
    }

    public static function getInviteCode($groupId, $userId)
    {
        self::memberContext($groupId, $userId);

        return self::ensureInviteCode($groupId);
    }

    public static function resolveInviteCode($inviteCode)
    {
        $code = strtoupper(trim((string)$inviteCode));
        if (!preg_match('/^[A-Z0-9]{6}$/', $code)) {
            throw new \Exception('Invalid invite code');
        }

        $group = Db::table('groups')
            ->where('invite_code', $code)
            ->where('status', 1)
            ->find();
        if (!$group) {
            throw new \Exception('Invalid invite code');
        }

        return [
            'group_id' => $group['group_id'],
            'group_name' => $group['name'],
            'join_approval' => (int)($group['join_approval'] ?? 0),
        ];
    }

    public static function create($ownerId, $name, $avatar = null, $memberIds = [])
    {
        $groupId = null;
        $localCommitted = false;
        Db::startTrans();
        try {
            $user = Db::table('users')->where('id', $ownerId)->find();
            if (!$user) {
                throw new \Exception('User not found');
            }


            $memberIds = array_values(array_unique(array_filter(array_map('strval', (array)$memberIds))));
            $memberIds = array_values(array_filter($memberIds, static function ($memberId) use ($user) {
                return $memberId !== (string)$user['user_id'];
            }));
            if (empty($memberIds)) {
                throw new \Exception('群成员不能为空');
            }

            // 查询初始成员的 OpenIM user_id，并检查被邀请人的隐私设置
            $members = Db::table('users')->whereIn('user_id', $memberIds)->select()->toArray();
            if (empty($members)) {
                throw new \Exception('有效群成员不能为空');
            }
            $memberImUserIds = [];
            foreach ($members as $member) {
                if ((int)$member['status'] !== 1) {
                    throw new \Exception('所选成员中存在状态异常的用户');
                }
                if (!ProjectScope::sameProject($user, $member)) {
                    throw new \Exception('不能邀请其他项目的用户');
                }
                self::assertInviteAllowed($user, $member);
                $memberImUserIds[] = $member['user_id'];
            }
            $groupId = uniqid('group_');
            $memberCount = 1 + count($members);
            $group = Db::table('groups')->insertGetId([
                'group_id' => $groupId,
                'invite_code' => self::generateInviteCode(),
                'name' => $name,
                'avatar' => $avatar,
                'owner_id' => $ownerId,
                'project_id' => (int)($user['project_id'] ?? 0) ?: null,
                'member_count' => $memberCount,
                'status' => 1,
                // LINKX's group-discovery restriction is opt-in. Keep the
                // local policy explicit instead of relying only on a schema
                // default, so newly created groups are always unrestricted.
                'allow_member_friend_add' => 1,
            ]);

            // 插入群主
            Db::table('group_members')->insert([
                'group_id' => $groupId,
                'user_id' => $ownerId,
                'role' => 1,
            ]);

            // 插入初始成员
            foreach ($members as $member) {
                if ($member['id'] == $ownerId) continue; // 跳过群主自己
                Db::table('group_members')->insert([
                    'group_id' => $groupId,
                    'user_id' => $member['id'],
                    'role' => 3,
                ]);
            }
            
            Db::commit();
            $localCommitted = true;

            // Synchronize only after the local transaction is committed so callbacks do not wait on our locks.
            $res = OpenImService::createGroup($groupId, $name, $user['user_id'], $memberImUserIds);
            \think\facade\Log::info('创建群信息:'.json_encode($res));
            return ['id' => $group, 'group_id' => $groupId];
        } catch (\Exception $e) {
            if (!$localCommitted) {
                Db::rollback();
            } elseif ($groupId !== null) {
                Db::table('group_members')->where('group_id', $groupId)->delete();
                Db::table('groups')->where('group_id', $groupId)->delete();
            }
            throw $e;
        }
    }

    public static function getDetail($groupId, $actorId)
    {
        $context = self::memberContext($groupId, $actorId);
        return self::publicGroup($context['group']);
    }

    /** Members keep name/avatar/join policy. Invite codes stay on the dedicated endpoint. */
    public static function publicGroup(array $group): array
    {
        unset($group['invite_code']);
        return $group;
    }

    public static function hasImMember(string $groupId, string $imUserId): bool
    {
        if ($groupId === '' || $imUserId === '') return false;
        try {
            $user = Db::table('users')->where('user_id', $imUserId)->find();
            if (!$user) return false;
            self::activeGroup($groupId);
            return (bool) Db::table('group_members')
                ->where('group_id', $groupId)
                ->where('user_id', $user['id'])
                ->find();
        } catch (\Throwable $e) {
            return false;
        }
    }

    public static function requireMember($groupId, $actorId): array
    {
        return self::memberContext($groupId, $actorId);
    }

    public static function getMembers($groupId, $actorId, $page = 1, $pageSize = 20)
    {
        $context = self::memberContext($groupId, $actorId);
        $groupRestricted = (int)($context['group']['allow_member_friend_add'] ?? 1) === 0;
        $page = max(1, (int)$page);
        $pageSize = min(500, max(1, (int)$pageSize));

        // Select the group and profile nicknames separately so the global
        // profile value cannot overwrite an explicit group nickname.
        $query = Db::table('group_members')
            ->alias('gm')
            ->join('users u', 'gm.user_id = u.id')
            ->where('gm.group_id', $groupId)
            ->field('gm.id, gm.group_id, gm.user_id as local_user_id, gm.role, gm.nickname as group_nickname, gm.join_time, gm.mute_until, u.user_id as im_user_id, u.username as profile_username, u.nickname as profile_nickname, u.avatar');

        $total = (int)(clone $query)->count();
        $rows = $query
            ->page($page, $pageSize)
            ->order('gm.role', 'asc')
            ->order('gm.id', 'asc')
            ->select()
            ->toArray();

        $localIds = array_values(array_filter(array_map(
            static fn ($row) => (int)($row['local_user_id'] ?? 0),
            $rows
        )));
        $privacyByUserId = [];
        if ($localIds) {
            $privacyRows = Db::table('user_privacy_settings')
                ->whereIn('user_id', $localIds)
                ->column('allow_group_friend_add', 'user_id');
            foreach ($privacyRows as $userId => $allow) {
                $privacyByUserId[(int)$userId] = (int)$allow === 1;
            }
        }

        foreach ($rows as &$row) {
            $groupNickname = trim((string)($row['group_nickname'] ?? ''));
            $profileName = trim((string)($row['profile_nickname'] ?? ''))
                ?: trim((string)($row['profile_username'] ?? ''));
            $normalName = $groupNickname ?: ($profileName ?: '群成员');
            $row['display_name'] = $normalName;
            $row['masked_name'] = $groupNickname ?: self::maskGroupMemberName($profileName);
            $row['allows_group_profile_entry'] = ($privacyByUserId[(int)($row['local_user_id'] ?? 0)] ?? true) ? 1 : 0;
            unset($row['local_user_id'], $row['profile_username'], $row['profile_nickname']);
        }
        unset($row);

        return [
            'total' => $total,
            'per_page' => $pageSize,
            'current_page' => $page,
            'last_page' => max(1, (int)ceil($total / $pageSize)),
            'member_friend_add_disabled' => $groupRestricted ? 1 : 0,
            'data' => $rows,
        ];
    }

    public static function getOnlineStats($groupId, $actorId): array
    {
        self::requireManager($groupId, $actorId);

        $total = Db::table('group_members')
            ->where('group_id', $groupId)
            ->count();
        $online = Db::table('group_members')
            ->alias('gm')
            ->join('users u', 'gm.user_id = u.id')
            ->join(
                'user_presence up',
                'up.user_im_id COLLATE utf8mb4_unicode_ci = u.user_id COLLATE utf8mb4_unicode_ci'
            )
            ->where('gm.group_id', $groupId)
            ->where('up.is_online', 1)
            ->count();

        return [
            'online_count' => (int)$online,
            'member_count' => (int)$total,
        ];
    }

    public static function addMember($groupId, $userId, $actorId)
    {
        // 群内任何成员都可以发起邀请；memberContext 同时阻止群外用户越权添加成员。
        $context = self::memberContext($groupId, $actorId);

        // 查询用户的 OpenIM user_id
        $user = self::findLocalUserById($userId);
        if (!$user) {
            throw new \Exception('User not found');
        }
        if ((int)$user['status'] !== 1) {
            throw new \Exception('用户状态异常，不能邀请进群');
        }
        if (!ProjectScope::sameProject($context['user'], $user)) {
            throw new \Exception('不能邀请其他项目的用户');
        }

        self::assertInviteAllowed($context['user'], $user);

        $exists = Db::table('group_members')
            ->where('group_id', $groupId)
            ->where('user_id', $user['id'])
            ->find();

        if ($exists) {
            throw new \Exception('User already in group');
        }

        // OpenIM 是群成员关系的权威来源。只有远端邀请成功后才写入本地，
        // 避免 OpenIM 失败时前端看到不存在的“本地成员”。
        OpenImService::inviteToGroup($groupId, [$user['user_id']], (string)$context['user']['user_id']);

        // OpenIM 的 after-join webhook 可能已经同步过该成员，因此这里保持幂等。
        $synced = Db::table('group_members')
            ->where('group_id', $groupId)
            ->where('user_id', $user['id'])
            ->find();
        if (!$synced) {
            Db::table('group_members')->insert([
                'group_id' => $groupId,
                'user_id' => $user['id'],
                'role' => 3,
            ]);
        }

        self::refreshMemberCount($groupId);
    }

    public static function removeMember($groupId, $userId, $actorId)
    {
        $context = self::requireManager($groupId, $actorId);
        $user = self::findLocalUserById($userId);
        if (!$user) {
            throw new \Exception('User not found');
        }


        $member = Db::table('group_members')
            ->where('group_id', $groupId)
            ->where('user_id', $user['id'])
            ->find();

        if (!$member) {
            throw new \Exception('Member not found in group');
        }

        // 不能踢出群主
        if ($member['role'] == 1) {
            throw new \Exception('Cannot remove group owner');
        }
        if ((int)$context['member']['role'] === 2 && (int)$member['role'] === 2) {
            throw new \Exception('管理员不能移除其他管理员');
        }

        self::removeMemberRecord($groupId, $user, (string)$context['user']['user_id']);
    }

    public static function reconcileApprovedMember($groupId, $imUserId, $actorId): array
    {
        self::requireManager($groupId, $actorId);
        $user = self::findLocalUserById($imUserId);
        if (!$user) {
            throw new \Exception('User not found');
        }

        $remoteMember = OpenImService::getGroupMember((string)$groupId, (string)$user['user_id']);
        if (!$remoteMember) {
            return ['joined' => false, 'synced' => false];
        }

        $roleLevel = (int)($remoteMember['roleLevel'] ?? 20);
        $localRole = $roleLevel === 100 ? 1 : ($roleLevel === 60 ? 2 : 3);
        $exists = Db::table('group_members')
            ->where('group_id', $groupId)
            ->where('user_id', $user['id'])
            ->find();
        if ($exists) {
            Db::table('group_members')->where('id', $exists['id'])->update(['role' => $localRole]);
        } else {
            Db::table('group_members')->insert([
                'group_id' => $groupId,
                'user_id' => $user['id'],
                'role' => $localRole,
                'join_time' => date('Y-m-d H:i:s'),
            ]);
        }
        self::refreshMemberCount($groupId);
        return ['joined' => true, 'synced' => true];
    }

    public static function removeMemberAsAdmin($groupId, $userId): void
    {
        self::activeGroup($groupId);
        $user = self::findLocalUserById($userId);
        if (!$user) {
            throw new \Exception('User not found');
        }
        $member = Db::table('group_members')
            ->where('group_id', $groupId)
            ->where('user_id', $user['id'])
            ->find();
        if (!$member) {
            throw new \Exception('Member not found in group');
        }
        if ((int)$member['role'] === 1) {
            throw new \Exception('Cannot remove group owner');
        }

        self::removeMemberRecord($groupId, $user);
    }

    private static function removeMemberRecord($groupId, array $user, string $actorImUserId = ''): void
    {
        // 先确认 OpenIM 已成功移除，再更新本地镜像，避免两边成员状态分叉。
        OpenImService::kickFromGroup($groupId, [$user['user_id']], $actorImUserId);

        Db::table('group_members')
            ->where('group_id', $groupId)
            ->where('user_id', $user['id'])
            ->delete();

        self::refreshMemberCount($groupId);
    }

    private static function refreshMemberCount($groupId): void
    {
        $count = Db::table('group_members')
            ->where('group_id', $groupId)
            ->count();

        Db::table('groups')
            ->where('group_id', $groupId)
            ->update(['member_count' => $count]);
    }

    public static function setAnnouncement($groupId, $announcement, $actorId)
    {
        $context = self::requireManager($groupId, $actorId);
        $oldAnnouncement = (string)($context['group']['announcement'] ?? '');

        OpenImService::setGroupInfo($groupId, ['notification' => $announcement]);

        $affected = Db::table('groups')
            ->where('group_id', $groupId)
            ->update([
                'announcement' => $announcement,
                'announcement_time' => date('Y-m-d H:i:s'),
            ]);
        if ($affected === false) {
            try {
                OpenImService::setGroupInfo($groupId, ['notification' => $oldAnnouncement]);
            } catch (\Throwable $rollbackError) {
                \think\facade\Log::error('Rollback OpenIM group announcement failed: ' . $rollbackError->getMessage());
            }
            throw new \RuntimeException('群公告保存失败');
        }
    }

    public static function updateName($groupId, $name, $actorId)
    {
        $context = self::requireManager($groupId, $actorId);
        $oldName = (string)($context['group']['name'] ?? '');

        OpenImService::setGroupInfo($groupId, ['groupName' => $name]);

        $affected = Db::table('groups')
            ->where('group_id', $groupId)
            ->update(['name' => $name]);
        if ($affected === false) {
            try {
                OpenImService::setGroupInfo($groupId, ['groupName' => $oldName]);
            } catch (\Throwable $rollbackError) {
                \think\facade\Log::error('Rollback OpenIM group name failed: ' . $rollbackError->getMessage());
            }
            throw new \RuntimeException('群名称保存失败');
        }
    }

    public static function updateAvatar($groupId, $avatar, $actorId): void
    {
        $context = self::requireManager($groupId, $actorId);
        $oldAvatar = (string)($context['group']['avatar'] ?? '');

        // OpenIM succeeds first so the local database never reports an avatar that IM clients cannot load.
        OpenImService::setGroupInfo($groupId, ['faceURL' => $avatar]);

        $affected = Db::table('groups')
            ->where('group_id', $groupId)
            ->update(['avatar' => $avatar]);
        if ($affected === false) {
            try {
                OpenImService::setGroupInfo($groupId, ['faceURL' => $oldAvatar]);
            } catch (\Throwable $rollbackError) {
                \think\facade\Log::error('Rollback OpenIM group avatar failed: ' . $rollbackError->getMessage());
            }
            throw new \RuntimeException('群头像保存失败');
        }
    }

    public static function dissolve($groupId, $actorId)
    {
        self::requireOwner($groupId, $actorId);
        self::dissolveGroup($groupId);
    }

    public static function dissolveAsAdmin($groupId): void
    {
        self::activeGroup($groupId);
        self::dissolveGroup($groupId);
    }

    private static function dissolveGroup($groupId): void
    {
        // OpenIM 是群状态的权威来源；远端解散失败时保留本地群，允许重试。
        OpenImService::dismissGroup($groupId);

        $affected = Db::table('groups')
            ->where('group_id', $groupId)
            ->update(['status' => 0]);
        if ($affected === false) {
            throw new \RuntimeException('群解散状态保存失败');
        }
    }

    public static function setNickname($groupId, $userId, $nickname)
    {
        $context = self::memberContext($groupId, $userId);
        $nickname = trim((string)$nickname);
        $length = function_exists('mb_strlen') ? mb_strlen($nickname, 'UTF-8') : strlen($nickname);
        if ($length > 20) {
            throw new \InvalidArgumentException('群昵称最多20个字');
        }
        if (preg_match('/[\x00-\x1F\x7F]/u', $nickname)) {
            throw new \InvalidArgumentException('群昵称包含不可用字符');
        }

        $oldNickname = trim((string)($context['member']['nickname'] ?? ''));
        OpenImService::setGroupMemberNickname(
            $groupId,
            (string)$context['user']['user_id'],
            $nickname
        );

        $affected = Db::table('group_members')
            ->where('id', $context['member']['id'])
            ->update(['nickname' => $nickname !== '' ? $nickname : null]);

        if ($affected === false) {
            try {
                OpenImService::setGroupMemberNickname(
                    $groupId,
                    (string)$context['user']['user_id'],
                    $oldNickname
                );
            } catch (\Throwable $rollbackError) {
                \think\facade\Log::error('Rollback OpenIM group nickname failed: ' . $rollbackError->getMessage());
            }
            throw new \RuntimeException('设置群昵称失败');
        }
    }

    public static function setJoinApproval($groupId, int $joinMode, $actorId): void
    {
        if (!in_array($joinMode, [0, 1, 2], true)) {
            throw new \InvalidArgumentException('进群方式参数无效');
        }

        $context = self::requireManager($groupId, $actorId);
        $oldJoinMode = (int)($context['group']['join_approval'] ?? 0);
        $openImMode = self::localJoinModeToOpenIm($joinMode);
        OpenImService::setGroupInfo($groupId, ['needVerification' => $openImMode]);

        $affected = Db::table('groups')
            ->where('group_id', $groupId)
            ->update(['join_approval' => $joinMode]);
        if ($affected === false) {
            try {
                OpenImService::setGroupInfo($groupId, [
                    'needVerification' => self::localJoinModeToOpenIm($oldJoinMode),
                ]);
            } catch (\Throwable $rollbackError) {
                \think\facade\Log::error('Rollback OpenIM join mode failed: ' . $rollbackError->getMessage());
            }
            throw new \RuntimeException('进群方式保存失败');
        }
    }

    public static function setMemberFriendAdd($groupId, bool $allow, $actorId): void
    {
        self::requireManager($groupId, $actorId);
        $affected = Db::table('groups')
            ->where('group_id', $groupId)
            ->update(['allow_member_friend_add' => $allow ? 1 : 0]);
        if ($affected === false) {
            throw new \RuntimeException('群内加好友设置保存失败');
        }
    }

    public static function setAdmin($groupId, $userId, $isAdmin, $actorId)
    {
        self::requireOwner($groupId, $actorId);
        $targetUser = self::findLocalUserById($userId);
        if (!$targetUser) {
            throw new \Exception('User not found');
        }

        $targetMember = Db::table('group_members')
            ->where('group_id', $groupId)
            ->where('user_id', $targetUser['id'])
            ->find();
        if (!$targetMember) {
            throw new \Exception('Member not found in group');
        }
        if ((int)$targetMember['role'] === 1) {
            throw new \Exception('不能修改群主角色');
        }

        // role: 1=群主, 2=管理员, 3=普通成员
        $role = $isAdmin ? 2 : 3;
        $oldRole = (int)$targetMember['role'];
        $roleLevel = $role === 2 ? 60 : 20;
        OpenImService::setGroupMemberRole($groupId, $targetUser['user_id'], $roleLevel);

        $affected = Db::table('group_members')
            ->where('group_id', $groupId)
            ->where('user_id', $targetUser['id'])
            ->update(['role' => $role]);
        if ($affected === false) {
            try {
                OpenImService::setGroupMemberRole(
                    $groupId,
                    $targetUser['user_id'],
                    $oldRole === 2 ? 60 : 20
                );
            } catch (\Throwable $rollbackError) {
                \think\facade\Log::error('Rollback OpenIM group admin role failed: ' . $rollbackError->getMessage());
            }
            throw new \RuntimeException('管理员角色保存失败');
        }
    }

    public static function transferOwner($groupId, $userId, $actorId): void
    {
        $context = self::requireOwner($groupId, $actorId);
        $targetUser = self::findLocalUserById($userId);
        if (!$targetUser) {
            throw new \Exception('User not found');
        }
        if ((int)$targetUser['id'] === (int)$context['user']['id']) {
            throw new \Exception('不能转让给当前群主');
        }

        $targetMember = Db::table('group_members')
            ->where('group_id', $groupId)
            ->where('user_id', $targetUser['id'])
            ->find();
        if (!$targetMember) {
            throw new \Exception('Member not found in group');
        }

        $oldOwner = $context['user'];
        $oldTargetRole = (int)$targetMember['role'];
        OpenImService::transferGroupOwner($groupId, $oldOwner['user_id'], $targetUser['user_id']);

        Db::startTrans();
        try {
            Db::table('groups')
                ->where('group_id', $groupId)
                ->update(['owner_id' => $targetUser['id']]);
            Db::table('group_members')
                ->where('group_id', $groupId)
                ->where('user_id', $oldOwner['id'])
                ->update(['role' => 3]);
            Db::table('group_members')
                ->where('group_id', $groupId)
                ->where('user_id', $targetUser['id'])
                ->update(['role' => 1]);
            Db::commit();
        } catch (\Throwable $e) {
            Db::rollback();
            try {
                OpenImService::transferGroupOwner($groupId, $targetUser['user_id'], $oldOwner['user_id']);
                OpenImService::setGroupMemberRole(
                    $groupId,
                    $targetUser['user_id'],
                    $oldTargetRole === 2 ? 60 : 20
                );
            } catch (\Throwable $rollbackError) {
                \think\facade\Log::error('Rollback OpenIM group owner transfer failed: ' . $rollbackError->getMessage());
            }
            throw new \RuntimeException('群主转让状态保存失败', 0, $e);
        }
    }

    public static function setMemberMute($groupId, $userId, bool $isMuted, int $mutedSeconds, $actorId): void
    {
        $context = self::requireManager($groupId, $actorId);
        $targetUser = self::findLocalUserById($userId);
        if (!$targetUser) {
            throw new \Exception('User not found');
        }

        $targetMember = Db::table('group_members')
            ->where('group_id', $groupId)
            ->where('user_id', $targetUser['id'])
            ->find();
        if (!$targetMember) {
            throw new \Exception('Member not found in group');
        }
        if ((int)$targetMember['role'] === 1) {
            throw new \Exception('不能禁言群主');
        }
        if ((int)$context['member']['role'] === 2 && (int)$targetMember['role'] === 2) {
            throw new \Exception('管理员不能禁言其他管理员');
        }

        $oldMuteUntil = $targetMember['mute_until'] ?? null;
        if ($isMuted) {
            if ($mutedSeconds <= 0 || $mutedSeconds > 31536000) {
                throw new \Exception('禁言时长必须在1秒到365天之间');
            }
            OpenImService::muteGroupMember($groupId, $targetUser['user_id'], $mutedSeconds);
            $muteUntil = date('Y-m-d H:i:s', time() + $mutedSeconds);
        } else {
            OpenImService::cancelMuteGroupMember($groupId, $targetUser['user_id']);
            $muteUntil = null;
        }

        $affected = Db::table('group_members')
            ->where('id', $targetMember['id'])
            ->update(['mute_until' => $muteUntil]);
        if ($affected === false) {
            try {
                $oldMuteTimestamp = $oldMuteUntil ? strtotime((string)$oldMuteUntil) : false;
                if ($oldMuteTimestamp && $oldMuteTimestamp > time()) {
                    OpenImService::muteGroupMember(
                        $groupId,
                        $targetUser['user_id'],
                        max(1, $oldMuteTimestamp - time())
                    );
                } else {
                    OpenImService::cancelMuteGroupMember($groupId, $targetUser['user_id']);
                }
            } catch (\Throwable $rollbackError) {
                \think\facade\Log::error('Rollback OpenIM member mute failed: ' . $rollbackError->getMessage());
            }
            throw new \RuntimeException('成员禁言状态保存失败');
        }
    }

    public static function setAllMute($groupId, bool $isMuted, $actorId): void
    {
        $context = self::requireManager($groupId, $actorId);
        $oldMuted = (int)($context['group']['is_all_muted'] ?? 0) === 1;
        $targetStatus = $isMuted ? 3 : 0;
        $remote = OpenImService::getGroupInfo($groupId);
        if (!$remote) {
            throw new \RuntimeException('OpenIM群信息不存在，请先同步旧群数据');
        }
        $remoteChanged = false;
        if ((int)($remote['status'] ?? -1) !== $targetStatus) {
            try {
                if ($isMuted) {
                    OpenImService::muteGroup($groupId);
                } else {
                    OpenImService::cancelMuteGroup($groupId);
                }
                $remoteChanged = true;
            } catch (\Throwable $operationError) {
                $confirmed = OpenImService::getGroupInfo($groupId);
                if ((int)($confirmed['status'] ?? -1) !== $targetStatus) {
                    throw $operationError;
                }
            }
        }

        $affected = Db::table('groups')
            ->where('group_id', $groupId)
            ->update(['is_all_muted' => $isMuted ? 1 : 0]);
        if ($affected === false) {
            try {
                if ($remoteChanged) {
                    if ($oldMuted) {
                        OpenImService::muteGroup($groupId);
                    } else {
                        OpenImService::cancelMuteGroup($groupId);
                    }
                }
            } catch (\Throwable $rollbackError) {
                \think\facade\Log::error('Rollback OpenIM group mute failed: ' . $rollbackError->getMessage());
            }
            throw new \RuntimeException('全员禁言状态保存失败');
        }
    }

    private static function requireManager($groupId, $actorId): array
    {
        $context = self::memberContext($groupId, $actorId);
        if (!in_array((int)$context['member']['role'], [1, 2], true)) {
            $context = self::reconcileRemoteAuthority($context);
        }
        if (!in_array((int)$context['member']['role'], [1, 2], true)) {
            throw new \Exception('仅群主或管理员可以执行此操作');
        }
        return $context;
    }

    private static function requireOwner($groupId, $actorId): array
    {
        $context = self::memberContext($groupId, $actorId);
        if ((int)$context['group']['owner_id'] !== (int)$context['user']['id']
            || (int)$context['member']['role'] !== 1) {
            $context = self::reconcileRemoteAuthority($context);
        }
        if ((int)$context['group']['owner_id'] !== (int)$context['user']['id']
            || (int)$context['member']['role'] !== 1) {
            throw new \Exception('仅群主可以执行此操作');
        }
        return $context;
    }

    private static function reconcileRemoteAuthority(array $context): array
    {
        $groupId = (string)$context['group']['group_id'];
        $user = $context['user'];
        try {
            $remoteMember = OpenImService::getGroupMember($groupId, (string)$user['user_id']);
            $roleLevel = (int)($remoteMember['roleLevel'] ?? 20);
            $role = $roleLevel >= 100 ? 1 : ($roleLevel >= 60 ? 2 : 3);
            $remoteGroup = OpenImService::getGroupInfo($groupId);
            $remoteOwnerImId = (string)($remoteGroup['ownerUserID'] ?? '');
            $remoteOwner = $remoteOwnerImId !== '' ? Db::table('users')->where('user_id', $remoteOwnerImId)->find() : null;
            if ($remoteOwner) {
                Db::table('groups')->where('group_id', $groupId)->update(['owner_id' => $remoteOwner['id'], 'updated_at' => date('Y-m-d H:i:s')]);
                Db::table('group_members')->where('group_id', $groupId)->where('role', 1)->where('user_id', '<>', $remoteOwner['id'])->update(['role' => 3]);
                Db::table('group_members')->where('group_id', $groupId)->where('user_id', $remoteOwner['id'])->update(['role' => 1]);
            }
            Db::table('group_members')->where('group_id', $groupId)->where('user_id', $user['id'])->update(['role' => $role]);
            $context['group']['owner_id'] = $remoteOwner['id'] ?? $context['group']['owner_id'];
            $context['member']['role'] = $role;
        } catch (\Throwable $e) {
            \think\facade\Log::warning('Reconcile OpenIM group authority failed: ' . $e->getMessage(), ['group_id' => $groupId, 'user_id' => $user['id']]);
        }
        return $context;
    }

    private static function memberContext($groupId, $actorId): array
    {
        $group = self::activeGroup($groupId);

        $user = self::findLocalUserById($actorId);
        if (!$user) {
            throw new \Exception('User not found');
        }

        $member = Db::table('group_members')
            ->where('group_id', $groupId)
            ->where('user_id', $user['id'])
            ->find();
        if (!$member) {
            throw new \Exception('你不是该群成员');
        }

        return ['group' => $group, 'user' => $user, 'member' => $member];
    }

    private static function activeGroup($groupId): array
    {
        $group = Db::table('groups')
            ->where('group_id', $groupId)
            ->where('status', 1)
            ->find();
        if (!$group) {
            throw new \Exception('Group not found');
        }
        return $group;
    }

    private static function localJoinModeToOpenIm(int $joinMode): int
    {
        // Local: 0 direct, 1 approval, 2 closed. OpenIM: 2 direct, 1 approval, 0 invitation only.
        return [0 => 2, 1 => 1, 2 => 0][$joinMode] ?? 2;
    }

    private static function assertInviteAllowed(array $actor, array $target): void
    {
        $privacy = Db::table('user_privacy_settings')
            ->where('user_id', $target['id'])
            ->find();
        $permission = $privacy ? (int)$privacy['group_invite_permission'] : 1;
        if ($permission === 0) {
            return;
        }
        if ($permission === 2) {
            throw new \Exception('对方已禁止任何人邀请进群');
        }

        $isFriend = Db::table('user_friends')
            ->where('status', 1)
            ->where(function ($query) use ($actor, $target) {
                $query->where(function ($q) use ($actor, $target) {
                    $q->where('owner_user_id', $actor['id'])
                        ->where('friend_user_id', $target['id']);
                })->whereOr(function ($q) use ($actor, $target) {
                    $q->where('owner_user_id', $target['id'])
                        ->where('friend_user_id', $actor['id']);
                });
            })
            ->find();
        if (!$isFriend) {
            throw new \Exception('对方仅允许好友邀请进群');
        }
    }

    private static function findLocalUserById($userId)
    {
        $user = Db::table('users')->where('id', $userId)->find();
        if ($user) {
            return $user;
        }

        return Db::table('users')->where('user_id', (string)$userId)->find();
    }

    private static function maskGroupMemberName(string $name): string
    {
        $name = trim($name);
        if ($name === '') {
            return '群成员';
        }
        $characters = preg_split('//u', $name, -1, PREG_SPLIT_NO_EMPTY);
        if (!$characters || count($characters) < 2) {
            return '群成员';
        }
        return $characters[0] . str_repeat('*', min(3, count($characters) - 1));
    }
}
