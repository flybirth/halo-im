<?php

namespace app\middleware;

use think\Request;
use think\facade\Db;

class CheckMenuPermission
{
    public function handle(Request $request, \Closure $next)
    {
        $adminId = $request->admin_id;
        $path = $request->path();

        // 获取管理员的菜单权限
        $hasPermission = Db::table('role_menus')
            ->join('admin_roles', 'admin_roles.role_id = role_menus.role_id')
            ->join('menus', 'menus.id = role_menus.menu_id')
            ->where('admin_roles.admin_id', $adminId)
            ->where('menus.path', '/' . $path)
            ->find();

        if (!$hasPermission) {
            return json(['code' => 403, 'msg' => '无权限访问']);
        }

        return $next($request);
    }
}
