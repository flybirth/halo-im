<?php

namespace app\controller;

use app\service\I18nService;
use think\Request;
use think\facade\Db;
use think\facade\Cache;
use app\service\SystemConfigService;

class ConfigController
{
    /**
     * 获取前端公开配置
     * GET /front/api/app_config
     */
    public function appConfig(Request $request)
    {
        $config = Cache::remember('app_config_v2', function () {
            $rows = Db::table('system_configs')
                ->whereIn('key', [
                    'avatar_base_url', 'invite_link_base', 'registration_invite_required',
                    'openim_friend_uid', 'openim_retired_service_uids',
                    'discover_enabled', 'discover_browser_enabled', 'discover_apps_enabled',
                    'discover_ads_enabled', 'discover_news_enabled', 'discover_fallback_enabled', 'discover_news_limit',
                ])
                ->column('value', 'key');
            $friendIds = trim((string)($rows['openim_friend_uid'] ?? ''));
            if ($friendIds === '') {
                $friendIds = trim((string)env('openim.friend_uid', ''));
            }
            $customerServiceUserID = trim((string)(explode(',', $friendIds)[0] ?? ''));
            $rows['customer_service_user_id'] = $customerServiceUserID;
            // Keep the legacy array for older clients, but expose one canonical official account only.
            $rows['customer_service_user_ids'] = $customerServiceUserID === '' ? [] : [$customerServiceUserID];
            $retiredIDs = array_values(array_filter(array_map('trim', explode(',', (string)($rows['openim_retired_service_uids'] ?? '')))));
            $rows['customer_service_hidden_user_ids'] = array_values(array_unique(array_filter(array_merge([$customerServiceUserID], $retiredIDs))));
            $rows['invite_link_base'] = $rows['invite_link_base'] ?? rtrim((string)env('PUBLIC_ORIGIN', 'http://localhost:5782'), '/')
                . '/#/pages/login/register';
            // Registration no longer depends on an invitation; keep older clients from enforcing it.
            $rows['registration_invite_required'] = '0';
            unset($rows['openim_friend_uid'], $rows['openim_retired_service_uids']);
            return $rows;
        }, 300); // 缓存5分钟

        return I18nService::ok($request, $config);
    }
}
