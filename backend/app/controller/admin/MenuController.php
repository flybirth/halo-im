<?php

namespace app\controller\admin;

use app\attribute\RequirePermission;
use app\config\Permission;
use app\model\Menu;
use app\model\Permission as PermissionModel;
use think\Request;
use think\facade\Db;

class MenuController
{
    /**
     * 获取所有菜单（树形结构）
     */
    #[RequirePermission(Permission::SYSTEM_ADMINS)]
    public function list(Request $request)
    {
        try {
            $menus = Menu::order('sort')->select();

            $menuMap = [];
            foreach ($menus as $menu) {
                $item = $menu->toArray();
                // 获取该菜单下的权限
                $item['permissions'] = PermissionModel::where('menu_id', $menu->id)
                    ->field('id, name, code, menu_id')
                    ->select()
                    ->toArray();
                $item['children'] = [];
                $menuMap[$menu->id] = $item;
            }

            $tree = [];
            foreach ($menuMap as $id => $item) {
                $parentId = $item['parent_id'] ?? 0;
                if ($parentId == 0) {
                    $tree[] = &$menuMap[$id];
                } else {
                    if (isset($menuMap[$parentId])) {
                        $menuMap[$parentId]['children'][] = &$menuMap[$id];
                    }
                }
            }

            return json(['code' => 0, 'msg' => 'Success', 'data' => $tree]);
        } catch (\Exception $e) {
            return json(['code' => 500, 'msg' => $e->getMessage()]);
        }
    }

    /**
     * 创建菜单
     */
    #[RequirePermission(Permission::SYSTEM_ADMINS_EDIT)]
    public function create(Request $request)
    {
        try {
            $name = $request->post('name');
            $path = $request->post('path');

            if (!$name || !$path) {
                return json(['code' => 1001, 'msg' => '菜单名称和路径必填']);
            }

            $exists = Menu::where('path', $path)->find();
            if ($exists) {
                return json(['code' => 1101, 'msg' => '路径已存在']);
            }

            $menu = Menu::create([
                'name' => $name,
                'path' => $path,
                'icon' => $request->post('icon', ''),
                'parent_id' => $request->post('parent_id', 0),
                'is_dir' => $request->post('is_dir', 0),
                'sort' => $request->post('sort', 0),
            ]);

            return json(['code' => 0, 'msg' => '创建成功', 'data' => $menu]);
        } catch (\Exception $e) {
            return json(['code' => 500, 'msg' => $e->getMessage()]);
        }
    }

    /**
     * 更新菜单
     */
    #[RequirePermission(Permission::SYSTEM_ADMINS_EDIT)]
    public function update(Request $request)
    {
        try {
            $id = $request->post('id');
            if (!$id) {
                return json(['code' => 1001, 'msg' => '缺少id']);
            }

            $menu = Menu::find($id);
            if (!$menu) {
                return json(['code' => 1101, 'msg' => '菜单不存在']);
            }

            $path = $request->post('path');
            if ($path && $path !== $menu->path) {
                $exists = Menu::where('path', $path)->where('id', '<>', $id)->find();
                if ($exists) {
                    return json(['code' => 1101, 'msg' => '路径已存在']);
                }
            }

            $menu->name = $request->post('name', $menu->name);
            $menu->path = $path ?: $menu->path;
            $menu->icon = $request->post('icon', $menu->icon);
            $menu->parent_id = $request->post('parent_id', $menu->parent_id);
            $menu->is_dir = $request->post('is_dir', $menu->is_dir);
            $menu->sort = $request->post('sort', $menu->sort);
            $menu->save();

            return json(['code' => 0, 'msg' => '更新成功']);
        } catch (\Exception $e) {
            return json(['code' => 500, 'msg' => $e->getMessage()]);
        }
    }

    /**
     * 删除菜单
     */
    #[RequirePermission(Permission::SYSTEM_ADMINS_EDIT)]
    public function delete(Request $request)
    {
        try {
            $id = $request->post('id');
            if (!$id) {
                return json(['code' => 1001, 'msg' => '缺少id']);
            }

            // 检查是否有子菜单
            $childCount = Menu::where('parent_id', $id)->count();
            if ($childCount > 0) {
                return json(['code' => 1102, 'msg' => '请先删除子菜单']);
            }

            Menu::destroy($id);
            return json(['code' => 0, 'msg' => '删除成功']);
        } catch (\Exception $e) {
            return json(['code' => 500, 'msg' => $e->getMessage()]);
        }
    }

    /**
     * 获取菜单下的权限列表
     */
    #[RequirePermission(Permission::SYSTEM_ADMINS)]
    public function getPermissions(Request $request)
    {
        try {
            $menuId = $request->get('menu_id');
            if (!$menuId) {
                return json(['code' => 1001, 'msg' => '缺少menu_id']);
            }

            $permissions = PermissionModel::where('menu_id', $menuId)
                ->select();

            return json(['code' => 0, 'msg' => 'Success', 'data' => $permissions]);
        } catch (\Exception $e) {
            return json(['code' => 500, 'msg' => $e->getMessage()]);
        }
    }

    /**
     * 创建权限
     */
    #[RequirePermission(Permission::SYSTEM_ADMINS_EDIT)]
    public function createPermission(Request $request)
    {
        try {
            $name = $request->post('name');
            $code = $request->post('code');
            $menuId = $request->post('menu_id');

            if (!$name || !$code || !$menuId) {
                return json(['code' => 1001, 'msg' => '权限名称、代码和菜单ID必填']);
            }

            $exists = PermissionModel::where('code', $code)->find();
            if ($exists) {
                return json(['code' => 1101, 'msg' => '权限代码已存在']);
            }

            $permission = PermissionModel::create([
                'name' => $name,
                'code' => $code,
                'menu_id' => $menuId,
            ]);

            return json(['code' => 0, 'msg' => '创建成功', 'data' => $permission]);
        } catch (\Exception $e) {
            return json(['code' => 500, 'msg' => $e->getMessage()]);
        }
    }

    /**
     * 更新权限
     */
    #[RequirePermission(Permission::SYSTEM_ADMINS_EDIT)]
    public function updatePermission(Request $request)
    {
        try {
            $id = $request->post('id');
            if (!$id) {
                return json(['code' => 1001, 'msg' => '缺少id']);
            }

            $permission = PermissionModel::find($id);
            if (!$permission) {
                return json(['code' => 1101, 'msg' => '权限不存在']);
            }

            $code = $request->post('code');
            if ($code && $code !== $permission->code) {
                $exists = PermissionModel::where('code', $code)->where('id', '<>', $id)->find();
                if ($exists) {
                    return json(['code' => 1101, 'msg' => '权限代码已存在']);
                }
            }

            $permission->name = $request->post('name', $permission->name);
            $permission->code = $code ?: $permission->code;
            $permission->save();

            return json(['code' => 0, 'msg' => '更新成功']);
        } catch (\Exception $e) {
            return json(['code' => 500, 'msg' => $e->getMessage()]);
        }
    }

    /**
     * 删除权限
     */
    #[RequirePermission(Permission::SYSTEM_ADMINS_EDIT)]
    public function deletePermission(Request $request)
    {
        try {
            $id = $request->post('id');
            if (!$id) {
                return json(['code' => 1001, 'msg' => '缺少id']);
            }

            PermissionModel::destroy($id);
            return json(['code' => 0, 'msg' => '删除成功']);
        } catch (\Exception $e) {
            return json(['code' => 500, 'msg' => $e->getMessage()]);
        }
    }
}
