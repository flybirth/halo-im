<?php

namespace app\service;

use think\facade\Db;

class AdminUserService
{
    public static function getList($filters, $page = 1, $pageSize = 20, ?int $projectId = null)
    {
        $query = ProjectScope::restrict(Db::table('users'), $projectId);

        if (!empty($filters['keyword'])) {
            $kw = $filters['keyword'];
            $query->where(function ($q) use ($kw) {
                $q->where('username', 'like', "%{$kw}%")
                    ->whereOr('nickname', 'like', "%{$kw}%")
                    ->whereOr('phone', 'like', "%{$kw}%")
                    ->whereOr('email', 'like', "%{$kw}%")
                    ->whereOr('user_id', 'like', "%{$kw}%")
                    ->whereOr('registration_no', 'like', "%{$kw}%")
                    ->whereOr('invite_code', 'like', "%{$kw}%");
            });
        }

        if (isset($filters['status']) && $filters['status'] !== '') {
            $query->where('status', $filters['status']);
        }

        if (!empty($filters['start_date'])) {
            $query->where('created_at', '>=', $filters['start_date']);
        }
        if (!empty($filters['end_date'])) {
            $query->where('created_at', '<=', $filters['end_date'] . ' 23:59:59');
        }

        return $query->field('id, user_id, username, project_id, registration_no, invite_code, email, phone, avatar, nickname, status, ban_reason, banned_at, banned_until, created_at, updated_at')
            ->order('id', 'desc')
            ->paginate($pageSize, false, ['page' => $page]);
    }

    public static function getDetail($userId, ?int $projectId = null)
    {
        $user = Db::table('users')
            ->field('id, user_id, username, project_id, registration_no, invite_code, inviter_id, email, phone, avatar, nickname, status, ban_reason, banned_at, banned_until, banned_by, created_at, updated_at')
            ->where('id', $userId)
            ->find();

        if (!$user) {
            throw new \Exception('用户不存在');
        }
        ProjectScope::assertUserVisible($user, $projectId);

        // 附加群组数量
        $user['group_count'] = Db::table('group_members')->where('user_id', $userId)->count();
        $user['friend_count'] = Db::table('user_friends')->where('owner_user_id', $userId)->where('status', 1)->count();
        $user['blacklist_count'] = Db::table('user_blacklist')->where('owner_user_id', $userId)->where('status', 1)->count();
        $user['privacy'] = Db::table('user_privacy_settings')->where('user_id', $userId)->find();
        $user['presence'] = Db::table('user_presence')->where('user_im_id', $user['user_id'])->find();
        $user['is_service'] = in_array($user['user_id'], self::serviceUserIDs(), true);
        $user['inviter'] = $user['inviter_id'] ? Db::table('users')->where('id', $user['inviter_id'])
            ->field('id,user_id,username,nickname,registration_no,invite_code')->find() : null;
        $user['invitee_count'] = Db::table('user_invitations')->where('inviter_id', $user['id'])->count();
        $user['moderation_logs'] = Db::table('user_moderation_logs')->alias('uml')
            ->leftJoin('admins a', 'a.id=uml.admin_id')
            ->where('uml.user_id', $user['id'])
            ->field('uml.*,a.username as admin_username')->order('uml.id', 'desc')->limit(50)->select()->toArray();

        return $user;
    }

    public static function getFriends($userId, $page = 1, $pageSize = 20, ?int $projectId = null)
    {
        $user = self::findUser($userId, $projectId);
        return Db::table('user_friends')->alias('f')
            ->join('users u', 'f.friend_user_id = u.id', 'left')
            ->where('f.owner_im_user_id', $user['user_id'])
            ->where('f.status', 1)
            ->field('f.id, f.friend_im_user_id, f.remark, f.add_source, f.created_at, u.id as user_id, u.username, u.nickname, u.avatar, u.status')
            ->order('f.id', 'desc')
            ->paginate($pageSize, false, ['page' => $page]);
    }

    public static function getBlacklist($userId, $page = 1, $pageSize = 20, ?int $projectId = null)
    {
        $user = self::findUser($userId, $projectId);
        return Db::table('user_blacklist')->alias('b')
            ->join('users u', 'b.black_user_id = u.id', 'left')
            ->where('b.owner_im_user_id', $user['user_id'])
            ->where('b.status', 1)
            ->field('b.id, b.black_im_user_id, b.created_at, u.id as user_id, u.username, u.nickname, u.avatar, u.status')
            ->order('b.id', 'desc')
            ->paginate($pageSize, false, ['page' => $page]);
    }

    public static function update($userId, $data, ?int $projectId = null)
    {
        $user = self::findUser($userId, $projectId);

        $updateData = [];
        if (isset($data['nickname'])) $updateData['nickname'] = $data['nickname'];
        if (isset($data['email'])) $updateData['email'] = $data['email'];
        if (isset($data['phone'])) $updateData['phone'] = $data['phone'];
        if (isset($data['avatar'])) $updateData['avatar'] = $data['avatar'];

        if (empty($updateData)) {
            throw new \Exception('没有要更新的数据');
        }

        Db::table('users')->where('id', $userId)->update($updateData);
    }

    public static function setStatus($userId, $status, array $data = [], int $adminId = 0, ?int $projectId = null)
    {
        $user = self::findUser($userId, $projectId);
        $status = (int)$status;
        if ($status === 0 && in_array($user['user_id'], self::serviceUserIDs(), true)) {
            throw new \Exception('客服账号属于系统必要账号，不能封禁');
        }

        if ($status === 1) {
            Db::table('users')->where('id', $user['id'])->update([
                'status' => 1,
                'ban_reason' => null,
                'banned_at' => null,
                'banned_until' => null,
                'banned_by' => null,
            ]);
            self::recordModeration((int)$user['id'], 'unban', (string)($data['reason'] ?? '管理员解封'), null, $adminId);
            return;
        }

        $banHours = max(0, (int)($data['ban_hours'] ?? 0));
        Db::table('users')->where('id', $user['id'])->update([
            'status' => 0,
            'ban_reason' => mb_substr(trim((string)($data['ban_reason'] ?? '违反平台规则')), 0, 255),
            'banned_at' => date('Y-m-d H:i:s'),
            'banned_until' => $banHours > 0 ? date('Y-m-d H:i:s', time() + $banHours * 3600) : null,
            'banned_by' => $adminId ?: null,
        ]);
        OpenImService::clearUserTokenCache((string)$user['user_id']);
        Db::table('users')->where('id', $user['id'])->inc('token_version')->update();
        AuthSessionService::revokeAll((int)$user['id']);
        OpenImService::forceLogoutAllPlatforms($user['user_id']);
        try { AndroidPushService::revokeUser((string)$user['user_id']); } catch (\Throwable $ignored) {}
        self::recordModeration((int)$user['id'], 'ban', (string)($data['ban_reason'] ?? '违反平台规则'), $banHours, $adminId);
    }

    public static function changePassword($userId, string $password, int $adminId = 0, ?int $projectId = null): void
    {
        $user = self::findUser($userId, $projectId);
        $password = trim($password);
        $bytes = strlen($password);
        if ($bytes < 6) {
            throw new \InvalidArgumentException('新密码至少 6 位');
        }
        if ($bytes > 72) {
            throw new \InvalidArgumentException('新密码过长');
        }
        Db::table('users')->where('id', $user['id'])->update([
            'password' => password_hash($password, PASSWORD_DEFAULT),
            'updated_at' => date('Y-m-d H:i:s'),
        ]);
        Db::table('users')->where('id', $user['id'])->inc('token_version')->update();
        AuthSessionService::revokeAll((int)$user['id']);
        OpenImService::clearUserTokenCache((string)$user['user_id']);
        OpenImService::forceLogoutAllPlatforms((string)$user['user_id']);
        try { AndroidPushService::revokeUser((string)$user['user_id']); } catch (\Throwable $ignored) {}
        self::recordModeration((int)$user['id'], 'change_password', '管理员重置登录密码', null, $adminId);
    }

    public static function forceLogout($userId, string $reason, int $adminId, ?int $projectId = null): void
    {
        $user = self::findUser($userId, $projectId);
        $reason = trim($reason);
        if ($reason === '') throw new \InvalidArgumentException('请填写强制下线原因');
        Db::table('users')->where('id', $user['id'])->inc('token_version')->update();
        AuthSessionService::revokeAll((int)$user['id']);
        OpenImService::clearUserTokenCache((string)$user['user_id']);
        OpenImService::forceLogoutAllPlatforms((string)$user['user_id']);
        try { AndroidPushService::revokeUser((string)$user['user_id']); } catch (\Throwable $ignored) {}
        self::recordModeration((int)$user['id'], 'force_logout', $reason, null, $adminId);
    }

    public static function delete($userId, ?int $projectId = null)
    {
        $user = self::findUser($userId, $projectId);
        if (in_array($user['user_id'], self::serviceUserIDs(), true)) {
            throw new \Exception('客服账号属于系统必要账号，不能删除');
        }

        Db::startTrans();
        try {
            Db::table('users')->where('id', $userId)->delete();
            Db::table('group_members')->where('user_id', $userId)->delete();
            Db::table('chat_settings')->where('user_id', $userId)->delete();
            Db::commit();
        } catch (\Exception $e) {
            Db::rollback();
            throw $e;
        }
    }

    public static function getStats(?int $projectId = null)
    {
        $today = date('Y-m-d');
        $stats = [
            'total' => ProjectScope::restrict(Db::table('users'), $projectId)->count(),
            'today_new' => ProjectScope::restrict(Db::table('users'), $projectId)->where('created_at', '>=', $today)->count(),
            'active' => ProjectScope::restrict(Db::table('users'), $projectId)->where('status', 1)->count(),
            'disabled' => ProjectScope::restrict(Db::table('users'), $projectId)->where('status', 0)->count(),
        ];

        $stats['trend'] = ProjectScope::restrict(Db::table('users'), $projectId)
            ->where('created_at', '>=', date('Y-m-d', strtotime('-30 days')))
            ->field("DATE(created_at) as date, COUNT(*) as count")
            ->group('date')
            ->order('date', 'asc')
            ->select()
            ->toArray();

        return $stats;
    }

    private static function findUser($userId, ?int $projectId = null): array
    {
        $user = Db::table('users')->where('id', $userId)->find();
        if (!$user) {
            throw new \Exception('用户不存在');
        }
        ProjectScope::assertUserVisible($user, $projectId);
        return $user;
    }

    private static function serviceUserIDs(): array
    {
        $configured = trim((string)SystemConfigService::get('openim_friend_uid', ''));
        if ($configured === '') {
            $configured = trim((string)env('openim.friend_uid', ''));
        }
        return array_values(array_filter(array_map('trim', explode(',', $configured))));
    }

    private static function recordModeration(int $userId, string $action, string $reason, ?int $banHours, int $adminId): void
    {
        Db::table('user_moderation_logs')->insert([
            'user_id' => $userId,
            'action' => $action,
            'reason' => mb_substr(trim($reason), 0, 255),
            'ban_hours' => $banHours,
            'admin_id' => $adminId,
            'created_at' => date('Y-m-d H:i:s'),
        ]);
    }
}
