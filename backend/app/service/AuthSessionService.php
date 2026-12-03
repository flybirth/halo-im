<?php

namespace app\service;

use app\model\User;
use think\facade\Db;

class AuthSessionService
{
    private const REFRESH_TTL_SECONDS = 365 * 24 * 3600;

    public static function create(User $user, int $platformId, string $deviceId, string $ip, string $userAgent): array
    {
        $now = date('Y-m-d H:i:s');
        $id = bin2hex(random_bytes(16));
        $refreshToken = self::newRefreshToken($id);
        $expiresAt = date('Y-m-d H:i:s', time() + self::refreshTtl());
        Db::table('user_auth_sessions')->insert([
            'id' => $id,
            'user_id' => (int)$user->id,
            'device_id' => mb_substr(trim($deviceId), 0, 128),
            'platform_id' => $platformId,
            'refresh_token_hash' => self::hashToken($refreshToken),
            'token_version' => (int)($user->token_version ?? 0),
            'expires_at' => $expiresAt,
            'last_used_at' => $now,
            'ip' => mb_substr($ip, 0, 64),
            'user_agent' => mb_substr($userAgent, 0, 500),
            'created_at' => $now,
            'updated_at' => $now,
        ]);
        return self::result($id, $refreshToken, $expiresAt);
    }

    /**
     * Create a login session which is exclusive to this account.  Rotating
     * token_version invalidates every previously issued access token while
     * revoking the persisted sessions prevents old refresh tokens from being
     * used again.  The operation is serialized on the user row so two
     * concurrent logins cannot leave more than one valid session behind.
     */
    public static function createExclusive(User $user, int $platformId, string $deviceId, string $ip, string $userAgent): array
    {
        Db::startTrans();
        try {
            $row = Db::table('users')->where('id', (int)$user->id)->lock(true)->find();
            if (!$row) {
                throw new \InvalidArgumentException('用户不存在');
            }
            $nextVersion = (int)($row['token_version'] ?? 0) + 1;
            $now = date('Y-m-d H:i:s');
            Db::table('users')->where('id', (int)$user->id)->update([
                'token_version' => $nextVersion,
                'updated_at' => $now,
            ]);
            Db::table('user_auth_sessions')->where('user_id', (int)$user->id)->whereNull('revoked_at')->update([
                'revoked_at' => $now,
                'updated_at' => $now,
            ]);

            $id = bin2hex(random_bytes(16));
            $refreshToken = self::newRefreshToken($id);
            $expiresAt = date('Y-m-d H:i:s', time() + self::refreshTtl());
            Db::table('user_auth_sessions')->insert([
                'id' => $id,
                'user_id' => (int)$user->id,
                'device_id' => mb_substr(trim($deviceId), 0, 128),
                'platform_id' => $platformId,
                'refresh_token_hash' => self::hashToken($refreshToken),
                'token_version' => $nextVersion,
                'expires_at' => $expiresAt,
                'last_used_at' => $now,
                'ip' => mb_substr($ip, 0, 64),
                'user_agent' => mb_substr($userAgent, 0, 500),
                'created_at' => $now,
                'updated_at' => $now,
            ]);
            Db::commit();
            $user->token_version = $nextVersion;
            return self::result($id, $refreshToken, $expiresAt);
        } catch (\Throwable $e) {
            Db::rollback();
            throw $e;
        }
    }

    public static function rotate(string $refreshToken, int $platformId, string $deviceId, string $ip, string $userAgent): array
    {
        if ($refreshToken === '') throw new \InvalidArgumentException('刷新凭证不能为空');
        $parts = explode('.', $refreshToken, 2);
        $sessionId = count($parts) === 2 ? $parts[0] : '';
        if (!preg_match('/^[a-f0-9]{32}$/', $sessionId)) throw new \InvalidArgumentException('登录会话已失效');
        $transactionOpen = false;
        Db::startTrans();
        $transactionOpen = true;
        try {
            $session = Db::table('user_auth_sessions')
                ->where('id', $sessionId)
                ->lock(true)
                ->find();
            if (!$session || !empty($session['revoked_at']) || strtotime((string)$session['expires_at']) <= time()) {
                throw new \InvalidArgumentException('登录会话已失效');
            }
            if (!hash_equals((string)$session['refresh_token_hash'], self::hashToken($refreshToken))) {
                $isReusedToken = !empty($session['previous_refresh_token_hash'])
                    && hash_equals((string)$session['previous_refresh_token_hash'], self::hashToken($refreshToken));
                if ($isReusedToken) {
                    self::markRevoked($sessionId);
                    Db::commit();
                    $transactionOpen = false;
                    throw new \InvalidArgumentException('刷新凭证已被重复使用，会话已撤销');
                }
                throw new \InvalidArgumentException('登录会话已失效');
            }
            $user = User::find((int)$session['user_id']);
            if (!$user || (int)$user->status !== 1 || (int)($session['token_version'] ?? -1) !== (int)($user->token_version ?? 0)) {
                throw new \InvalidArgumentException('登录会话已失效');
            }
            if ($deviceId !== '' && $session['device_id'] !== '' && !hash_equals((string)$session['device_id'], $deviceId)) {
                self::markRevoked($sessionId);
                Db::commit();
                $transactionOpen = false;
                throw new \InvalidArgumentException('登录设备不匹配，会话已撤销');
            }

            $nextToken = self::newRefreshToken($sessionId);
            $now = date('Y-m-d H:i:s');
            $expiresAt = date('Y-m-d H:i:s', time() + self::refreshTtl());
            Db::table('user_auth_sessions')->where('id', $session['id'])->update([
                'platform_id' => $platformId,
                'device_id' => mb_substr($deviceId !== '' ? $deviceId : (string)$session['device_id'], 0, 128),
                'previous_refresh_token_hash' => (string)$session['refresh_token_hash'],
                'refresh_token_hash' => self::hashToken($nextToken),
                'expires_at' => $expiresAt,
                'last_used_at' => $now,
                'ip' => mb_substr($ip, 0, 64),
                'user_agent' => mb_substr($userAgent, 0, 500),
                'updated_at' => $now,
            ]);
            Db::commit();
            $transactionOpen = false;
            return array_merge(self::result((string)$session['id'], $nextToken, $expiresAt), ['user' => $user]);
        } catch (\Throwable $e) {
            if ($transactionOpen) Db::rollback();
            throw $e;
        }
    }

    public static function revoke(string $sessionId, int $userId): void
    {
        if ($sessionId === '' || $userId <= 0) return;
        Db::table('user_auth_sessions')
            ->where('id', $sessionId)
            ->where('user_id', $userId)
            ->whereNull('revoked_at')
            ->update(['revoked_at' => date('Y-m-d H:i:s'), 'updated_at' => date('Y-m-d H:i:s')]);
    }

    public static function revokeAll(int $userId): void
    {
        if ($userId <= 0) return;
        Db::table('user_auth_sessions')->where('user_id', $userId)->whereNull('revoked_at')->update([
            'revoked_at' => date('Y-m-d H:i:s'),
            'updated_at' => date('Y-m-d H:i:s'),
        ]);
    }

    public static function refreshTtl(): int
    {
        return max(86400, (int)env('auth.refresh_expire', self::REFRESH_TTL_SECONDS));
    }

    private static function newRefreshToken(string $sessionId): string
    {
        return $sessionId . '.' . bin2hex(random_bytes(48));
    }

    private static function markRevoked(string $sessionId): void
    {
        Db::table('user_auth_sessions')->where('id', $sessionId)->update([
            'revoked_at' => date('Y-m-d H:i:s'),
            'updated_at' => date('Y-m-d H:i:s'),
        ]);
    }

    private static function hashToken(string $token): string
    {
        return hash('sha256', $token);
    }

    private static function result(string $id, string $refreshToken, string $expiresAt): array
    {
        return [
            'session_id' => $id,
            'refresh_token' => $refreshToken,
            'access_expires_in' => JwtService::accessTtl(),
            'refresh_expires_in' => max(0, strtotime($expiresAt) - time()),
        ];
    }
}
