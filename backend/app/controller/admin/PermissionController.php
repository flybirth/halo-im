<?php

namespace app\controller\admin;

use app\attribute\RequirePermission;
use app\config\Permission;
use app\model\Menu;
use app\model\RoleMenu;
use think\Request;
use think\facade\Db;

class PermissionController
{
    /**
     * 获取角色的菜单权限树
     */
    #[RequirePermission(Permission::SYSTEM_ADMINS)]
    public function getRoleMenuTree(Request $request)
    {
        try {
            $roleId = $request->get('role_id');
            if (!$roleId) {
                return json(['code' => 1001, 'msg' => '缺少role_id']);
            }

            // 获取所有菜单
            $menus = Menu::order('sort')->select();

            // 获取该角色拥有的菜单ID
            $roleMenuIds = RoleMenu::where('role_id', $roleId)
                ->column('menu_id');

            // 构建树形结构
            $menuMap = [];
            foreach ($menus as $menu) {
                $item = [
                    'id' => $menu->id,
                    'name' => $menu->name,
                    'path' => $menu->path,
                    'icon' => $menu->icon,
                    'is_dir' => $menu->is_dir,
                    'parent_id' => $menu->parent_id ?? 0,
                    'checked' => in_array($menu->id, $roleMenuIds),
                    'children' => []
                ];
                $menuMap[$menu->id] = $item;
            }

            $tree = [];
            foreach ($menuMap as $id => $item) {
                if ($item['parent_id'] == 0) {
                    $tree[] = &$menuMap[$id];
                } else {
                    if (isset($menuMap[$item['parent_id']])) {
                        $menuMap[$item['parent_id']]['children'][] = &$menuMap[$id];
                    }
                }
            }

            return json(['code' => 0, 'msg' => 'Success', 'data' => $tree]);
        } catch (\Exception $e) {
            return json(['code' => 500, 'msg' => $e->getMessage()]);
        }
    }

    /**
     * 保存角色菜单权限
     */
    #[RequirePermission(Permission::SYSTEM_ADMINS_EDIT)]
    public function saveRoleMenus(Request $request)
    {
        try {
            $roleId = (int)$request->post('role_id', 0);
            $menuIds = array_values(array_unique(array_filter(array_map('intval', (array)$request->post('menu_ids', [])), fn($id) => $id > 0)));

            if (!$roleId) {
                return json(['code' => 1001, 'msg' => '缺少role_id']);
            }
            if ($roleId === 1) return json(['code' => 1001, 'msg' => '超级管理员固定拥有全部菜单']);
            if (!Db::table('roles')->where('id', $roleId)->find()) return json(['code' => 1001, 'msg' => '角色不存在']);

            Db::startTrans();

            // 删除该角色的所有菜单权限
            RoleMenu::where('role_id', $roleId)->delete();

            // 添加新的菜单权限
            foreach ($menuIds as $menuId) {
                if (!Db::table('menus')->where('id', $menuId)->find()) continue;
                RoleMenu::create([
                    'role_id' => $roleId,
                    'menu_id' => $menuId
                ]);
            }

            $adminIds = Db::table('admin_roles')->where('role_id', $roleId)->column('admin_id');
            if ($adminIds) {
                Db::table('admins')->whereIn('id', $adminIds)->inc('token_version')->update();
                Db::table('admin_sessions')->whereIn('admin_id', $adminIds)->whereNull('revoked_at')->update(['revoked_at' => date('Y-m-d H:i:s')]);
            }

            Db::commit();
            return json(['code' => 0, 'msg' => '保存成功']);
        } catch (\Exception $e) {
            Db::rollback();
            return json(['code' => 500, 'msg' => $e->getMessage()]);
        }
    }

    #[RequirePermission(Permission::SYSTEM_ADMINS)]
    public function getRolePermissions(Request $request)
    {
        $roleId = (int)$request->get('role_id', 0);
        if ($roleId < 1) return json(['code' => 1001, 'msg' => '缺少 role_id']);
        $selected = Db::table('role_permissions')->where('role_id', $roleId)->column('permission_id');
        $rows = Db::table('permissions')->alias('p')->leftJoin('menus m', 'm.id=p.menu_id')
            ->field('p.id,p.name,p.code,p.menu_id,m.name as menu_name,m.path as menu_path')
            ->order('m.sort', 'asc')->order('p.id', 'asc')->select()->toArray();
        foreach ($rows as &$row) $row['checked'] = in_array($row['id'], $selected);
        return json(['code' => 0, 'msg' => 'Success', 'data' => $rows]);
    }

    #[RequirePermission(Permission::SYSTEM_ADMINS_EDIT)]
    public function saveRolePermissions(Request $request)
    {
        $roleId = (int)$request->post('role_id', 0);
        $permissionIds = array_values(array_unique(array_map('intval', (array)$request->post('permission_ids', []))));
        if ($roleId < 1) return json(['code' => 1001, 'msg' => '缺少 role_id']);
        if ($roleId === 1) return json(['code' => 1001, 'msg' => '超级管理员固定拥有全部权限']);
        if (!Db::table('roles')->where('id', $roleId)->find()) return json(['code' => 1001, 'msg' => '角色不存在']);
        Db::transaction(function () use ($roleId, $permissionIds) {
            Db::table('role_permissions')->where('role_id', $roleId)->delete();
            foreach ($permissionIds as $permissionId) {
                if (Db::table('permissions')->where('id', $permissionId)->find()) {
                    Db::table('role_permissions')->insert(['role_id' => $roleId, 'permission_id' => $permissionId]);
                }
            }
            $adminIds = Db::table('admin_roles')->where('role_id', $roleId)->column('admin_id');
            if ($adminIds) {
                Db::table('admins')->whereIn('id', $adminIds)->inc('token_version')->update();
                Db::table('admin_sessions')->whereIn('admin_id', $adminIds)->whereNull('revoked_at')->update(['revoked_at' => date('Y-m-d H:i:s')]);
            }
        });
        return json(['code' => 0, 'msg' => '动作权限已保存，相关管理员需重新登录']);
    }

    /**
     * 获取管理员的菜单列表（用于前端显示侧边栏）
     */
    public function getAdminMenus(Request $request)
    {
        try {
            $adminId = $request->admin_id;

            // 获取管理员的所有角色
            $roleIds = Db::table('admin_roles')
                ->where('admin_id', $adminId)
                ->column('role_id');

            if (empty($roleIds)) {
                return json(['code' => 0, 'msg' => 'Success', 'data' => []]);
            }

            // 获取这些角色拥有的菜单
            $menuIds = Db::table('role_menus')
                ->whereIn('role_id', $roleIds)
                ->distinct()
                ->column('menu_id');

            $menus = Menu::whereIn('id', $menuIds)
                ->order('sort')
                ->select();

            // 构建树形结构
            $tree = [];
            $menuMap = [];

            foreach ($menus as $menu) {
                $item = [
                    'id' => $menu->id,
                    'name' => $menu->name,
                    'path' => $menu->path,
                    'icon' => $menu->icon,
                    'parent_id' => $menu->parent_id ?? 0,
                    'children' => []
                ];
                $menuMap[$menu->id] = $item;
            }

            // 构建树
            foreach ($menuMap as $id => $item) {
                if ($item['parent_id'] == 0) {
                    $tree[] = &$menuMap[$id];
                } else {
                    if (isset($menuMap[$item['parent_id']])) {
                        $menuMap[$item['parent_id']]['children'][] = &$menuMap[$id];
                    }
                }
            }

            return json(['code' => 0, 'msg' => 'Success', 'data' => $tree]);
        } catch (\Exception $e) {
            return json(['code' => 500, 'msg' => $e->getMessage()]);
        }
    }
}
