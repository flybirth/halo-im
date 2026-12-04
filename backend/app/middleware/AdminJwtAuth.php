<?php

namespace app\middleware;

use app\service\JwtService;
use think\facade\Db;
use think\Request;
use think\Response;

class AdminJwtAuth
{
    public function handle(Request $request, \Closure $next): Response
    {
        $token = $request->header('Authorization');

        if (!$token) {
            return json(['code' => 401, 'msg' => '未登录，请先登录'], 401);
        }

        if (strpos($token, 'Bearer ') === 0) {
            $token = substr($token, 7);
        }

        $data = JwtService::adminDecode($token);
        if (!$data || !isset($data->admin_id)) {
            return json(['code' => 401, 'msg' => 'Token无效或已过期'], 401);
        }

        $admin = Db::table('admins')->where('id', (int)$data->admin_id)->find();
        if (!$admin || (int)$admin['status'] !== 1) {
            return json(['code' => 401, 'msg' => '管理员账号已停用或不存在'], 401);
        }

        if ((int)($data->token_version ?? -1) !== (int)($admin['token_version'] ?? 0)) {
            return json(['code' => 401, 'msg' => '管理员会话已失效'], 401);
        }
        $sessionId = trim((string)($data->session_id ?? ''));
        $session = $sessionId === '' ? null : Db::table('admin_sessions')
            ->where('id', $sessionId)
            ->where('admin_id', (int)$admin['id'])
            ->where('token_hash', hash('sha256', $token))
            ->find();
        if (!$session || !empty($session['revoked_at']) || strtotime((string)$session['expires_at']) <= time()) {
            return json(['code' => 401, 'msg' => '管理员会话已退出或过期'], 401);
        }

        $request->admin_id = (int)$admin['id'];
        $request->admin_role = (int)$admin['role'];
        $request->admin_username = (string)$admin['username'];
        $request->admin_session_id = $sessionId;
        if ((int)$admin['role'] === 1) {
            $request->admin_project_id = null;
        } else {
            $request->admin_project_id = isset($admin['project_id']) && $admin['project_id'] !== null
                ? (int)$admin['project_id']
                : 0;
        }

        return $next($request);
    }
}
