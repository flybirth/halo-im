<?php

namespace app\service;

use think\facade\Db;

class ClientReleaseService
{
    public static function list(array $filters, int $page, int $pageSize)
    {
        $query = Db::table('client_releases')->alias('cr')->leftJoin('admins a', 'a.id=cr.published_by')
            ->field('cr.*,a.username as publisher_username');
        if (!empty($filters['platform'])) $query->where('cr.platform', $filters['platform']);
        if (!empty($filters['status'])) $query->where('cr.status', $filters['status']);
        return $query->order('cr.id', 'desc')->paginate($pageSize, false, ['page' => $page]);
    }

    public static function save(array $data, ?int $id): int
    {
        $platform = strtolower(trim((string)($data['platform'] ?? '')));
        $version = trim((string)($data['version_name'] ?? ''));
        $build = (int)($data['build_number'] ?? 0);
        $apkUrl = trim((string)($data['download_url'] ?? ''));
        $wgtUrl = trim((string)($data['wgt_download_url'] ?? ''));

        if (!in_array($platform, ['android', 'ios'], true)) throw new \InvalidArgumentException('平台必须是 Android 或 iOS');
        if (!preg_match('/^[0-9A-Za-z][0-9A-Za-z._-]{0,31}$/', $version) || $build < 1) {
            throw new \InvalidArgumentException('版本名称或应用版本号无效');
        }
        if ($apkUrl !== '' && !self::isHttps($apkUrl)) throw new \InvalidArgumentException('APK/安装地址必须是 HTTPS');
        if ($wgtUrl !== '' && !self::isHttps($wgtUrl)) throw new \InvalidArgumentException('WGT 地址必须是 HTTPS');
        if ($platform === 'ios' && $wgtUrl !== '') throw new \InvalidArgumentException('iOS 不支持 WGT 热更新');

        $sha = self::validatedSHA((string)($data['sha256'] ?? ''), 'APK SHA-256');
        $wgtSha = self::validatedSHA((string)($data['wgt_sha256'] ?? ''), 'WGT SHA-256');
        $payload = [
            'platform' => $platform,
            'version_name' => $version,
            'build_number' => $build,
            'download_url' => $apkUrl,
            'object_key' => '',
            'file_size' => max(0, (int)($data['file_size'] ?? 0)) ?: null,
            'sha256' => $sha ?: null,
            'wgt_download_url' => $wgtUrl,
            'wgt_file_size' => max(0, (int)($data['wgt_file_size'] ?? 0)) ?: null,
            'wgt_sha256' => $wgtSha ?: null,
            'min_supported_build' => 0,
            'force_update' => 0,
            'release_notes' => trim((string)($data['release_notes'] ?? '')),
            'updated_at' => date('Y-m-d H:i:s'),
        ];

        if ($id) {
            $current = Db::table('client_releases')->where('id', $id)->find();
            if (!$current) throw new \Exception('版本不存在');
            if ($current['status'] === 'published') throw new \Exception('已发布版本不可编辑，请新建版本');
            Db::table('client_releases')->where('id', $id)->update($payload);
            return $id;
        }
        $payload['status'] = 'draft';
        $payload['created_at'] = date('Y-m-d H:i:s');
        return Db::table('client_releases')->insertGetId($payload);
    }

    public static function publish(int $id, int $adminId): void
    {
        $release = Db::table('client_releases')->where('id', $id)->find();
        if (!$release) throw new \Exception('版本不存在');
        if ($release['platform'] === 'ios' && trim((string)$release['download_url']) === '') {
            throw new \Exception('iOS 发布前必须填写安装地址');
        }
        if ($release['platform'] === 'android' && !self::hasAPK($release) && trim((string)$release['wgt_download_url']) === '') {
            throw new \Exception('Android 发布前必须填写 APK 或 WGT 地址');
        }
        Db::table('client_releases')->where('id', $id)->update([
            'status' => 'published', 'published_by' => $adminId,
            'published_at' => date('Y-m-d H:i:s'), 'updated_at' => date('Y-m-d H:i:s'),
        ]);
    }

    public static function offline(int $id): void
    {
        if (!Db::table('client_releases')->where('id', $id)->find()) throw new \Exception('版本不存在');
        Db::table('client_releases')->where('id', $id)->update(['status' => 'offline', 'updated_at' => date('Y-m-d H:i:s')]);
    }

    public static function policy(): array
    {
        return [
            'version' => self::configValue('client_update_version'),
            'force_update' => ClientUpdatePolicy::enabled(self::configValue('client_update_force')),
            'prompt_update' => ClientUpdatePolicy::enabled(self::configValue('client_update_prompt')),
        ];
    }

    public static function savePolicy(array $data): array
    {
        $version = trim((string)($data['version'] ?? ''));
        if ($version !== '' && !preg_match('/^v?[0-9]+(?:\.[0-9]+){0,3}$/i', $version)) {
            throw new \InvalidArgumentException('版本号无效，例如 1.0.7');
        }
        $force = ClientUpdatePolicy::enabled($data['force_update'] ?? false);
        if ($force && $version === '') throw new \InvalidArgumentException('强制更新需要填写版本号');
        self::putConfig('client_update_version', $version, '客户端更新版本号。高于已安装版本且打开强制更新时，苹果和安卓都必须更新');
        self::putConfig('client_update_force', $force ? 'true' : 'false', '客户端强制更新。true 时低于版本号的安装包不能继续使用');
        self::putConfig('client_update_prompt', ClientUpdatePolicy::enabled($data['prompt_update'] ?? false) ? 'true' : 'false', '客户端提示更新。true 时有新版本弹出，可以稍后再说');
        return self::policy();
    }

    public static function latest(string $platform, int $currentBuild, string $currentVersion = ''): array
    {
        if (!in_array($platform, ['android', 'ios'], true)) throw new \InvalidArgumentException('平台无效');
        $releases = Db::table('client_releases')->where('platform', $platform)->where('status', 'published')
            ->order('build_number', 'desc')->order('id', 'desc')->select()->toArray();
        self::sortReleases($releases);
        if (!$releases) return self::finish(['available' => false, 'update_available' => false, 'platform' => $platform], $platform, $currentBuild, $currentVersion);

        if ($currentBuild > 0) {
            foreach ($releases as $release) {
                if ((int)$release['build_number'] <= $currentBuild || !self::hasAPK($release)) continue;
                return self::finish(self::response($release, $platform === 'android' ? 'apk' : 'external', $currentBuild), $platform, $currentBuild, $currentVersion);
            }
            if ($platform === 'android' && $currentVersion !== '') {
                foreach ($releases as $release) {
                    if ((int)$release['build_number'] !== $currentBuild || trim((string)$release['wgt_download_url']) === '') continue;
                    if (version_compare((string)$release['version_name'], $currentVersion, '>')) {
                        return self::finish(self::response($release, 'wgt', $currentBuild), $platform, $currentBuild, $currentVersion);
                    }
                }
            }
            return self::finish(['available' => true, 'update_available' => false, 'force_update' => false, 'platform' => $platform], $platform, $currentBuild, $currentVersion);
        }

        // The download page requests build_number=0 and needs an installable
        // package rather than a WGT-only release.
        foreach ($releases as $release) {
            if (self::hasAPK($release)) return self::finish(self::response($release, null, 0, false), $platform, $currentBuild, $currentVersion);
        }
        return self::finish(['available' => false, 'update_available' => false, 'platform' => $platform], $platform, $currentBuild, $currentVersion);
    }

    public static function latestPublished(string $platform): ?array
    {
        $releases = Db::table('client_releases')->where('platform', $platform)->where('status', 'published')
            ->order('build_number', 'desc')->order('id', 'desc')->select()->toArray();
        self::sortReleases($releases);
        foreach ($releases as $release) if (self::hasAPK($release)) return $release;
        return null;
    }

    private static function finish(array $payload, string $platform, int $currentBuild, string $currentVersion): array
    {
        if ($currentBuild <= 0 && trim($currentVersion) === '') {
            $payload['force_update'] = false;
            $payload['prompt_update'] = false;
            return $payload;
        }
        $policy = self::policy();
        $decision = ClientUpdatePolicy::decide(
            $currentVersion,
            $policy['version'],
            $policy['force_update'],
            $policy['prompt_update'],
            !empty($payload['update_available'])
        );
        $payload['policy_version'] = $policy['version'];
        $payload['force_update'] = $decision['force_update'];
        $payload['prompt_update'] = $decision['prompt_update'];
        $payload['notice_version'] = $decision['below']
            ? ltrim($policy['version'], 'vV')
            : (string)($payload['version_name'] ?? '');
        if (!$decision['force_update'] && !$decision['prompt_update']) return $payload;

        $payload['available'] = true;
        $payload['update_available'] = true;
        $needsInstallUrl = $decision['force_update'] || $decision['below'];
        if ($needsInstallUrl && (($payload['update_type'] ?? '') === 'wgt' || trim((string)($payload['download_url'] ?? '')) === '')) {
            $apk = self::latestPublished($platform);
            if ($apk) {
                $payload['download_url'] = self::apkURL($apk, $platform);
                $payload['update_type'] = $platform === 'ios' ? 'external' : 'apk';
                if (trim((string)($payload['version_name'] ?? '')) === '') $payload['version_name'] = $apk['version_name'];
                if (trim((string)($payload['release_notes'] ?? '')) === '') $payload['release_notes'] = $apk['release_notes'];
                if (trim((string)$payload['notice_version']) === '') $payload['notice_version'] = $apk['version_name'];
            }
        }
        if ($decision['force_update'] && trim((string)($payload['release_notes'] ?? '')) === '') {
            $payload['release_notes'] = '当前版本已停用，请安装新版本。';
        }
        return $payload;
    }

    private static function configValue(string $key): string
    {
        try {
            $row = Db::table('system_configs')->where('key', $key)->find();
        } catch (\Throwable $e) {
            return '';
        }
        return trim((string)($row['value'] ?? ''));
    }

    private static function putConfig(string $key, string $value, string $remark): void
    {
        $exists = Db::table('system_configs')->where('key', $key)->find();
        if ($exists) {
            Db::table('system_configs')->where('key', $key)->update(['value' => $value, 'remark' => $remark]);
            return;
        }
        Db::table('system_configs')->insert(['key' => $key, 'value' => $value, 'remark' => $remark]);
    }

    private static function response(array $release, ?string $type, int $currentBuild, bool $updateAvailable = true): array
    {
        $isWGT = $type === 'wgt';
        $url = $isWGT ? (string)$release['wgt_download_url'] : self::apkURL($release, (string)$release['platform']);
        return [
            'available' => true, 'update_available' => $updateAvailable, 'force_update' => false,
            'platform' => $release['platform'], 'version_name' => $release['version_name'],
            'build_number' => (int)$release['build_number'], 'update_type' => $type,
            'download_url' => $url, 'release_notes' => $release['release_notes'],
            'file_size' => $isWGT ? $release['wgt_file_size'] : $release['file_size'],
            'sha256' => $isWGT ? $release['wgt_sha256'] : $release['sha256'],
            'published_at' => $release['published_at'],
        ];
    }

    private static function hasAPK(array $release): bool
    {
        return trim((string)($release['download_url'] ?? '')) !== '';
    }

    private static function apkURL(array $release, string $platform): string
    {
        $url = trim((string)($release['download_url'] ?? ''));
        return $url;
    }

    private static function validatedSHA(string $value, string $label): string
    {
        $sha = strtolower(trim($value));
        if ($sha !== '' && !preg_match('/^[a-f0-9]{64}$/', $sha)) throw new \InvalidArgumentException($label . ' 格式无效');
        return $sha;
    }

    private static function sortReleases(array &$releases): void
    {
        usort($releases, static function (array $left, array $right): int {
            $buildOrder = (int)$right['build_number'] <=> (int)$left['build_number'];
            if ($buildOrder !== 0) return $buildOrder;
            $versionOrder = version_compare((string)$right['version_name'], (string)$left['version_name']);
            if ($versionOrder !== 0) return $versionOrder;
            return (int)$right['id'] <=> (int)$left['id'];
        });
    }

    private static function isHttps(string $url): bool
    {
        return filter_var($url, FILTER_VALIDATE_URL) !== false && strtolower((string)parse_url($url, PHP_URL_SCHEME)) === 'https';
    }
}
