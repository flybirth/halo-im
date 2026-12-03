<?php

namespace app\controller;

use app\service\I18nService;
use app\service\OpenImService;
use app\service\AndroidPushService;
use app\service\PushDeviceService;
use app\service\VoipPushService;
use think\Request;
use think\facade\Log;

class PushController
{
    /**
     * Bind the authenticated user's native push token to OpenIM's push cache.
     *
     * OpenIM calls the cache field fcmToken for historical reasons; the APNs
     * provider uses the same slot for iOS device tokens.
     */
    public function bind(Request $request)
    {
        $platform = strtolower(trim((string)$request->post('platform', '')));
        $provider = strtolower(trim((string)$request->post('provider', '')));

        if ($platform === 'android' && $provider === 'linkx') {
            return $this->bindAndroid($request);
        }

        $deviceToken = preg_replace('/[<>\s]/', '', trim((string)$request->post('device_token', ''))) ?: '';
        $bundleId = trim((string)$request->post('bundle_id', ''));

        if ($platform !== 'ios' || !in_array($provider, ['apns', 'apns_voip'], true)) {
            return I18nService::fail($request, 1001, 'common.invalid_params');
        }
        if (!preg_match('/^[a-fA-F0-9]{32,200}$/', $deviceToken)) {
            return I18nService::fail($request, 1001, 'common.invalid_params');
        }
        if ($bundleId !== '' && !preg_match('/^[A-Za-z0-9.-]+$/', $bundleId)) {
            return I18nService::fail($request, 1001, 'common.invalid_params');
        }

        try {
            $userId = (string)$request->userId;
            // APNs alert and PushKit VoIP tokens are distinct and must never
            // overwrite each other. The authenticated JWT is authoritative.
            $voipReady = false;
            if ($provider === 'apns') {
                OpenImService::updatePushToken($userId, 1, $deviceToken, 365 * 24 * 3600);
            } else {
                (new PushDeviceService())->bind($userId, [
                    'platform' => 'ios',
                    'provider' => 'apns_voip',
                    'device_token' => $deviceToken,
                    'bundle_id' => $bundleId,
                    'environment' => $request->post('environment', 'production'),
                    'device_id' => $request->post('device_id', ''),
                    'app_version' => $request->post('app_version', ''),
                ]);
                $voipReady = (new VoipPushService())->isAvailable();
            }

            return I18nService::ok($request, [
                'platform' => 'ios',
                'provider' => $provider,
                'bound' => true,
                'voip_ready' => $provider === 'apns_voip' ? $voipReady : null,
            ], 'common.success');
        } catch (\Throwable $e) {
            Log::warning('Push token bind failed: ' . $e->getMessage(), [
                'user_id' => (string)$request->userId,
                'platform' => $platform,
            ]);
            return I18nService::fail($request, 500, 'common.server_error');
        }
    }

    public function unbind(Request $request)
    {
        $platform = strtolower(trim((string)$request->post('platform', '')));
        $provider = strtolower(trim((string)$request->post('provider', '')));
        if ($platform === 'android') {
            $deviceId = trim((string)$request->post('device_id', ''));
            if (!preg_match('/^[A-Za-z0-9_-]{16,96}$/', $deviceId)) {
                return I18nService::fail($request, 1001, 'common.invalid_params');
            }
            try {
                AndroidPushService::unbind((string)$request->userId, $deviceId);
                return I18nService::ok($request, ['platform' => 'android', 'unbound' => true], 'common.success');
            } catch (\Throwable $e) {
                Log::warning('Android push unbind failed: ' . $e->getMessage(), ['user_id' => (string)$request->userId]);
                return I18nService::fail($request, 500, 'common.server_error');
            }
        }

        if ($platform === 'ios' && $provider === 'apns') {
            try {
                OpenImService::updatePushToken((string)$request->userId, 1, '', 1);
                return I18nService::ok($request, ['provider'=>'apns', 'unbound'=>true], 'common.success');
            } catch (\Throwable $e) {
                Log::warning('APNs token unbind failed', ['user_id'=>(string)$request->userId]);
                return I18nService::fail($request, 500, 'common.server_error');
            }
        }

        $deviceToken = preg_replace('/[<>\s]/', '', trim((string)$request->post('device_token', ''))) ?: '';
        if ($platform !== 'ios' || $provider !== 'apns_voip' || ($deviceToken !== '' && !preg_match('/^[a-fA-F0-9]{32,200}$/', $deviceToken))) {
            return I18nService::fail($request, 1001, 'common.invalid_params');
        }
        try {
            $deleted = (new PushDeviceService())->unbind((string)$request->userId, $provider, $deviceToken);
            return I18nService::ok($request, ['provider' => $provider, 'unbound' => $deleted > 0], 'common.success');
        } catch (\Throwable $e) {
            Log::warning('Push token unbind failed: ' . $e->getMessage());
            return I18nService::fail($request, 500, 'common.server_error');
        }
    }

    public function presence(Request $request)
    {
        $platform = strtolower(trim((string)$request->post('platform', '')));
        $provider = strtolower(trim((string)$request->post('provider', '')));
        $deviceToken = preg_replace('/[<>\s]/', '', trim((string)$request->post('device_token', ''))) ?: '';
        $active = filter_var($request->post('active', false), FILTER_VALIDATE_BOOLEAN);
        if ($platform !== 'ios' || $provider !== 'apns_voip' || !preg_match('/^[a-fA-F0-9]{32,200}$/', $deviceToken)) {
            return I18nService::fail($request, 1001, 'common.invalid_params');
        }

        try {
            $updated = (new PushDeviceService())->updateForegroundLease(
                (string)$request->userId,
                $deviceToken,
                $active
            );
            if (!$updated) return I18nService::fail($request, 1001, 'common.invalid_params');
            return I18nService::ok($request, [
                'platform' => 'ios',
                'provider' => 'apns_voip',
                'active' => $active,
                'lease_seconds' => $active ? 8 : 0,
            ], 'common.success');
        } catch (\Throwable $e) {
            Log::warning('iOS foreground lease update failed: ' . $e->getMessage(), [
                'user_id' => (string)$request->userId,
            ]);
            return I18nService::fail($request, 500, 'common.server_error');
        }
    }

    private function bindAndroid(Request $request)
    {
        $deviceId = trim((string)$request->post('device_id', ''));
        if (!preg_match('/^[A-Za-z0-9_-]{16,96}$/', $deviceId)) {
            return I18nService::fail($request, 1001, 'common.invalid_params');
        }
        try {
            $metadata = [
                'app_version' => substr(trim((string)$request->post('app_version', '')), 0, 32),
                'os_version' => substr(trim((string)$request->post('os_version', '')), 0, 32),
                'brand' => substr(trim((string)$request->post('brand', '')), 0, 64),
                'model' => substr(trim((string)$request->post('model', '')), 0, 96),
                'notification_permission' => filter_var($request->post('notification_permission', false), FILTER_VALIDATE_BOOLEAN),
                'last_bound_at' => time(),
            ];
            $currentToken = preg_replace('/[^A-Za-z0-9_-]/', '', trim((string)$request->post('current_token', ''))) ?: '';
            return I18nService::ok(
                $request,
                AndroidPushService::bind((string)$request->userId, $deviceId, $metadata, $currentToken),
                'common.success'
            );
        } catch (\Throwable $e) {
            Log::warning('Android push bind failed: ' . $e->getMessage(), ['user_id' => (string)$request->userId]);
            return I18nService::fail($request, 500, 'common.server_error');
        }
    }
}
