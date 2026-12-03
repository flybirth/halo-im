<?php

namespace app\middleware;

use think\Request;
use think\Response;

class SuperAdminOnly
{
    public function handle(Request $request, \Closure $next): Response
    {
        if ($request->admin_role != 1) {
            return json(['code' => 403, 'msg' => '权限不足，仅超级管理员可操作'], 403);
        }

        return $next($request);
    }
}
