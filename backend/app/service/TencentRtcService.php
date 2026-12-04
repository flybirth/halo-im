<?php

namespace app\service;

use think\facade\Config;

class TencentRtcService
{
    private int $sdkAppID;
    private string $secretKey;
    private int $ttl;
    private bool $enabled;

    public function __construct()
    {
        $this->enabled = (bool) Config::get('tencent_rtc.enabled', false);
        $this->sdkAppID = intval(Config::get('tencent_rtc.sdk_app_id', 0));
        $this->secretKey = (string) Config::get('tencent_rtc.secret_key', '');
        $this->ttl = max(300, intval(Config::get('tencent_rtc.user_sig_ttl', 3600)));
    }

    public function isAvailable(): bool
    {
        return $this->enabled && $this->sdkAppID > 0 && $this->secretKey !== '';
    }

    public function roomID(string $roomName): int
    {
        $unsigned = intval(sprintf('%u', crc32($roomName)));
        return ($unsigned % 4294967293) + 1;
    }

    public function credentials(string $roomName, string $userID, ?int $roomID = null): array
    {
        if (!$this->isAvailable()) {
            throw new \RuntimeException('Tencent RTC is not configured');
        }

        $trtcUserID = $this->normalizeUserID($userID);
        return [
            // Keep the snake_case key used by the meeting API.  The client also
            // accepts the legacy camelCase key for older deployments.
            'media_provider' => 'tencent',
            'mediaEpoch' => 1,
            'sdkAppID' => $this->sdkAppID,
            'userSig' => $this->generateUserSig($trtcUserID),
            'userID' => $trtcUserID,
            'roomID' => $roomID ?: $this->roomID($roomName),
            'expiresIn' => $this->ttl,
        ];
    }

    public function screenIdentity(string $userID): string
    {
        return 'screen_' . substr(hash('sha256', 'linkx-screen:' . $userID), 0, 24);
    }

    public function publicIdentity(string $userID): array
    {
        return ['sdkAppID' => $this->sdkAppID, 'userID' => $this->normalizeUserID($userID)];
    }

    private function normalizeUserID(string $userID): string
    {
        $normalized = preg_replace('/[^a-zA-Z0-9_-]/', '_', $userID) ?: 'user';
        if (strlen($normalized) <= 32) return $normalized;
        return substr($normalized, 0, 15) . '_' . substr(hash('sha256', $userID), 0, 16);
    }

    private function generateUserSig(string $userID): string
    {
        $issuedAt = time();
        $content = "TLS.identifier:{$userID}\n"
            . "TLS.sdkappid:{$this->sdkAppID}\n"
            . "TLS.time:{$issuedAt}\n"
            . "TLS.expire:{$this->ttl}\n";
        $signature = base64_encode(hash_hmac('sha256', $content, $this->secretKey, true));
        $payload = json_encode([
            'TLS.ver' => '2.0',
            'TLS.identifier' => $userID,
            'TLS.sdkappid' => $this->sdkAppID,
            'TLS.expire' => $this->ttl,
            'TLS.time' => $issuedAt,
            'TLS.sig' => $signature,
        ], JSON_UNESCAPED_SLASHES);
        $compressed = gzcompress($payload);
        if ($compressed === false) throw new \RuntimeException('Unable to compress Tencent UserSig');
        return strtr(base64_encode($compressed), ['+' => '*', '/' => '-', '=' => '_']);
    }
}
