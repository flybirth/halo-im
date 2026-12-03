<?php

namespace app\controller\admin;

use app\attribute\RequirePermission;
use app\config\Permission;
use app\service\AdminInviteService;
use think\Request;

class InviteController
{
    #[RequirePermission(Permission::INVITE_VIEW)]
    public function list(Request $request)
    {
        try {
            return json(['code' => 0, 'msg' => 'Success', 'data' => AdminInviteService::codes([
                'keyword' => $request->get('keyword', ''), 'status' => $request->get('status', ''), 'type' => $request->get('type', ''),
            ], (int)$request->get('page', 1), (int)$request->get('page_size', 20))]);
        } catch (\Throwable $e) { return json(['code' => 500, 'msg' => $e->getMessage()]); }
    }

    #[RequirePermission(Permission::INVITE_VIEW)]
    public function relations(Request $request)
    {
        try {
            return json(['code' => 0, 'msg' => 'Success', 'data' => AdminInviteService::relations([
                'keyword' => $request->get('keyword', ''), 'inviter_id' => $request->get('inviter_id', ''),
            ], (int)$request->get('page', 1), (int)$request->get('page_size', 20))]);
        } catch (\Throwable $e) { return json(['code' => 500, 'msg' => $e->getMessage()]); }
    }

    #[RequirePermission(Permission::INVITE_VIEW)]
    public function stats(Request $request)
    {
        return json(['code' => 0, 'msg' => 'Success', 'data' => AdminInviteService::stats()]);
    }

    #[RequirePermission(Permission::INVITE_MANAGE)]
    public function enable(Request $request) { return $this->changeStatus($request, true); }

    #[RequirePermission(Permission::INVITE_MANAGE)]
    public function disable(Request $request) { return $this->changeStatus($request, false); }

    private function changeStatus(Request $request, bool $enabled)
    {
        try {
            AdminInviteService::setStatus((int)$request->post('id', 0), $enabled, (string)$request->post('reason', ''), (int)$request->admin_id);
            return json(['code' => 0, 'msg' => $enabled ? '邀请码已启用' : '邀请码已停用']);
        } catch (\Throwable $e) { return json(['code' => 500, 'msg' => $e->getMessage()]); }
    }
}
