<?php

namespace app\service;

use think\facade\Db;

class AdminGroupService
{
    public static function getList($filters, $page = 1, $pageSize = 20, ?int $projectId = null)
    {
        $query = ProjectScope::restrict(Db::table('groups')
            ->alias('g')
            ->join('users u', 'g.owner_id = u.id', 'left')
            ->field('g.*, u.username as owner_username, u.nickname as owner_nickname, u.email as owner_email'), $projectId, 'g.project_id');

        if (!empty($filters['keyword'])) {
            $keyword = trim((string)$filters['keyword']);
            $query->where(function ($nested) use ($keyword) {
                $nested->whereLike('g.name', '%' . $keyword . '%')
                    ->whereOrLike('g.group_id', '%' . $keyword . '%')
                    ->whereOrLike('u.username', '%' . $keyword . '%')
                    ->whereOrLike('u.nickname', '%' . $keyword . '%')
                    ->whereOrLike('u.email', '%' . $keyword . '%');
            });
        }

        if (isset($filters['status']) && $filters['status'] !== '') {
            $query->where('g.status', $filters['status']);
        }

        return $query->order('g.id', 'desc')
            ->paginate($pageSize, false, ['page' => $page]);
    }

    public static function getDetail($groupId, ?int $projectId = null)
    {
        $group = Db::table('groups')
            ->alias('g')
            ->join('users u', 'g.owner_id = u.id', 'left')
            ->field('g.*, u.username as owner_username, u.nickname as owner_nickname')
            ->where('g.group_id', $groupId)
            ->find();

        if (!$group) {
            throw new \Exception('群组不存在');
        }
        ProjectScope::assertGroupVisible($group, $projectId);

        return $group;
    }

    public static function getMembers($groupId, $page = 1, $pageSize = 20, ?int $projectId = null)
    {
        self::getDetail($groupId, $projectId);
        return Db::table('group_members')
            ->alias('gm')
            ->join('users u', 'gm.user_id = u.id')
            ->where('gm.group_id', $groupId)
            ->field('gm.id, gm.group_id, gm.user_id, gm.role, gm.nickname as group_nickname, gm.join_time as joined_at, gm.mute_until, u.username, u.nickname, u.avatar, u.user_id as user_im_id')
            ->order('gm.role', 'asc')
            ->paginate($pageSize, false, ['page' => $page]);
    }

    public static function removeMember($groupId, $userId, string $reason = '', int $adminId = 0, ?int $projectId = null)
    {
        self::getDetail($groupId, $projectId);
        GroupService::removeMemberAsAdmin($groupId, $userId);
        self::recordModeration($groupId, (int)$userId, 'remove_member', $reason, null, $adminId);
    }

    public static function dissolve($groupId, string $reason = '', int $adminId = 0, ?int $projectId = null)
    {
        self::getDetail($groupId, $projectId);
        GroupService::dissolveAsAdmin($groupId);
        self::recordModeration($groupId, null, 'dissolve', $reason, null, $adminId);
    }

    public static function muteMember($groupId, $userId, int $seconds, bool $muted, string $reason, int $adminId, ?int $projectId = null): void
    {
        self::getDetail($groupId, $projectId);
        $user = Db::table('users')->where('id', $userId)->find();
        $member = Db::table('group_members')->where('group_id', $groupId)->where('user_id', $userId)->find();
        if (!$user || !$member) throw new \Exception('群成员不存在');
        if ((int)$member['role'] === 1) throw new \Exception('不能禁言群主');
        if ($muted) {
            if ($seconds < 1 || $seconds > 31536000) throw new \InvalidArgumentException('禁言时长必须在1秒到365天之间');
            OpenImService::muteGroupMember($groupId, (string)$user['user_id'], $seconds);
            $muteUntil = date('Y-m-d H:i:s', time() + $seconds);
        } else {
            OpenImService::cancelMuteGroupMember($groupId, (string)$user['user_id']);
            $muteUntil = null;
        }
        Db::table('group_members')->where('id', $member['id'])->update(['mute_until' => $muteUntil]);
        self::recordModeration($groupId, (int)$userId, $muted ? 'mute_member' : 'unmute_member', $reason, $muted ? $seconds : null, $adminId);
    }

    public static function muteAll($groupId, bool $muted, string $reason, int $adminId, ?int $projectId = null): void
    {
        self::getDetail($groupId, $projectId);
        if ($muted) OpenImService::muteGroup($groupId);
        else OpenImService::cancelMuteGroup($groupId);
        Db::table('groups')->where('group_id', $groupId)->update(['is_all_muted' => $muted ? 1 : 0]);
        self::recordModeration($groupId, null, $muted ? 'mute_all' : 'unmute_all', $reason, null, $adminId);
    }

    public static function getStats(?int $projectId = null)
    {
        $today = date('Y-m-d');
        $stats = [
            'total' => ProjectScope::restrict(Db::table('groups'), $projectId)->count(),
            'active' => ProjectScope::restrict(Db::table('groups'), $projectId)->where('status', 1)->count(),
            'dissolved' => ProjectScope::restrict(Db::table('groups'), $projectId)->where('status', 0)->count(),
            'today_new' => ProjectScope::restrict(Db::table('groups'), $projectId)->where('created_at', '>=', $today)->count(),
            'avg_members' => round(ProjectScope::restrict(Db::table('groups'), $projectId)->where('status', 1)->avg('member_count'), 1),
        ];

        $stats['trend'] = ProjectScope::restrict(Db::table('groups'), $projectId)
            ->where('created_at', '>=', date('Y-m-d', strtotime('-30 days')))
            ->field("DATE(created_at) as date, COUNT(*) as count")
            ->group('date')
            ->order('date', 'asc')
            ->select()
            ->toArray();

        return $stats;
    }

    private static function recordModeration(string $groupId, ?int $targetUserId, string $action, string $reason, ?int $duration, int $adminId): void
    {
        $reason = trim($reason);
        if ($reason === '') throw new \InvalidArgumentException('请填写操作原因');
        Db::table('group_moderation_logs')->insert([
            'group_id' => $groupId,
            'target_user_id' => $targetUserId,
            'action' => $action,
            'reason' => mb_substr($reason, 0, 255),
            'duration_seconds' => $duration,
            'admin_id' => $adminId,
            'created_at' => date('Y-m-d H:i:s'),
        ]);
    }
}
