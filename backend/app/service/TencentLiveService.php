<?php

namespace app\service;

use think\facade\Config;
use TencentCloud\Common\CommonClient;
use TencentCloud\Common\Credential;
use TencentCloud\Common\Exception\TencentCloudSDKException;
use TencentCloud\Common\Profile\ClientProfile;
use TencentCloud\Common\Profile\HttpProfile;

/** Configuration and playback URL builder for TRTC relay to Fast Live. */
class TencentLiveService
{
    public function config(): array
    {
        return (array) Config::get('tencent_live', []);
    }

    public function isAvailable(): bool
    {
        $config = $this->config();
        return !empty($config['enabled']) && trim((string)($config['playback_domain'] ?? '')) !== '';
    }

    public function streamId(array $meeting): string
    {
        return 'meeting_' . max(1, (int)($meeting['id'] ?? 0));
    }

    /** No network/DB access; a quiet room list must not hide missing credentials. */
    public function streamStateReadiness(): array
    {
        try {
            return $this->streamStateConfiguration($this->config());
        } catch (\Throwable $error) {
            return ['configured' => false, 'reason' => 'configuration_unavailable'];
        }
    }

    private function streamStateConfiguration(array $config): array
    {
        $domain = trim((string)($config['push_domain'] ?? ''));
        if ($domain === '') {
            return ['configured' => false, 'reason' => 'missing_push_domain'];
        }
        if (trim((string)($config['secret_id'] ?? '')) === ''
            || trim((string)($config['secret_key'] ?? '')) === '') {
            return ['configured' => false, 'reason' => 'missing_credentials'];
        }
        if (strlen($domain) > 253 || strpos($domain, '.') === false
            || !filter_var($domain, FILTER_VALIDATE_DOMAIN, FILTER_FLAG_HOSTNAME)
            || !preg_match('/\A[A-Za-z0-9_-]{1,64}\z/D', trim((string)($config['app_name'] ?? 'live')))) {
            return ['configured' => false, 'reason' => 'configuration_invalid'];
        }
        if (!class_exists(CommonClient::class)) {
            return ['configured' => false, 'reason' => 'sdk_unavailable'];
        }
        return ['configured' => true, 'reason' => 'ready'];
    }

    /**
     * Read-only CSS provider evidence, never a request to stop/forbid a stream.
     * An unsuccessful lookup is UNKNOWN, not proof that a room is offline.
     * https://cloud.tencent.com/document/api/267/20470
     *
     * @return array{state: string, request_id?: string, reason?: string}
     */
    public function queryStreamState(string $streamId): array
    {
        if (!preg_match('/\A[A-Za-z0-9][A-Za-z0-9_.-]{0,127}\z/D', $streamId)) {
            return ['state' => 'unknown', 'reason' => 'invalid_stream_id'];
        }

        try {
            $config = $this->config();
            // This must be the PUSH domain. Playback signing keys and TRTC
            // UserSig secrets are not Tencent Cloud API credentials.
            $domain = trim((string)($config['push_domain'] ?? ''));
            $appName = trim((string)($config['app_name'] ?? 'live'));
            $readiness = $this->streamStateConfiguration($config);
            if (!$readiness['configured']) {
                return ['state' => 'unknown', 'reason' => $readiness['reason']];
            }

            $response = $this->describeStreamState($config, [
                'AppName' => $appName,
                'DomainName' => $domain,
                'StreamName' => $streamId,
            ]);
            $state = $response['StreamState'] ?? null;
            $result = in_array($state, ['active', 'inactive', 'forbid'], true)
                ? ['state' => $state]
                : ['state' => 'unknown', 'reason' => 'malformed_response'];
            return $this->withSafeRequestId($result, $response['RequestId'] ?? null);
        } catch (TencentCloudSDKException $error) {
            $code = (string)$error->getErrorCode();
            if (preg_match('/\A(AuthFailure|UnauthorizedOperation)(\.|\z)/', $code)) {
                $reason = 'permission_denied';
            } elseif (preg_match('/\A(RequestLimitExceeded|LimitExceeded)(\.|\z)/', $code)) {
                $reason = 'rate_limited';
            } elseif ($code === '' || $code === 'ClientError') {
                // The SDK wraps transport exceptions. Inspect only to classify;
                // never return or log its message (it can contain signed data).
                $reason = preg_match('/cURL error 28|timed?\s*out|timeout/i', $error->getMessage())
                    ? 'timeout' : 'transport_error';
            } else {
                // Includes ResourceNotFound and service suspension: neither is
                // a trustworthy "inactive" result for this specific stream.
                $reason = 'provider_error';
            }
            return $this->withSafeRequestId(
                ['state' => 'unknown', 'reason' => $reason], $error->getRequestId()
            );
        } catch (\Throwable $error) {
            return ['state' => 'unknown', 'reason' => 'query_failed'];
        }
    }

    protected function describeStreamState(array $config, array $parameters): array
    {
        $http = new HttpProfile();
        $http->setEndpoint('live.tencentcloudapi.com');
        $http->setReqTimeout(max(1, min(5, (int)($config['state_query_timeout'] ?? 5))));
        $profile = new ClientProfile(ClientProfile::$SIGN_TC3_SHA256, $http);
        $credential = new Credential(
            trim((string)$config['secret_id']),
            trim((string)$config['secret_key']),
            trim((string)($config['secret_token'] ?? '')) ?: null
        );
        $client = new CommonClient('live', '2018-08-01', $credential, '', $profile);
        // callJson accepts an array and TC3-encodes it; passing an encoded JSON
        // string here would double-encode the payload and fail authentication.
        return $client->callJson('DescribeLiveStreamState', $parameters);
    }

    private function withSafeRequestId(array $result, $requestId): array
    {
        if (is_string($requestId) && preg_match(
            '/\A(?:[a-fA-F0-9]{32}|[a-fA-F0-9]{8}(?:-[a-fA-F0-9]{4}){3}-[a-fA-F0-9]{12})\z/D',
            $requestId
        )) {
            $result['request_id'] = $requestId;
        }
        return $result;
    }

    public function playbackDomain(?string $host = null): string
    {
        $config = $this->config();
        $host = strtolower(trim((string)($host ?? (string) \think\facade\Request::host())));
        $colon = strpos($host, ':');
        if ($colon !== false) {
            $host = substr($host, 0, $colon);
        }
        $xansbk = preg_replace('#^https?://#i', '', trim((string)($config['playback_domain_xansbk'] ?? '')));
        if ($xansbk !== '' && ($host === 'xansbk.cn' || str_ends_with($host, '.xansbk.cn'))) {
            return $xansbk;
        }
        return preg_replace('#^https?://#i', '', trim((string)($config['playback_domain'] ?? '')));
    }

    public function playbackUrl(string $streamId, string $format = ''): string
    {
        $config = $this->config();
        $domain = $this->playbackDomain();
        $appName = trim((string)($config['app_name'] ?? 'live'), '/') ?: 'live';
        $streamPath = rawurlencode($streamId);
        $format = strtolower(trim($format));
        if ($format === 'hls') {
            $url = sprintf('https://%s/%s/%s.m3u8', $domain, $appName, $streamPath);
        } elseif ($format === 'flv') {
            $url = sprintf('https://%s/%s/%s.flv', $domain, $appName, $streamPath);
        } else {
            // Fast Live stays on webrtc:// (about 1-2s). Meeting snapshot still
            // follows TENCENT_LIVE_SCHEME when no format is passed.
            $scheme = ($format === 'webrtc')
                ? 'webrtc'
                : (preg_replace('/[^a-z]/i', '', (string)($config['scheme'] ?? 'webrtc')) ?: 'webrtc');
            $url = sprintf('%s://%s/%s/%s', $scheme, $domain, $appName, $streamPath);
        }

        // Tencent CSS playback authentication uses the future expiration time
        // (hex UNIX timestamp) and MD5(authKey + streamName + txTime).
        // Leave the URL unsigned only when playback authentication is disabled
        // in the Tencent console and no server-side key is configured.
        $authKey = trim((string)($config['auth_key'] ?? ''));
        if ($authKey !== '') {
            $txTime = strtoupper(dechex(time() + max(300, (int)($config['auth_ttl'] ?? 3600))));
            $txSecret = md5($authKey . $streamId . $txTime);
            $url .= '?txSecret=' . $txSecret . '&txTime=' . $txTime;
        }

        return $url;
    }

    public function snapshot(array $meeting): array
    {
        $streamId = trim((string)($meeting['live_stream_id'] ?? '')) ?: $this->streamId($meeting);
        $config = $this->config();
        return [
            'enabled' => $this->isAvailable(),
            'status' => (string)($meeting['live_status'] ?? 'idle'),
            'stream_id' => $streamId,
            'playback_url' => $this->playbackUrl($streamId),
            'playback_domain' => $this->playbackDomain(),
            'app_name' => (string)($config['app_name'] ?? 'live'),
            'sdk_app_id' => (int) Config::get('tencent_rtc.sdk_app_id', 0),
            'started_at' => $meeting['live_started_at'] ?? null,
        ];
    }
}
