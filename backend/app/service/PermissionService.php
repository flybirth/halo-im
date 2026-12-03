<?php

namespace app\service;

use think\facade\Db;

class PermissionService
{
    /**
     * 检查管理员是否有某个菜单权限
     */
    public static function checkMenuPermission($adminId, $path)
    {
        return Db::table('role_menus')
            ->join('admin_roles', 'admin_roles.role_id = role_menus.role_id')
            ->join('menus', 'menus.id = role_menus.menu_id')
            ->where('admin_roles.admin_id', $adminId)
            ->where('menus.path', $path)
            ->find();
    }

    /**
     * 检查管理员是否有某个权限代码
     */
    public static function checkPermissionCode($adminId, $permissionCode)
    {
        $admin = Db::table('admins')->where('id', $adminId)->find();
        if ($admin && (int)$admin['role'] === 1) return true;

        return Db::table('permissions')
            ->join('role_permissions', 'role_permissions.permission_id = permissions.id')
            ->join('admin_roles', 'admin_roles.role_id = role_permissions.role_id')
            ->where('admin_roles.admin_id', $adminId)
            ->where('permissions.code', $permissionCode)
            ->find();
    }

    /**
     * 获取管理员的所有权限代码
     */
    public static function getAdminPermissions($adminId)
    {
        return Db::table('permissions')
            ->join('role_permissions', 'role_permissions.permission_id = permissions.id')
            ->join('admin_roles', 'admin_roles.role_id = role_permissions.role_id')
            ->where('admin_roles.admin_id', $adminId)
            ->distinct(true)
            ->column('permissions.code');
    }
}
