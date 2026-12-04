<?php

namespace app\controller;

use app\service\I18nService;
use think\Request;
use think\facade\Db;
use think\facade\Log;
use app\service\SystemConfigService;

class DiscoverController
{
    /**
     * Return recently collected blockchain-news metadata. The endpoint never
     * exposes copied article bodies; clients open the publisher's original URL.
     */
    public function news(Request $request)
    {
        if ((int)SystemConfigService::get('discover_enabled', '1') !== 1 || (int)SystemConfigService::get('discover_news_enabled', '1') !== 1) {
            return I18nService::ok($request, []);
        }
        $maximum = max(1, min(50, (int)SystemConfigService::get(
            'discover_news_limit',
            (string)config('discover_news.api_limit', 8)
        )));
        $limit = max(1, min($maximum, (int)$request->param('limit', $maximum)));

        try {
            $news = Db::table('discover_news')
                ->where('status', 1)
                ->field('id,source,title,summary,image_url,target_url,published_at')
                ->order('is_pinned', 'desc')
                ->order('published_at', 'desc')
                ->order('id', 'desc')
                ->limit($limit)
                ->select()
                ->toArray();
        } catch (\Throwable $error) {
            // A frontend deployed ahead of the database migration must retain
            // its static fallback instead of turning Discover into an error page.
            Log::error('Discover news query failed', ['reason' => $error->getMessage()]);
            $news = [];
        }

        return I18nService::ok($request, $news);
    }

    /**
     * Return at most three enabled advertisements. The client derives its
     * one-up, two-up, or left-one/right-two layout from this ordered list.
     */
    public function ads(Request $request)
    {
        if ((int)SystemConfigService::get('discover_enabled', '1') !== 1 || (int)SystemConfigService::get('discover_ads_enabled', '1') !== 1) {
            return I18nService::ok($request, []);
        }
        $ads = Db::table('discover_ads')
            ->where('status', 1)
            ->field('id,title,subtitle,badge,image_url,target_url,sort')
            ->order('sort', 'asc')
            ->order('id', 'asc')
            ->limit(3)
            ->select()
            ->toArray();

        return I18nService::ok($request, $ads);
    }

    /**
     * Return the enabled application directory used by the Discover page.
     */
    public function apps(Request $request)
    {
        if ((int)SystemConfigService::get('discover_enabled', '1') !== 1 || (int)SystemConfigService::get('discover_apps_enabled', '1') !== 1) {
            return I18nService::ok($request, []);
        }
        $apps = Db::table('discover_apps')
            ->where('status', 1)
            ->field('id,name,description,icon_url,target_url,sort')
            ->order('sort', 'asc')
            ->order('id', 'asc')
            ->select()
            ->toArray();

        return I18nService::ok($request, $apps);
    }
}
