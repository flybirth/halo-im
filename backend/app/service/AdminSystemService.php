<?php

namespace app\service;

use think\facade\Cache;
use think\facade\Db;

class AdminSystemService
{
    private const EDITABLE_CONFIGS = [
        'site_name', 'max_group_members', 'invite_link_base',
        'avatar_base_url', 'group_avatar_base_url', 'discover_icon_base_url', 'discover_ad_base_url',
        'discover_enabled', 'discover_browser_enabled', 'discover_apps_enabled',
        'discover_ads_enabled', 'discover_news_enabled', 'discover_fallback_enabled', 'discover_news_limit',
    ];

    public static function getDashboardStats(?int $projectId = null)
    {
        $today = date('Y-m-d');
        $imIds = $projectId === null ? null : Db::table('users')->where('project_id', $projectId)->column('user_id');
        $onlineQuery = Db::table('user_presence')->alias('p')->where('p.is_online', 1);
        if ($projectId !== null) {
            $onlineQuery->join('users u', 'u.user_id = p.user_im_id')->where('u.project_id', $projectId);
        }
        $messageQuery = Db::table('im_message_records');
        $todayMessageQuery = Db::table('im_message_records')->where('send_time', '>=', $today);
        $callQuery = Db::table('call_records');
        $todayCallQuery = Db::table('call_records')->where('created_at', '>=', $today);
        if ($imIds !== null) {
            $messageQuery->whereIn('sender_im_user_id', $imIds ?: ['']);
            $todayMessageQuery->whereIn('sender_im_user_id', $imIds ?: ['']);
            $callQuery->whereIn('caller_id', $imIds ?: ['']);
            $todayCallQuery->whereIn('caller_id', $imIds ?: ['']);
        }
        return [
            'total_users' => ProjectScope::restrict(Db::table('users'), $projectId)->count(),
            'today_users' => ProjectScope::restrict(Db::table('users'), $projectId)->where('created_at', '>=', $today)->count(),
            'total_groups' => ProjectScope::restrict(Db::table('groups'), $projectId)->where('status', 1)->count(),
            'today_groups' => ProjectScope::restrict(Db::table('groups'), $projectId)->where('created_at', '>=', $today)->count(),
            'online_users' => $onlineQuery->count(),
            'total_messages' => $messageQuery->count(),
            'today_messages' => $todayMessageQuery->count(),
            'total_calls' => $callQuery->count(),
            'today_calls' => $todayCallQuery->count(),
        ];
    }

    public static function getDashboardCharts(?int $projectId = null)
    {
        $days30 = date('Y-m-d', strtotime('-30 days'));

        $userTrend = ProjectScope::restrict(Db::table('users'), $projectId)
            ->where('created_at', '>=', $days30)
            ->field("DATE(created_at) as date, COUNT(*) as count")
            ->group('date')
            ->order('date', 'asc')
            ->select()->toArray();

        $groupTrend = ProjectScope::restrict(Db::table('groups'), $projectId)
            ->where('created_at', '>=', $days30)
            ->field("DATE(created_at) as date, COUNT(*) as count")
            ->group('date')
            ->order('date', 'asc')
            ->select()->toArray();

        return [
            'user_trend' => $userTrend,
            'group_trend' => $groupTrend,
        ];
    }

    public static function getConfigList()
    {
        return Db::table('system_configs')->whereIn('key', self::EDITABLE_CONFIGS)->order('id', 'asc')->select()->toArray();
    }

    public static function updateConfig($key, $value)
    {
        $key = trim((string)$key);
        if (!in_array($key, self::EDITABLE_CONFIGS, true)) {
            throw new \InvalidArgumentException('该配置项不允许通过管理后台修改');
        }
        self::validateConfig($key, $value);
        $exists = Db::table('system_configs')->where('key', $key)->find();
        if ($exists) {
            Db::table('system_configs')->where('key', $key)->update(['value' => $value]);
        } else {
            Db::table('system_configs')->insert(['key' => $key, 'value' => $value]);
        }

        // 清除关联缓存
        Cache::delete($key);
        Cache::delete('app_config');
        Cache::delete('app_config_v2');
    }

    public static function getLogs($filters, $page = 1, $pageSize = 20)
    {
        $query = Db::table('admin_logs')
            ->alias('al')
            ->join('admins a', 'al.admin_id = a.id', 'left')
            ->field('al.*, a.username as admin_username, a.nickname as admin_nickname');

        if (!empty($filters['admin_id'])) {
            $query->where('al.admin_id', $filters['admin_id']);
        }
        if (!empty($filters['module'])) {
            $query->where('al.module', $filters['module']);
        }
        if (isset($filters['success']) && $filters['success'] !== '' && $filters['success'] !== null) {
            $query->where('al.success', (int)$filters['success']);
        }
        if (!empty($filters['keyword'])) {
            $keyword = trim((string)$filters['keyword']);
            $query->where(function ($nested) use ($keyword) {
                $nested->whereLike('al.action', '%' . $keyword . '%')
                    ->whereOrLike('al.target_id', '%' . $keyword . '%')
                    ->whereOrLike('al.reason', '%' . $keyword . '%');
            });
        }
        if (!empty($filters['start_date'])) {
            $query->where('al.created_at', '>=', $filters['start_date']);
        }
        if (!empty($filters['end_date'])) {
            $query->where('al.created_at', '<=', $filters['end_date'] . ' 23:59:59');
        }

        return $query->order('al.id', 'desc')
            ->paginate($pageSize, false, ['page' => $page]);
    }

    public static function getLoginLogs(array $filters, int $page = 1, int $pageSize = 20)
    {
        $query = Db::table('admin_login_logs')->alias('ll')
            ->leftJoin('admins a', 'a.id=ll.admin_id')
            ->field('ll.*,a.nickname as admin_nickname');
        if (!empty($filters['username'])) $query->whereLike('ll.username', '%' . trim((string)$filters['username']) . '%');
        if (!empty($filters['ip'])) $query->whereLike('ll.ip', '%' . trim((string)$filters['ip']) . '%');
        if (isset($filters['success']) && $filters['success'] !== '' && $filters['success'] !== null) $query->where('ll.success', (int)$filters['success']);
        if (!empty($filters['start_date'])) $query->where('ll.created_at', '>=', $filters['start_date']);
        if (!empty($filters['end_date'])) $query->where('ll.created_at', '<=', $filters['end_date'] . ' 23:59:59');
        return $query->order('ll.id', 'desc')->paginate(max(1, min(100, $pageSize)), false, ['page' => max(1, $page)]);
    }

    public static function health(): array
    {
        $checks = [];
        $started = microtime(true);
        try {
            Db::query('SELECT 1 AS ok');
            $checks['database'] = ['ok' => true, 'latency_ms' => (int)round((microtime(true) - $started) * 1000)];
        } catch (\Throwable $e) {
            $checks['database'] = ['ok' => false, 'message' => '数据库连接失败'];
        }

        $started = microtime(true);
        try {
            $probe = bin2hex(random_bytes(8));
            Cache::set('admin_health_probe', $probe, 30);
            $ok = Cache::get('admin_health_probe') === $probe;
            Cache::delete('admin_health_probe');
            $checks['redis'] = ['ok' => $ok, 'latency_ms' => (int)round((microtime(true) - $started) * 1000)];
        } catch (\Throwable $e) {
            $checks['redis'] = ['ok' => false, 'message' => 'Redis 连接失败'];
        }

        $checks['openim'] = ['ok' => trim((string)env('openim.api_url', '')) !== '', 'message' => '服务地址已配置'];
        $lastRun = null;
        try { $lastRun = Db::table('discover_news_sync_runs')->order('id', 'desc')->find(); } catch (\Throwable $ignored) {}
        $checks['discover_scheduler'] = [
            'ok' => !$lastRun || $lastRun['status'] !== 'failed',
            'last_status' => $lastRun['status'] ?? 'not_run',
            'last_finished_at' => $lastRun['finished_at'] ?? null,
        ];
        $checks['storage'] = ['ok' => trim((string)config('media_storage.s3.bucket', '')) !== '', 'message' => '对象存储已配置'];
        $healthy = !array_filter($checks, static fn(array $check) => empty($check['ok']));
        return ['healthy' => $healthy, 'checked_at' => date('c'), 'checks' => $checks];
    }

    private static function validateConfig(string $key, $value): void
    {
        if (str_starts_with($key, 'discover_') && str_ends_with($key, '_enabled') && !in_array((string)$value, ['0', '1'], true)) {
            throw new \InvalidArgumentException('开关配置只能是 0 或 1');
        }
        if ($key === 'discover_news_limit' && ((int)$value < 1 || (int)$value > 50)) throw new \InvalidArgumentException('资讯展示数量应为 1 至 50');
        if ($key === 'max_group_members' && ((int)$value < 2 || (int)$value > 10000)) throw new \InvalidArgumentException('群成员上限应为 2 至 10000');
        if (str_ends_with($key, '_base_url') || $key === 'invite_link_base') {
            if (filter_var((string)$value, FILTER_VALIDATE_URL) === false || strtolower((string)parse_url((string)$value, PHP_URL_SCHEME)) !== 'https') {
                throw new \InvalidArgumentException('地址必须是有效的 HTTPS URL');
            }
        }
    }
}
