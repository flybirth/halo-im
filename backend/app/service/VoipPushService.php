<?php

namespace app\service;

use Firebase\JWT\JWT;
use think\facade\Config;
use think\facade\Log;

class VoipPushService
{
    private PushDeviceService $devices;
    private array $config;
    private static string $cachedJWT = '';
    private static int $cachedJWTExpiresAt = 0;

    public function __construct(?PushDeviceService $devices = null)
    {
        $this->devices = $devices ?: new PushDeviceService();
        $this->config = (array)Config::get('apns_voip', []);
    }

    public function sendIncomingCall(array $userIDs, array $call): int
    {
        if (!$this->isAvailable()) {
            Log::warning('VoIP APNs is unavailable; using ordinary APNs fallback');
            return 0;
        }
        try {
            $devices = $this->devices->tokensForUsers($userIDs, 'apns_voip');
        } catch (\Throwable $e) {
            Log::warning('VoIP token lookup unavailable; using APNs fallback: ' . $e->getMessage());
            return 0;
        }

        $sent = 0;
        foreach ($devices as $device) {
            $userID = (string)($device['user_id'] ?? '');
            $token = (string)($device['device_token'] ?? '');
            try {
                if ($userID !== '' && $this->devices->hasForegroundLease($userID, $token)) {
                    // An active iOS app receives the OpenIM invitation and
                    // owns its in-app UI/ringtone. Delivering PushKit here
                    // would force iOS to show a CallKit banner; this short,
                    // device-specific lease is independent of IM presence.
                    Log::info('VoIP push skipped for active iOS device', [
                        'user_id' => $userID,
                        'token_suffix' => substr($token, -8),
                    ]);
                    continue;
                }
            } catch (\Throwable $e) {
                // A lease lookup failure must fail open: background/killed
                // call delivery is more important than foreground dedupe.
                Log::warning('VoIP foreground lease lookup failed: ' . $e->getMessage(), [
                    'user_id' => $userID,
                ]);
            }
            if ($this->sendToDevice($device, $call)) $sent++;
        }
        return $sent;
    }

    public function sendCallEvent(array $userIDs, array $event): int
    {
        return $this->sendIncomingCall($userIDs, $event);
    }

    public function isAvailable(): bool
    {
        return filter_var($this->config['enabled'] ?? false, FILTER_VALIDATE_BOOL)
            && trim((string)($this->config['team_id'] ?? '')) !== ''
            && trim((string)($this->config['key_id'] ?? '')) !== ''
            && trim((string)($this->config['bundle_id'] ?? '')) !== ''
            && is_readable((string)($this->config['auth_key_path'] ?? ''));
    }

    private function sendToDevice(array $device, array $call): bool
    {
        $token = trim((string)($device['device_token'] ?? ''));
        if ($token === '') return false;
        $payload = $call;
        $payload['aps'] = ['content-available' => 1];
        $body = json_encode($payload, JSON_UNESCAPED_UNICODE | JSON_UNESCAPED_SLASHES);
        if ($body === false) return false;

        $production = strtolower((string)($device['environment'] ?? '')) === 'production';
        if (!isset($device['environment']) || $device['environment'] === '') {
            $production = filter_var($this->config['production'] ?? true, FILTER_VALIDATE_BOOL);
        }
        $host = $production ? 'https://api.push.apple.com' : 'https://api.sandbox.push.apple.com';
        $bundleID = trim((string)($device['bundle_id'] ?? '')) ?: trim((string)$this->config['bundle_id']);
        $curl = curl_init($host . '/3/device/' . rawurlencode($token));
        $headers = [
            'authorization: bearer ' . $this->authToken(),
            'apns-topic: ' . $bundleID . '.voip',
            'apns-push-type: voip',
            'apns-priority: 10',
            'apns-expiration: 0',
            'content-type: application/json',
        ];
        curl_setopt_array($curl, [
            CURLOPT_POST => true,
            CURLOPT_POSTFIELDS => $body,
            CURLOPT_HTTPHEADER => $headers,
            CURLOPT_RETURNTRANSFER => true,
            CURLOPT_TIMEOUT => max(2, (int)($this->config['timeout_seconds'] ?? 8)),
            CURLOPT_HTTP_VERSION => CURL_HTTP_VERSION_2_0,
        ]);
        $responseBody = (string)curl_exec($curl);
        $status = (int)curl_getinfo($curl, CURLINFO_RESPONSE_CODE);
        $error = curl_error($curl);
        curl_close($curl);

        if ($status === 200) return true;
        $response = json_decode($responseBody, true) ?: [];
        $reason = (string)($response['reason'] ?? ($error ?: 'unknown'));
        if (in_array($reason, ['BadDeviceToken', 'Unregistered', 'DeviceTokenNotForTopic'], true)) {
            try { $this->devices->deleteToken('apns_voip', $token); } catch (\Throwable $e) {}
        }
        Log::warning('APNs VoIP push failed', [
            'status' => $status,
            'reason' => $reason,
            'user_id' => (string)($device['user_id'] ?? ''),
            'token_suffix' => substr($token, -8),
        ]);
        return false;
    }

    private function authToken(): string
    {
        if (self::$cachedJWT !== '' && time() < self::$cachedJWTExpiresAt) return self::$cachedJWT;
        $privateKey = file_get_contents((string)$this->config['auth_key_path']);
        if ($privateKey === false) throw new \RuntimeException('APNs VoIP auth key is unreadable');
        self::$cachedJWT = JWT::encode([
            'iss' => (string)$this->config['team_id'],
            'iat' => time(),
        ], $privateKey, 'ES256', (string)$this->config['key_id']);
        self::$cachedJWTExpiresAt = time() + 50 * 60;
        return self::$cachedJWT;
    }
}
