<?php

namespace app\service;

use Firebase\JWT\JWT;
use Firebase\JWT\Key;

class JwtService
{
    private static $secret;
    private static $expire;

    public static function init()
    {
        $secret = env('jwt.secret');
        if (!$secret) {
            throw new \RuntimeException('JWT secret not configured. Set jwt.secret in .env');
        }
        self::$secret = $secret;
        self::$expire = env('jwt.expire', 7200);
    }

    public static function encode($data, $secret = null, $expire = null, $issuer = 'openim')
    {
        self::init();
        $payload = [
            'iss' => $issuer,
            'iat' => time(),
            'exp' => time() + ($expire ?: self::$expire),
            'data' => $data
        ];
        return JWT::encode($payload, $secret ?: self::$secret, 'HS256');
    }

    public static function accessTtl(): int
    {
        self::init();
        return max(300, (int)self::$expire);
    }

    public static function decode($token, $secret = null)
    {
        $decoded = self::decodePayload($token, $secret);
        return $decoded->data ?? null;
    }

    public static function decodePayload($token, $secret = null)
    {
        self::init();
        try {
            return JWT::decode($token, new Key($secret ?: self::$secret, 'HS256'));
        } catch (\Exception $e) {
            return null;
        }
    }

    public static function remainingTtl(string $token, $secret = null): int
    {
        $decoded = self::decodePayload($token, $secret);
        if (!$decoded || empty($decoded->exp)) {
            return 0;
        }
        return max(0, (int)$decoded->exp - time());
    }

    public static function revocationCacheKey(string $token): string
    {
        return 'jwt_revoked:' . hash('sha256', $token);
    }

    /**
     * 管理员 Token 编码
     */
    public static function adminEncode($data)
    {
        $secret = env('admin_jwt.secret', env('jwt.secret'));
        if (!$secret) {
            throw new \RuntimeException('Admin JWT secret not configured. Set admin_jwt.secret or jwt.secret in .env');
        }
        $expire = env('admin_jwt.expire', 28800);
        return self::encode($data, $secret, $expire, 'openim-admin');
    }

    /**
     * 管理员 Token 解码
     */
    public static function adminDecode($token)
    {
        $secret = env('admin_jwt.secret', env('jwt.secret'));
        if (!$secret) {
            throw new \RuntimeException('Admin JWT secret not configured');
        }
        return self::decode($token, $secret);
    }
}
