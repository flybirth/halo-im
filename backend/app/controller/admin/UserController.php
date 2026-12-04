<?php

namespace app\controller\admin;

use app\attribute\RequirePermission;
use app\config\Permission;
use app\service\AdminUserService;
use app\service\ProjectScope;
use think\Request;
use think\facade\Log;

class UserController
{
    #[RequirePermission(Permission::USER_VIEW)]
    public function list(Request $request)
    {
        try {
            $filters = [
                'keyword' => $request->get('keyword'),
                'status' => $request->get('status'),
                'start_date' => $request->get('start_date'),
                'end_date' => $request->get('end_date'),
            ];
            $page = $request->get('page', 1);
            $pageSize = $request->get('page_size', 20);

            $list = AdminUserService::getList($filters, $page, $pageSize, ProjectScope::fromAdmin($request));
            return json(['code' => 0, 'msg' => 'Success', 'data' => $list]);
        } catch (\Exception $e) {
            Log::error('Admin user list error: ' . $e->getMessage());
            return json(['code' => 500, 'msg' => $e->getMessage()]);
        }
    }

    #[RequirePermission(Permission::USER_VIEW)]
    public function detail(Request $request)
    {
        try {
            $userId = $request->get('user_id');
            if (!$userId) {
                return json(['code' => 1001, 'msg' => '缺少user_id']);
            }
            $detail = AdminUserService::getDetail($userId, ProjectScope::fromAdmin($request));
            return json(['code' => 0, 'msg' => 'Success', 'data' => $detail]);
        } catch (\Exception $e) {
            Log::error('Admin user detail error: ' . $e->getMessage());
            return json(['code' => 500, 'msg' => $e->getMessage()]);
        }
    }

    #[RequirePermission(Permission::USER_VIEW)]
    public function friends(Request $request)
    {
        try {
            $userId = (int)$request->get('user_id', 0);
            if ($userId < 1) return json(['code' => 1001, 'msg' => '缺少user_id']);
            $list = AdminUserService::getFriends($userId, (int)$request->get('page', 1), (int)$request->get('page_size', 20), ProjectScope::fromAdmin($request));
            return json(['code' => 0, 'msg' => 'Success', 'data' => $list]);
        } catch (\Throwable $e) {
            Log::error('Admin user friends error: ' . $e->getMessage());
            return json(['code' => 500, 'msg' => $e->getMessage()]);
        }
    }

    #[RequirePermission(Permission::USER_VIEW)]
    public function blacklist(Request $request)
    {
        try {
            $userId = (int)$request->get('user_id', 0);
            if ($userId < 1) return json(['code' => 1001, 'msg' => '缺少user_id']);
            $list = AdminUserService::getBlacklist($userId, (int)$request->get('page', 1), (int)$request->get('page_size', 20), ProjectScope::fromAdmin($request));
            return json(['code' => 0, 'msg' => 'Success', 'data' => $list]);
        } catch (\Throwable $e) {
            Log::error('Admin user blacklist error: ' . $e->getMessage());
            return json(['code' => 500, 'msg' => $e->getMessage()]);
        }
    }

    #[RequirePermission(Permission::USER_EDIT)]
    public function update(Request $request)
    {
        try {
            $userId = $request->post('user_id');
            if (!$userId) {
                return json(['code' => 1001, 'msg' => '缺少user_id']);
            }
            AdminUserService::update($userId, $request->post(), ProjectScope::fromAdmin($request));
            return json(['code' => 0, 'msg' => '更新成功']);
        } catch (\Exception $e) {
            Log::error('Admin user update error: ' . $e->getMessage());
            return json(['code' => 500, 'msg' => $e->getMessage()]);
        }
    }

    #[RequirePermission(Permission::USER_EDIT)]
    public function setStatus(Request $request)
    {
        try {
            $userId = $request->post('user_id');
            $status = $request->post('status');
            if (!$userId || $status === null) {
                return json(['code' => 1001, 'msg' => '参数不完整']);
            }
            AdminUserService::setStatus($userId, $status, $request->post(), (int)$request->admin_id, ProjectScope::fromAdmin($request));
            return json(['code' => 0, 'msg' => '状态更新成功']);
        } catch (\Exception $e) {
            Log::error('Admin user setStatus error: ' . $e->getMessage());
            return json(['code' => 500, 'msg' => $e->getMessage()]);
        }
    }

    #[RequirePermission(Permission::USER_BAN)]
    public function ban(Request $request)
    {
        return $this->changeStatus($request, 0);
    }

    #[RequirePermission(Permission::USER_UNBAN)]
    public function unban(Request $request)
    {
        return $this->changeStatus($request, 1);
    }

    #[RequirePermission(Permission::USER_EDIT)]
    public function changePassword(Request $request)
    {
        try {
            $userId = (int)$request->post('user_id', 0);
            $password = (string)$request->post('new_password', '');
            if ($userId < 1) {
                return json(['code' => 1001, 'msg' => '缺少user_id']);
            }
            AdminUserService::changePassword($userId, $password, (int)$request->admin_id, ProjectScope::fromAdmin($request));
            return json(['code' => 0, 'msg' => '密码已更新，用户需重新登录']);
        } catch (\Throwable $e) {
            Log::error('Admin user change password error: ' . $e->getMessage());
            return json(['code' => 500, 'msg' => $e->getMessage()]);
        }
    }

    #[RequirePermission(Permission::USER_FORCE_LOGOUT)]
    public function forceLogout(Request $request)
    {
        try {
            $userId = (int)$request->post('user_id', 0);
            $reason = trim((string)$request->post('reason', ''));
            if ($userId < 1 || $reason === '') return json(['code' => 1001, 'msg' => '用户和操作原因必填']);
            AdminUserService::forceLogout($userId, $reason, (int)$request->admin_id, ProjectScope::fromAdmin($request));
            return json(['code' => 0, 'msg' => '用户已强制下线']);
        } catch (\Throwable $e) {
            Log::error('Admin user force logout error: ' . $e->getMessage());
            return json(['code' => 500, 'msg' => $e->getMessage()]);
        }
    }

    private function changeStatus(Request $request, int $status)
    {
        try {
            $userId = (int)$request->post('user_id', 0);
            $reason = trim((string)$request->post($status === 0 ? 'ban_reason' : 'reason', ''));
            if ($userId < 1 || $reason === '') return json(['code' => 1001, 'msg' => '用户和操作原因必填']);
            $data = $request->post();
            if ($status === 1) $data['reason'] = $reason;
            AdminUserService::setStatus($userId, $status, $data, (int)$request->admin_id, ProjectScope::fromAdmin($request));
            return json(['code' => 0, 'msg' => $status === 0 ? '封禁成功' : '解封成功']);
        } catch (\Throwable $e) {
            Log::error('Admin user status action error: ' . $e->getMessage());
            return json(['code' => 500, 'msg' => $e->getMessage()]);
        }
    }

    #[RequirePermission(Permission::USER_DELETE)]
    public function delete(Request $request)
    {
        try {
            $userId = $request->post('user_id');
            if (!$userId) {
                return json(['code' => 1001, 'msg' => '缺少user_id']);
            }
            AdminUserService::delete($userId, ProjectScope::fromAdmin($request));
            return json(['code' => 0, 'msg' => '删除成功']);
        } catch (\Exception $e) {
            Log::error('Admin user delete error: ' . $e->getMessage());
            return json(['code' => 500, 'msg' => $e->getMessage()]);
        }
    }

    #[RequirePermission(Permission::USER_VIEW)]
    public function stats(Request $request)
    {
        try {
            $stats = AdminUserService::getStats(ProjectScope::fromAdmin($request));
            return json(['code' => 0, 'msg' => 'Success', 'data' => $stats]);
        } catch (\Exception $e) {
            Log::error('Admin user stats error: ' . $e->getMessage());
            return json(['code' => 500, 'msg' => $e->getMessage()]);
        }
    }
}
