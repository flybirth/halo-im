<?php

namespace app\service;

use think\facade\Db;

class AdminInviteService
{
    public static function codes(array $filters, int $page, int $pageSize)
    {
        $query = Db::table('invite_codes')->alias('ic')
            ->join('users u', 'u.id=ic.owner_user_id')
            ->field('ic.*,u.user_id as owner_im_id,u.username as owner_username,u.nickname as owner_nickname,u.phone as owner_phone,u.registration_no as owner_registration_no');
        if (!empty($filters['keyword'])) {
            $keyword = trim((string)$filters['keyword']);
            $query->where(function ($q) use ($keyword) {
                $q->where('ic.code', 'like', "%{$keyword}%")
                    ->whereOr('u.username', 'like', "%{$keyword}%")
                    ->whereOr('u.nickname', 'like', "%{$keyword}%")
                    ->whereOr('u.phone', 'like', "%{$keyword}%")
                    ->whereOr('u.registration_no', 'like', "%{$keyword}%");
            });
        }
        if ($filters['status'] !== '' && $filters['status'] !== null) $query->where('ic.status', (int)$filters['status']);
        if (!empty($filters['type'])) $query->where('ic.type', $filters['type']);
        return $query->order('ic.id', 'desc')->paginate($pageSize, false, ['page' => $page]);
    }

    public static function setStatus(int $id, bool $enabled, string $reason, int $adminId): void
    {
        $code = Db::table('invite_codes')->where('id', $id)->find();
        if (!$code) throw new \Exception('邀请码不存在');
        if (!$enabled && $code['type'] === 'root') throw new \Exception('顶级邀请码受保护，不能停用');
        if (!$enabled && trim($reason) === '') throw new \InvalidArgumentException('请填写停用原因');
        Db::table('invite_codes')->where('id', $id)->update([
            'status' => $enabled ? 1 : 0,
            'disabled_reason' => $enabled ? null : mb_substr(trim($reason), 0, 255),
            'updated_at' => date('Y-m-d H:i:s'),
        ]);
    }

    public static function relations(array $filters, int $page, int $pageSize)
    {
        $query = Db::table('user_invitations')->alias('ui')
            ->join('users inviter', 'inviter.id=ui.inviter_id')
            ->join('users invitee', 'invitee.id=ui.invitee_id')
            ->field('ui.id,ui.invite_code,ui.created_at,inviter.id as inviter_id,inviter.user_id as inviter_im_id,inviter.username as inviter_username,inviter.nickname as inviter_nickname,invitee.id as invitee_id,invitee.user_id as invitee_im_id,invitee.username as invitee_username,invitee.nickname as invitee_nickname,invitee.status as invitee_status');
        if (!empty($filters['keyword'])) {
            $keyword = trim((string)$filters['keyword']);
            $query->where(function ($q) use ($keyword) {
                $q->where('ui.invite_code', 'like', "%{$keyword}%")
                    ->whereOr('inviter.username', 'like', "%{$keyword}%")
                    ->whereOr('invitee.username', 'like', "%{$keyword}%")
                    ->whereOr('inviter.nickname', 'like', "%{$keyword}%")
                    ->whereOr('invitee.nickname', 'like', "%{$keyword}%");
            });
        }
        if (!empty($filters['inviter_id'])) $query->where('ui.inviter_id', (int)$filters['inviter_id']);
        return $query->order('ui.id', 'desc')->paginate($pageSize, false, ['page' => $page]);
    }

    public static function stats(): array
    {
        return [
            'total' => Db::table('invite_codes')->count(),
            'enabled' => Db::table('invite_codes')->where('status', 1)->count(),
            'disabled' => Db::table('invite_codes')->where('status', 0)->count(),
            'relations' => Db::table('user_invitations')->count(),
            'today_relations' => Db::table('user_invitations')->where('created_at', '>=', date('Y-m-d'))->count(),
        ];
    }
}
