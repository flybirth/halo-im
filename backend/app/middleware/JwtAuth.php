<?php

namespace app\middleware;

use app\model\User;
use app\service\I18nService;
use app\service\JwtService;
use think\facade\Cache;
use think\facade\Db;
use think\Request;
use think\Response;

class JwtAuth
{
    public function handle(Request $request, \Closure $next): Response
    {
        $token = $request->header('Authorization');

        if (!$token) {
            return I18nService::fail($request, 401, 'auth.unauthenticated', [], 401);
        }

        // 支持 "Bearer xxx" 格式
        if (strpos($token, 'Bearer ') === 0) {
            $token = substr($token, 7);
        }

        if (Cache::get(JwtService::revocationCacheKey($token))) {
            return I18nService::fail($request, 401, 'auth.token_invalid', [], 401);
        }

        $payload = JwtService::decodePayload($token);
        $userData = $payload->data ?? null;
        if (!$userData) {
            return I18nService::fail($request, 401, 'auth.token_invalid', [], 401);
        }

        $dbId = $userData->db_id ?? null;
        $userId = (string)($userData->user_id ?? '');
        $user = $dbId ? User::find((int)$dbId) : null;
        if (!$user && $userId !== '') {
            $user = User::where('user_id', $userId)->find();
        }
        if (!$user) {
            return I18nService::fail($request, 401, 'auth.token_invalid', [], 401);
        }

        if ((int)$user->status !== 1) {
            $banExpired = !empty($user->banned_until)
                && strtotime((string)$user->banned_until) <= time();
            if ($banExpired) {
                $user->status = 1;
                $user->ban_reason = null;
                $user->banned_at = null;
                $user->banned_until = null;
                $user->banned_by = null;
                $user->save();
            } else {
                return I18nService::fail($request, 401, 'auth.account_disabled', [], 401);
            }
        }

        // Access tokens are bound to a single persisted session.  Checking
        // revocation here makes a new-device login take effect immediately,
        // instead of waiting for the old JWT to expire.
        $sessionId = (string)($userData->session_id ?? '');
        if ($sessionId === '') {
            return I18nService::fail($request, 401, 'auth.token_invalid', [], 401);
        }
        $session = Db::table('user_auth_sessions')
            ->where('id', $sessionId)
            ->where('user_id', (int)$user->id)
            ->whereNull('revoked_at')
            ->find();
        if (!$session
            || (int)($session['token_version'] ?? -1) !== (int)($user->token_version ?? 0)
            || (!empty($session['expires_at']) && strtotime((string)$session['expires_at']) <= time())) {
            return I18nService::fail($request, 401, 'auth.token_invalid', [], 401);
        }

        // 使用数据库中的最新身份信息，避免昵称、账号或状态变化后继续信任旧 Token 数据。
        $tokenVersion = (int)($userData->token_version ?? 0);
        if ($tokenVersion !== (int)($user->token_version ?? 0)) {
            return I18nService::fail($request, 401, 'auth.token_invalid', [], 401);
        }

        $request->uid = (int)$user->id;
        $request->userId = (string)$user->user_id;
        $request->username = (string)$user->username;
        $request->sessionId = $sessionId;

        return $next($request);
    }
}
