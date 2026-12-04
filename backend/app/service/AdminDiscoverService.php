<?php

namespace app\service;

use think\facade\Db;

class AdminDiscoverService
{
    private const SETTING_KEYS = [
        'discover_enabled', 'discover_browser_enabled', 'discover_apps_enabled',
        'discover_ads_enabled', 'discover_news_enabled', 'discover_fallback_enabled', 'discover_news_limit',
    ];

    public static function settings(): array
    {
        $rows = Db::table('system_configs')->whereIn('key', self::SETTING_KEYS)->column('value', 'key');
        foreach (self::SETTING_KEYS as $key) if (!array_key_exists($key, $rows)) $rows[$key] = $key === 'discover_news_limit' ? '8' : '1';
        return $rows;
    }

    public static function saveSettings(array $input): array
    {
        foreach (self::SETTING_KEYS as $key) {
            if (!array_key_exists($key, $input)) continue;
            $value = $key === 'discover_news_limit'
                ? (string)max(1, min(50, (int)$input[$key]))
                : ((int)(bool)$input[$key] === 1 ? '1' : '0');
            AdminSystemService::updateConfig($key, $value);
        }
        return self::settings();
    }

    public static function sources(): array
    {
        $rows = Db::table('discover_news_sources')->order('id', 'asc')->select()->toArray();
        foreach ($rows as &$row) $row['allowed_hosts'] = json_decode((string)$row['allowed_hosts'], true) ?: [];
        return $rows;
    }

    public static function saveSource(array $input, ?int $id, int $adminId): int
    {
        $name = trim((string)($input['name'] ?? ''));
        $url = trim((string)($input['feed_url'] ?? ''));
        $hosts = $input['allowed_hosts'] ?? [];
        if (is_string($hosts)) $hosts = preg_split('/[,\s]+/', $hosts, -1, PREG_SPLIT_NO_EMPTY);
        $hosts = array_values(array_unique(array_filter(array_map(static fn($v) => strtolower(trim((string)$v)), (array)$hosts))));
        if ($name === '' || mb_strlen($name) > 100) throw new \InvalidArgumentException('来源名称无效');
        if (filter_var($url, FILTER_VALIDATE_URL) === false || strtolower((string)parse_url($url, PHP_URL_SCHEME)) !== 'https') throw new \InvalidArgumentException('RSS 地址必须是 HTTPS');
        $feedHost = strtolower((string)parse_url($url, PHP_URL_HOST));
        if (!$hosts || !in_array($feedHost, $hosts, true)) throw new \InvalidArgumentException('RSS 域名必须包含在允许域名中');
        foreach ($hosts as $host) if (!preg_match('/^(?:[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?\.)+[a-z]{2,}$/', $host)) throw new \InvalidArgumentException('允许域名格式无效');
        $payload = [
            'name' => $name, 'feed_url' => $url, 'allowed_hosts' => json_encode($hosts, JSON_UNESCAPED_SLASHES),
            'status' => !empty($input['status']) ? 1 : 0,
            'per_sync_limit' => max(1, min(10, (int)($input['per_sync_limit'] ?? 3))),
            'poll_interval' => max(300, min(604800, (int)($input['poll_interval'] ?? 86400))),
            'updated_by' => $adminId, 'updated_at' => date('Y-m-d H:i:s'),
        ];
        if ($id) {
            if (!Db::table('discover_news_sources')->where('id', $id)->find()) throw new \Exception('资讯源不存在');
            Db::table('discover_news_sources')->where('id', $id)->update($payload); return $id;
        }
        $payload['created_by'] = $adminId; $payload['created_at'] = date('Y-m-d H:i:s');
        return Db::table('discover_news_sources')->insertGetId($payload);
    }

    public static function testSource(int $id): array
    {
        $source = Db::table('discover_news_sources')->where('id', $id)->find();
        if (!$source) throw new \Exception('资讯源不存在');
        $source['allowed_hosts'] = json_decode((string)$source['allowed_hosts'], true) ?: [];
        return (new DiscoverNewsSyncService())->testSource($source);
    }

    public static function sync(?int $sourceId, int $adminId): array
    {
        $runId = Db::table('discover_news_sync_runs')->insertGetId([
            'trigger_type' => 'manual', 'source_id' => $sourceId, 'status' => 'running',
            'started_at' => date('Y-m-d H:i:s'), 'created_by' => $adminId,
        ]);
        try {
            $stats = (new DiscoverNewsSyncService())->sync($sourceId);
            Db::table('discover_news_sync_runs')->where('id', $runId)->update([
                'status' => 'success', 'sources_ok' => $stats['sources_ok'], 'sources_failed' => $stats['sources_failed'],
                'inserted_count' => $stats['inserted'], 'updated_count' => $stats['updated'], 'finished_at' => date('Y-m-d H:i:s'),
            ]);
            return $stats + ['run_id' => $runId];
        } catch (\Throwable $e) {
            Db::table('discover_news_sync_runs')->where('id', $runId)->update([
                'status' => 'failed', 'error_summary' => mb_substr($e->getMessage(), 0, 1000), 'finished_at' => date('Y-m-d H:i:s'),
            ]);
            throw $e;
        }
    }

    public static function news(array $filters, int $page, int $pageSize)
    {
        $query = Db::table('discover_news');
        if (!empty($filters['keyword'])) $query->where('title', 'like', '%' . $filters['keyword'] . '%');
        if (!empty($filters['source'])) $query->where('source', $filters['source']);
        if ($filters['status'] !== '' && $filters['status'] !== null) $query->where('status', (int)$filters['status']);
        return $query->order('is_pinned', 'desc')->order('published_at', 'desc')->paginate($pageSize, false, ['page' => $page]);
    }

    public static function setNewsStatus(int $id, array $input): void
    {
        if (!Db::table('discover_news')->where('id', $id)->find()) throw new \Exception('资讯不存在');
        $updates = [];
        foreach (['status', 'is_pinned', 'blocked_from_reimport'] as $key) if (array_key_exists($key, $input)) $updates[$key] = !empty($input[$key]) ? 1 : 0;
        if (!$updates) throw new \InvalidArgumentException('没有需要修改的状态');
        Db::table('discover_news')->where('id', $id)->update($updates);
    }

    public static function runs(int $page, int $pageSize)
    {
        return Db::table('discover_news_sync_runs')->alias('r')->leftJoin('discover_news_sources s', 's.id=r.source_id')
            ->leftJoin('admins a', 'a.id=r.created_by')->field('r.*,s.name as source_name,a.username as admin_username')
            ->order('r.id', 'desc')->paginate($pageSize, false, ['page' => $page]);
    }
}
