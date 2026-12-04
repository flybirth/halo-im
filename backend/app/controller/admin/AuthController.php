<?php

namespace app\controller\admin;

use app\attribute\RequirePermission;
use app\config\Permission;
use app\service\AdminAuthService;
use think\Request;
use think\facade\Db;
use think\facade\Log;

class AuthController
{
    public function login(Request $request)
    {
        try {
            AdminAuthService::assertLoginRate($request->ip());
            $username = $request->post('username');
            $password = $request->post('password');

            if (!$username || !$password) {
                return json(['code' => 1001, 'msg' => '用户名和密码必填']);
            }

            $result = AdminAuthService::login($username, $password, $request->ip(), (string)$request->header('User-Agent'));
            return json(['code' => 0, 'msg' => '登录成功', 'data' => $result]);
        } catch (\Exception $e) {
            Log::error('Admin login error: ' . $e->getMessage());
            return json(['code' => 401, 'msg' => $e->getMessage()], 401);
        }
    }

    public function logout(Request $request)
    {
        AdminAuthService::logout((int)$request->admin_id, (string)($request->admin_session_id ?? ''));
        return json(['code' => 0, 'msg' => '已安全退出']);
    }

    public function profile(Request $request)
    {
        try {
            $admin = AdminAuthService::getProfile($request->admin_id);
            return json(['code' => 0, 'msg' => 'Success', 'data' => $admin]);
        } catch (\Exception $e) {
            return json(['code' => 500, 'msg' => $e->getMessage()]);
        }
    }

    public function changePassword(Request $request)
    {
        try {
            $oldPassword = $request->post('old_password');
            $newPassword = $request->post('new_password');

            if (!$oldPassword || !$newPassword) {
                return json(['code' => 1001, 'msg' => '旧密码和新密码必填']);
            }
            AdminAuthService::changePassword($request->admin_id, $oldPassword, $newPassword);
            return json(['code' => 0, 'msg' => '密码修改成功']);
        } catch (\Exception $e) {
            return json(['code' => 500, 'msg' => $e->getMessage()]);
        }
    }

    #[RequirePermission(Permission::SYSTEM_ADMINS)]
    public function adminList(Request $request)
    {
        try {
            $page = $request->get('page', 1);
            $pageSize = $request->get('page_size', 20);
            $list = AdminAuthService::getAdminList($page, $pageSize);
            return json(['code' => 0, 'msg' => 'Success', 'data' => $list]);
        } catch (\Exception $e) {
            return json(['code' => 500, 'msg' => $e->getMessage()]);
        }
    }

    #[RequirePermission(Permission::SYSTEM_ADMINS_EDIT)]
    public function createAdmin(Request $request)
    {
        try {
            $username = $request->post('username');
            $password = $request->post('password');

            if (!$username || !$password) {
                return json(['code' => 1001, 'msg' => '用户名和密码必填']);
            }
            $roleIds = array_map('intval', (array)$request->post('role_ids', []));
            if ((int)$request->admin_role !== 1 && in_array(1, $roleIds, true)) {
                return json(['code' => 403, 'msg' => '只有超级管理员可以授予超级管理员角色'], 403);
            }
            $admin = AdminAuthService::createAdmin($request->post());
            return json(['code' => 0, 'msg' => '创建成功', 'data' => $admin]);
        } catch (\Exception $e) {
            return json(['code' => 500, 'msg' => $e->getMessage()]);
        }
    }

    #[RequirePermission(Permission::SYSTEM_ADMINS_EDIT)]
    public function updateAdmin(Request $request)
    {
        try {
            $id = $request->post('id');
            if (!$id) {
                return json(['code' => 1001, 'msg' => '缺少管理员ID']);
            }

            $target = Db::table('admins')->where('id', (int)$id)->find();
            if ($target && (int)$target['role'] === 1 && (int)$request->admin_role !== 1) {
                return json(['code' => 403, 'msg' => '只有超级管理员可以修改超级管理员账号'], 403);
            }
            $roleIds = array_map('intval', (array)$request->post('role_ids', []));
            if ((int)$request->admin_role !== 1 && in_array(1, $roleIds, true)) {
                return json(['code' => 403, 'msg' => '只有超级管理员可以授予超级管理员角色'], 403);
            }

            $admin = AdminAuthService::updateAdmin($id, $request->post(), (int)$request->admin_id);
            return json(['code' => 0, 'msg' => '更新成功', 'data' => $admin]);
        } catch (\Exception $e) {
            return json(['code' => 500, 'msg' => $e->getMessage()]);
        }
    }

    #[RequirePermission(Permission::SYSTEM_ADMINS_EDIT)]
    public function deleteAdmin(Request $request)
    {
        try {
            $id = $request->post('id');
            if (!$id) {
                return json(['code' => 1001, 'msg' => '缺少管理员ID']);
            }
            $target = Db::table('admins')->where('id', (int)$id)->find();
            if ($target && (int)$target['role'] === 1 && (int)$request->admin_role !== 1) {
                return json(['code' => 403, 'msg' => '只有超级管理员可以删除超级管理员账号'], 403);
            }

            AdminAuthService::deleteAdmin($id, $request->admin_id);
            return json(['code' => 0, 'msg' => '删除成功']);
        } catch (\Exception $e) {
            return json(['code' => 500, 'msg' => $e->getMessage()]);
        }
    }
}
