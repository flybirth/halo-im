<?php

namespace app\service;

use think\facade\Db;

/** Independent approval flow for LINKX Live broadcasters. */
class LivePermissionService
{
    public static function current(int $userPk): array
    {
        $approved = Db::table('live_permission_applications')
            ->where(['user_id' => $userPk, 'status' => 'approved'])
            ->order('id', 'desc')->find();
        $latest = Db::table('live_permission_applications')
            ->where('user_id', $userPk)->order('id', 'desc')->find();
        $user = Db::table('users')->where('id', $userPk)->field('project_id')->find();
        $projectAllowed = !empty(ProjectFeatureService::flagsForProjectId((int)($user['project_id'] ?? 0))['live']);
        return [
            'can_start' => (bool)$approved && $projectAllowed,
            'project_allowed' => $projectAllowed,
            'application' => self::format($latest),
        ];
    }

    public static function submit(int $userPk, string $description): array
    {
        $access = self::current($userPk);
        if (empty($access['project_allowed'])) throw new \InvalidArgumentException('project.live_forbidden');
        if ($access['can_start']) throw new \InvalidArgumentException('你已经拥有直播发起权限');
        $pending = Db::table('live_permission_applications')->where(['user_id' => $userPk, 'status' => 'pending'])->find();
        if ($pending) throw new \InvalidArgumentException('已有待审核的直播权限申请');
        $description = trim($description);
        if ($description === '') throw new \InvalidArgumentException('请填写直播使用说明');
        if (function_exists('mb_strlen') ? mb_strlen($description, 'UTF-8') > 500 : strlen($description) > 1500) {
            throw new \InvalidArgumentException('申请描述不能超过500字');
        }
        $id = Db::table('live_permission_applications')->insertGetId([
            'user_id' => $userPk,
            'description' => mb_substr($description, 0, 500),
            'status' => 'pending',
            'created_at' => date('Y-m-d H:i:s'),
        ]);
        return self::format(Db::table('live_permission_applications')->where('id', $id)->find());
    }

    public static function myList(int $userPk, int $page = 1, int $pageSize = 20)
    {
        return Db::table('live_permission_applications')->where('user_id', $userPk)
            ->order('id', 'desc')->paginate($pageSize, false, ['page' => $page]);
    }

    public static function adminList(array $filters, int $page = 1, int $pageSize = 20)
    {
        $query = Db::name('live_permission_applications')->alias('a')
            ->leftJoin('users u', 'u.id = a.user_id')
            ->field('a.*,u.user_id as openim_id,u.username,u.nickname,u.email');
        $status = trim((string)($filters['status'] ?? ''));
        if (in_array($status, ['pending', 'approved', 'rejected', 'revoked'], true)) $query->where('a.status', $status);
        $keyword = trim((string)($filters['keyword'] ?? ''));
        if ($keyword !== '') $query->where(function ($w) use ($keyword) {
            $like = "%{$keyword}%";
            $w->whereLike('u.username', $like)->whereOrLike('u.user_id', $like)
                ->whereOrLike('u.nickname', $like)->whereOrLike('u.email', $like);
        });
        return $query->orderRaw("FIELD(a.status,'pending','approved','rejected','revoked')")
            ->order('a.id', 'desc')->paginate($pageSize, false, ['page' => $page]);
    }

    public static function review(int $id, string $status, int $adminId, string $remark = ''): array
    {
        if (!in_array($status, ['approved', 'rejected', 'revoked'], true)) throw new \InvalidArgumentException('审核状态无效');
        $row = Db::table('live_permission_applications')->where('id', $id)->find();
        if (!$row) throw new \InvalidArgumentException('直播申请不存在');
        $now = date('Y-m-d H:i:s');
        $remark = mb_substr(trim($remark), 0, 255);
        if ($status === 'revoked') {
            if ($row['status'] !== 'approved') throw new \InvalidArgumentException('只能收回已通过的直播权限');
            Db::table('live_permission_applications')
                ->where(['user_id' => $row['user_id'], 'status' => 'approved'])
                ->update([
                    'status' => 'revoked',
                    'admin_id' => $adminId,
                    'admin_remark' => $remark,
                    'reviewed_at' => $now,
                ]);
            $user = Db::table('users')->where('id', $row['user_id'])->find();
            if ($user) {
                LiveInteractionService::stopByCreator((string)$user['user_id']);
                RealtimeEventService::publishUser((string)$user['user_id'], 'live.permission_changed', [
                    'application_id' => (string)$id, 'status' => 'revoked', 'can_start' => false,
                ]);
            }
            return self::format(Db::table('live_permission_applications')->where('id', $id)->find());
        }
        if ($row['status'] !== 'pending') throw new \InvalidArgumentException('该直播申请已处理');
        Db::table('live_permission_applications')->where('id', $id)->update([
            'status' => $status, 'admin_id' => $adminId,
            'admin_remark' => $remark,
            'reviewed_at' => $now,
        ]);
        $user = Db::table('users')->where('id', $row['user_id'])->find();
        if ($user) RealtimeEventService::publishUser((string)$user['user_id'], 'live.permission_changed', [
            'application_id' => (string)$id, 'status' => $status, 'can_start' => $status === 'approved',
        ]);
        return self::format(Db::table('live_permission_applications')->where('id', $id)->find());
    }

    public static function format(?array $row): array
    {
        if (!$row) return [];
        return [
            'id' => (int)$row['id'], 'user_id' => (int)$row['user_id'],
            'description' => (string)$row['description'], 'status' => (string)$row['status'],
            'admin_remark' => (string)($row['admin_remark'] ?? ''),
            'created_at' => $row['created_at'] ?? null, 'reviewed_at' => $row['reviewed_at'] ?? null,
        ];
    }
}
