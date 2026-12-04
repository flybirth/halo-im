<?php

namespace app\middleware;

use app\attribute\RequirePermission;
use app\service\PermissionService;
use think\Request;
use ReflectionMethod;

class CheckPermissionAttribute
{
    public function handle(Request $request, \Closure $next)
    {
        // 获取当前路由对应的控制器和方法
        $route = $request->route();
        if (!$route) {
            return $next($request);
        }

        $controller = $route->getController();
        $action = $route->getAction();

        if (!$controller || !$action) {
            return $next($request);
        }

        try {
            $reflection = new ReflectionMethod($controller, $action);
            $attributes = $reflection->getAttributes(RequirePermission::class);

            foreach ($attributes as $attribute) {
                $permission = $attribute->newInstance();
                if (!PermissionService::checkPermissionCode($request->admin_id, $permission->permission)) {
                    return json(['code' => 403, 'msg' => '无权限访问']);
                }
            }
        } catch (\Exception $e) {
            // 反射失败时拒绝访问（fail-close）
            \think\facade\Log::error('CheckPermission reflection error: ' . $e->getMessage());
            return json(['code' => 403, 'msg' => '权限验证失败']);
        }

        return $next($request);
    }
}
