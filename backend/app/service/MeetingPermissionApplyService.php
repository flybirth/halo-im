<?php

namespace app\service;

use think\facade\Db;

class MeetingPermissionApplyService
{
    public static function submit(int $userPk, array $wants, string $description): array
    {
        $pending = Db::table('meeting_permission_applications')->where(['user_id' => $userPk, 'status' => 'pending'])->find();
        if ($pending) {
            throw new \InvalidArgumentException('已有待审核的会议开通申请');
        }
        $wantStart = !empty($wants['want_start']);
        $wantJoin = !empty($wants['want_join']);
        $wantSchedule = !empty($wants['want_schedule']);
        if (!$wantStart && !$wantJoin && !$wantSchedule) {
            throw new \InvalidArgumentException('请至少选择一项会议能力');
        }
        $description = trim($description);
        if ($description === '') {
            throw new \InvalidArgumentException('请填写申请描述');
        }
        if (function_exists('mb_strlen') ? mb_strlen($description, 'UTF-8') > 500 : strlen($description) > 1500) {
            throw new \InvalidArgumentException('申请描述不能超过500字');
        }
        $id = Db::table('meeting_permission_applications')->insertGetId([
            'user_id' => $userPk,
            'want_start' => $wantStart ? 1 : 0,
            'want_join' => $wantJoin ? 1 : 0,
            'want_schedule' => $wantSchedule ? 1 : 0,
            'description' => mb_substr($description, 0, 500),
            'status' => 'pending',
            'created_at' => date('Y-m-d H:i:s'),
        ]);
        return self::format(Db::table('meeting_permission_applications')->where('id', $id)->find());
    }

    public static function myList(int $userPk, int $page = 1, int $pageSize = 20)
    {
        return Db::table('meeting_permission_applications')
            ->where('user_id', $userPk)
            ->order('id', 'desc')
            ->paginate(self::pagination($page, $pageSize, 50), false);
    }

    public static function adminList(array $filters, int $page = 1, int $pageSize = 20)
    {
        $query = Db::name('meeting_permission_applications')->alias('a')
            ->leftJoin('users u', 'u.id = a.user_id')
            ->field('a.*,u.user_id as openim_id,u.username,u.nickname,u.phone');
        $status = trim((string)($filters['status'] ?? ''));
        if (in_array($status, ['pending', 'approved', 'rejected'], true)) {
            $query->where('a.status', $status);
        }
        $keyword = trim((string)($filters['keyword'] ?? ''));
        if ($keyword !== '') {
            $query->where(function ($w) use ($keyword) {
                $w->whereLike('u.username', "%$keyword%")
                    ->whereOrLike('u.user_id', "%$keyword%")
                    ->whereOrLike('u.nickname', "%$keyword%")
                    ->whereOrLike('u.phone', "%$keyword%");
            });
        }
        return $query->orderRaw("FIELD(a.status,'pending','approved','rejected')")->order('a.id', 'desc')
            ->paginate(self::pagination($page, $pageSize, 100), false);
    }

    private static function pagination(int $page, int $pageSize, int $maximumSize): array
    {
        $pageSize = max(1, min($maximumSize, $pageSize));
        // ThinkORM 2 accepts pagination options as the first argument. Its old
        // third-argument form silently ignores page. Bound the offset arithmetic
        // without imposing an arbitrary limit on existing application records.
        return ['list_rows' => $pageSize, 'page' => max(1, min(intdiv(PHP_INT_MAX, $pageSize), $page))];
    }

    public static function review(int $id, string $status, int $adminId, string $remark = ''): array
    {
        if (!in_array($status, ['approved', 'rejected'], true)) {
            throw new \InvalidArgumentException('审核状态无效');
        }
        $row = Db::table('meeting_permission_applications')->where('id', $id)->find();
        if (!$row) {
            throw new \InvalidArgumentException('申请不存在');
        }
        if ($row['status'] !== 'pending') {
            throw new \InvalidArgumentException('该申请已处理');
        }
        $now = date('Y-m-d H:i:s');
        Db::table('meeting_permission_applications')->where('id', $id)->update([
            'status' => $status,
            'admin_id' => $adminId,
            'admin_remark' => mb_substr(trim($remark), 0, 255),
            'reviewed_at' => $now,
        ]);
        if ($status === 'approved') {
            self::grant($row, $adminId);
        }
        $user = Db::table('users')->where('id', $row['user_id'])->find();
        if ($user) {
            RealtimeEventService::publishUser((string)$user['user_id'], 'meeting.permission_application_reviewed', [
                'application_id' => (string)$id,
                'status' => $status,
            ]);
        }
        return self::format(Db::table('meeting_permission_applications')->where('id', $id)->find());
    }

    private static function grant(array $application, int $adminId): void
    {
        $userId = (int)$application['user_id'];
        $exists = Db::table('meeting_user_permissions')->where('user_id', $userId)->find() ?: [];
        $data = [
            'updated_by' => $adminId,
            'updated_at' => date('Y-m-d H:i:s'),
        ];
        $map = ['want_start' => 'can_start', 'want_join' => 'can_join', 'want_schedule' => 'can_schedule'];
        foreach ($map as $want => $perm) {
            if (empty($application[$want])) continue;
            $data[$perm] = 1;
            $data[$perm . '_mode'] = 'enabled';
        }
        if ($exists) {
            Db::table('meeting_user_permissions')->where('user_id', $userId)->update($data);
        } else {
            Db::table('meeting_user_permissions')->insert($data + ['user_id' => $userId, 'created_at' => date('Y-m-d H:i:s')]);
        }
        $user = Db::table('users')->where('id', $userId)->find();
        $saved = Db::table('meeting_user_permissions')->where('user_id', $userId)->find();
        if ($user && $saved) {
            RealtimeEventService::publishUser((string)$user['user_id'], 'meeting.permission_changed', ['permissions' => $saved]);
        }
    }

    public static function format(?array $row): array
    {
        if (!$row) return [];
        return [
            'id' => (int)$row['id'],
            'user_id' => (int)$row['user_id'],
            'want_start' => (int)$row['want_start'],
            'want_join' => (int)$row['want_join'],
            'want_schedule' => (int)$row['want_schedule'],
            'description' => (string)$row['description'],
            'status' => (string)$row['status'],
            'admin_remark' => (string)($row['admin_remark'] ?? ''),
            'created_at' => $row['created_at'] ?? null,
            'reviewed_at' => $row['reviewed_at'] ?? null,
        ];
    }
}
