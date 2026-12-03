<?php

namespace app\controller\admin;

use app\attribute\RequirePermission;
use app\config\Permission;
use app\model\Role;
use think\Request;
use think\facade\Db;

class RoleController
{
    /**
     * 获取所有角色
     */
    #[RequirePermission(Permission::SYSTEM_ADMINS)]
    public function list(Request $request)
    {
        try {
            $roles = Role::select();
            return json(['code' => 0, 'msg' => 'Success', 'data' => $roles]);
        } catch (\Exception $e) {
            return json(['code' => 500, 'msg' => $e->getMessage()]);
        }
    }

    /**
     * 创建角色
     */
    #[RequirePermission(Permission::SYSTEM_ADMINS_EDIT)]
    public function create(Request $request)
    {
        try {
            $name = trim((string)$request->post('name', ''));
            $description = trim((string)$request->post('description', ''));

            if ($name === '' || mb_strlen($name) > 100) {
                return json(['code' => 1001, 'msg' => '角色名称必填']);
            }
            if (mb_strlen($description) > 255) return json(['code' => 1001, 'msg' => '角色说明不能超过255个字符']);

            $exists = Role::where('name', $name)->find();
            if ($exists) {
                return json(['code' => 1101, 'msg' => '角色已存在']);
            }

            $role = Role::create([
                'name' => $name,
                'description' => $description
            ]);

            return json(['code' => 0, 'msg' => '创建成功', 'data' => $role]);
        } catch (\Exception $e) {
            return json(['code' => 500, 'msg' => $e->getMessage()]);
        }
    }

    /**
     * 更新角色
     */
    #[RequirePermission(Permission::SYSTEM_ADMINS_EDIT)]
    public function update(Request $request)
    {
        try {
            $id = $request->post('id');
            $name = trim((string)$request->post('name', ''));
            $description = trim((string)$request->post('description', ''));

            if (!$id) {
                return json(['code' => 1001, 'msg' => '缺少id']);
            }
            if ((int)$id === 1) return json(['code' => 1001, 'msg' => '超级管理员是系统保护角色']);
            if ($name === '' || mb_strlen($name) > 100) return json(['code' => 1001, 'msg' => '角色名称必填']);
            if (mb_strlen($description) > 255) return json(['code' => 1001, 'msg' => '角色说明不能超过255个字符']);

            $role = Role::find($id);
            if (!$role) {
                return json(['code' => 1101, 'msg' => '角色不存在']);
            }
            if (Role::where('name', $name)->where('id', '<>', (int)$id)->find()) {
                return json(['code' => 1101, 'msg' => '角色名称已存在']);
            }

            $role->name = $name;
            $role->description = $description;
            $role->save();

            return json(['code' => 0, 'msg' => '更新成功']);
        } catch (\Exception $e) {
            return json(['code' => 500, 'msg' => $e->getMessage()]);
        }
    }

    /**
     * 删除角色
     */
    #[RequirePermission(Permission::SYSTEM_ADMINS_EDIT)]
    public function delete(Request $request)
    {
        try {
            $id = $request->post('id');

            if (!$id) {
                return json(['code' => 1001, 'msg' => '缺少id']);
            }
            if ((int)$id === 1) return json(['code' => 1001, 'msg' => '超级管理员是系统保护角色']);
            if (Db::table('admin_roles')->where('role_id', (int)$id)->count() > 0) {
                return json(['code' => 1001, 'msg' => '该角色仍绑定管理员，不能删除']);
            }

            Role::destroy($id);
            return json(['code' => 0, 'msg' => '删除成功']);
        } catch (\Exception $e) {
            return json(['code' => 500, 'msg' => $e->getMessage()]);
        }
    }
}
