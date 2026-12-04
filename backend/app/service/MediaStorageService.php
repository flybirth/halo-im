<?php

namespace app\service;

use Aws\S3\S3Client;
use think\facade\Config;

class MediaStorageService
{
    private const ANDROID_RELEASE_OBJECT_KEY = 'releases/android/lxim.apk';
    private const MAX_FILE_BYTES = 5242880;
    private const MAX_IMAGE_EDGE = 8192;
    private const ALLOWED_MIME_TYPES = [
        'image/jpeg' => 'jpg',
        'image/png' => 'png',
        'image/gif' => 'gif',
        'image/webp' => 'webp',
    ];

    private static ?S3Client $s3Client = null;

    public static function storeAvatar($file, string $scope, string $owner): array
    {
        if (!in_array($scope, ['avatars', 'group-avatars'], true)) {
            throw new \InvalidArgumentException('Invalid avatar storage scope');
        }

        $image = self::inspectImage($file);
        $ownerKey = substr(hash('sha256', $owner), 0, 24);
        $filename = date('YmdHis') . '_' . bin2hex(random_bytes(12)) . '.' . $image['extension'];
        $objectKey = $scope . '/' . $ownerKey . '/' . date('Y/m') . '/' . $filename;

        if (self::driver() === 's3') {
            self::putS3Object($objectKey, $image['path'], $image['mime'], 'avatar');
            return [
                'driver' => 's3',
                'key' => $objectKey,
                'url' => self::avatarUrl($objectKey),
            ];
        }

        $directory = public_path() . 'uploads' . DIRECTORY_SEPARATOR . $scope;
        if (!is_dir($directory) && !mkdir($directory, 0755, true) && !is_dir($directory)) {
            throw new \RuntimeException('Avatar directory could not be created');
        }
        $file->move($directory, $filename);
        $localPath = $directory . DIRECTORY_SEPARATOR . $filename;
        $baseUrl = $scope === 'avatars'
            ? SystemConfigService::get('avatar_base_url', 'https://linkx.buzz/uploads/avatars')
            : SystemConfigService::get('group_avatar_base_url', 'https://linkx.buzz/uploads/group-avatars');

        return [
            'driver' => 'local',
            'path' => $localPath,
            'url' => rtrim((string)$baseUrl, '/') . '/' . $filename,
        ];
    }

    /**
     * Store a Discover icon or recommendation image. Production uses S3 and
     * returns a stable signed proxy URL so the bucket can remain private.
     */
    public static function storeDiscoverImage($file, string $scope): array
    {
        if (!in_array($scope, ['icons', 'ads'], true)) {
            throw new \InvalidArgumentException('Invalid Discover image scope');
        }

        $maxBytes = $scope === 'icons' ? 2 * 1024 * 1024 : self::MAX_FILE_BYTES;
        if (!$file || !method_exists($file, 'getSize') || (int)$file->getSize() <= 0) {
            throw new \InvalidArgumentException('Please select an image file');
        }
        if ((int)$file->getSize() > $maxBytes) {
            throw new \InvalidArgumentException($scope === 'icons' ? 'Icon cannot exceed 2 MB' : 'Recommendation image cannot exceed 5 MB');
        }

        $image = self::inspectImage($file);
        $filename = date('YmdHis') . '_' . bin2hex(random_bytes(12)) . '.' . $image['extension'];
        $objectKey = 'discover/' . $scope . '/' . date('Y/m') . '/' . $filename;

        if (self::driver() === 's3') {
            self::putS3Object($objectKey, $image['path'], $image['mime'], 'discover-' . $scope);
            return [
                'driver' => 's3',
                'key' => $objectKey,
                'url' => self::discoverUrl($objectKey),
            ];
        }

        $directory = public_path() . 'uploads' . DIRECTORY_SEPARATOR . 'discover-' . $scope;
        if (!is_dir($directory) && !mkdir($directory, 0755, true) && !is_dir($directory)) {
            throw new \RuntimeException('Discover image directory could not be created');
        }
        $file->move($directory, $filename);
        $baseUrl = $scope === 'icons'
            ? SystemConfigService::get('discover_icon_base_url', 'https://linkx.buzz/uploads/discover-icons')
            : SystemConfigService::get('discover_ad_base_url', 'https://linkx.buzz/uploads/discover-ads');

        return [
            'driver' => 'local',
            'path' => $directory . DIRECTORY_SEPARATOR . $filename,
            'url' => rtrim((string)$baseUrl, '/') . '/' . $filename,
        ];
    }

    public static function delete(array $asset): void
    {
        try {
            if (($asset['driver'] ?? '') === 's3' && !empty($asset['key'])) {
                self::client()->deleteObject([
                    'Bucket' => self::bucket(),
                    'Key' => (string)$asset['key'],
                ]);
                return;
            }
            if (($asset['driver'] ?? '') === 'local' && !empty($asset['path']) && is_file($asset['path'])) {
                @unlink($asset['path']);
            }
        } catch (\Throwable $e) {
            // Cleanup is best-effort and must not hide the original failure.
        }
    }

    public static function getAvatar(string $token): array
    {
        if (self::driver() !== 's3') {
            throw new \RuntimeException('S3 media storage is not enabled');
        }
        $objectKey = self::objectKeyFromToken($token);
        $result = self::client()->getObject([
            'Bucket' => self::bucket(),
            'Key' => $objectKey,
        ]);

        return [
            'body' => (string)$result['Body'],
            'content_type' => (string)($result['ContentType'] ?? 'application/octet-stream'),
            'content_length' => (int)($result['ContentLength'] ?? 0),
            'etag' => (string)($result['ETag'] ?? ''),
            'last_modified' => $result['LastModified'] ?? null,
        ];
    }

    public static function getDiscover(string $token): array
    {
        if (self::driver() !== 's3') {
            throw new \RuntimeException('S3 media storage is not enabled');
        }
        $objectKey = self::discoverObjectKeyFromToken($token);
        $result = self::client()->getObject([
            'Bucket' => self::bucket(),
            'Key' => $objectKey,
        ]);

        return [
            'body' => (string)$result['Body'],
            'content_type' => (string)($result['ContentType'] ?? 'application/octet-stream'),
            'content_length' => (int)($result['ContentLength'] ?? 0),
            'etag' => (string)($result['ETag'] ?? ''),
            'last_modified' => $result['LastModified'] ?? null,
        ];
    }

    public static function presignedAndroidDownloadUrl(int $expiresSeconds = 900): string
    {
        if (self::driver() !== 's3') {
            throw new \RuntimeException('S3 media storage is not enabled');
        }

        $expiresSeconds = max(60, min(900, $expiresSeconds));
        $command = self::client()->getCommand('GetObject', [
            'Bucket' => self::bucket(),
            'Key' => self::ANDROID_RELEASE_OBJECT_KEY,
            'ResponseContentType' => 'application/vnd.android.package-archive',
            'ResponseContentDisposition' => 'attachment; filename="lxim.apk"',
        ]);

        return (string) self::client()
            ->createPresignedRequest($command, '+' . $expiresSeconds . ' seconds')
            ->getUri();
    }

    public static function presignedAndroidReleaseUrl(string $objectKey, int $expiresSeconds = 900): string
    {
        if (!preg_match('~^releases/android/[A-Za-z0-9][A-Za-z0-9._/-]{0,480}\.apk$~', $objectKey)) {
            throw new \RuntimeException('Invalid Android release object key');
        }
        if (self::driver() !== 's3') throw new \RuntimeException('S3 media storage is not enabled');
        $expiresSeconds = max(60, min(900, $expiresSeconds));
        $command = self::client()->getCommand('GetObject', [
            'Bucket' => self::bucket(), 'Key' => $objectKey,
            'ResponseContentType' => 'application/vnd.android.package-archive',
            'ResponseContentDisposition' => 'attachment; filename="lxim.apk"',
        ]);
        return (string)self::client()->createPresignedRequest($command, '+' . $expiresSeconds . ' seconds')->getUri();
    }

    public static function avatarUrl(string $objectKey): string
    {
        self::assertAvatarObjectKey($objectKey);
        $baseUrl = (string)Config::get('media_storage.avatar_public_url', '');
        if (!preg_match('~^https://[a-z0-9.-]+(?:/[^?#]*)?$~i', $baseUrl)) {
            throw new \RuntimeException('MEDIA_AVATAR_PUBLIC_URL must be an HTTPS URL');
        }
        return $baseUrl . '?id=' . rawurlencode(self::tokenForObjectKey($objectKey));
    }

    public static function discoverUrl(string $objectKey): string
    {
        self::assertDiscoverObjectKey($objectKey);
        $baseUrl = (string)Config::get(
            'media_storage.discover_public_url',
            'https://linkx.buzz/front/api/media/discover'
        );
        if (!preg_match('~^https://[a-z0-9.-]+(?:/[^?#]*)?$~i', $baseUrl)) {
            throw new \RuntimeException('MEDIA_DISCOVER_PUBLIC_URL must be an HTTPS URL');
        }
        return rtrim($baseUrl, '/') . '?id=' . rawurlencode(self::tokenForDiscoverObjectKey($objectKey));
    }

    public static function tokenForObjectKey(string $objectKey): string
    {
        self::assertAvatarObjectKey($objectKey);
        return self::tokenForKey($objectKey);
    }

    public static function tokenForDiscoverObjectKey(string $objectKey): string
    {
        self::assertDiscoverObjectKey($objectKey);
        return self::tokenForKey($objectKey);
    }

    public static function objectKeyFromToken(string $token): string
    {
        $objectKey = self::keyFromToken($token);
        self::assertAvatarObjectKey($objectKey);
        return $objectKey;
    }

    public static function discoverObjectKeyFromToken(string $token): string
    {
        $objectKey = self::keyFromToken($token);
        self::assertDiscoverObjectKey($objectKey);
        return $objectKey;
    }

    private static function keyFromToken(string $token): string
    {
        $parts = explode('.', trim($token), 2);
        if (count($parts) !== 2 || $parts[0] === '' || $parts[1] === '') {
            throw new \InvalidArgumentException('Invalid avatar token');
        }
        $expected = self::base64UrlEncode(hash_hmac('sha256', $parts[0], self::signingSecret(), true));
        if (!hash_equals($expected, $parts[1])) {
            throw new \InvalidArgumentException('Invalid avatar signature');
        }
        return self::base64UrlDecode($parts[0]);
    }

    private static function inspectImage($file): array
    {
        if (!$file || !method_exists($file, 'getSize') || (int)$file->getSize() <= 0) {
            throw new \InvalidArgumentException('Please select an avatar image');
        }
        if ((int)$file->getSize() > self::MAX_FILE_BYTES) {
            throw new \InvalidArgumentException('Avatar image cannot exceed 5 MB');
        }
        $path = method_exists($file, 'getPathname') ? (string)$file->getPathname() : '';
        if ($path === '' || !is_file($path)) {
            throw new \InvalidArgumentException('Avatar upload is incomplete');
        }
        $info = @getimagesize($path);
        $mime = strtolower((string)($info['mime'] ?? ''));
        if (!$info || !isset(self::ALLOWED_MIME_TYPES[$mime])) {
            throw new \InvalidArgumentException('Only JPEG, PNG, GIF, and WebP images are supported');
        }
        if ((int)$info[0] <= 0 || (int)$info[1] <= 0
            || (int)$info[0] > self::MAX_IMAGE_EDGE || (int)$info[1] > self::MAX_IMAGE_EDGE) {
            throw new \InvalidArgumentException('Avatar dimensions are invalid or too large');
        }
        return [
            'path' => $path,
            'mime' => $mime,
            'extension' => self::ALLOWED_MIME_TYPES[$mime],
        ];
    }

    private static function putS3Object(string $objectKey, string $path, string $mime, string $kind): void
    {
        self::client()->putObject([
            'Bucket' => self::bucket(),
            'Key' => $objectKey,
            'SourceFile' => $path,
            'ContentType' => $mime,
            'CacheControl' => 'public, max-age=31536000, immutable',
            'ServerSideEncryption' => 'AES256',
            'Metadata' => ['linkx-media-kind' => $kind],
        ]);
    }

    private static function client(): S3Client
    {
        if (self::$s3Client !== null) {
            return self::$s3Client;
        }
        $region = trim((string)Config::get('media_storage.s3.region', ''));
        if ($region === '') {
            throw new \RuntimeException('AWS_S3_MEDIA_REGION is required');
        }
        $options = [
            'version' => 'latest',
            'region' => $region,
            'use_path_style_endpoint' => (bool)Config::get('media_storage.s3.path_style', false),
        ];
        $endpoint = trim((string)Config::get('media_storage.s3.endpoint', ''));
        if ($endpoint !== '') {
            $options['endpoint'] = $endpoint;
        }
        self::$s3Client = new S3Client($options);
        return self::$s3Client;
    }

    private static function driver(): string
    {
        $driver = strtolower((string)Config::get('media_storage.driver', 'local'));
        if (!in_array($driver, ['local', 's3'], true)) {
            throw new \RuntimeException('Unsupported MEDIA_STORAGE_DRIVER');
        }
        return $driver;
    }

    private static function bucket(): string
    {
        $bucket = trim((string)Config::get('media_storage.s3.bucket', ''));
        if ($bucket === '') {
            throw new \RuntimeException('AWS_S3_MEDIA_BUCKET is required');
        }
        return $bucket;
    }

    private static function signingSecret(): string
    {
        $secret = (string)Config::get('media_storage.url_signing_secret', '');
        if (strlen($secret) < 32) {
            throw new \RuntimeException('MEDIA_URL_SIGNING_SECRET must contain at least 32 characters');
        }
        return $secret;
    }

    private static function assertAvatarObjectKey(string $objectKey): void
    {
        if (!preg_match('#^(avatars|group-avatars)/[a-f0-9]{24}/[0-9]{4}/[0-9]{2}/[0-9]{14}_[a-f0-9]{24}\.(jpg|png|gif|webp)$#', $objectKey)) {
            throw new \InvalidArgumentException('Invalid avatar object key');
        }
    }

    private static function assertDiscoverObjectKey(string $objectKey): void
    {
        if (!preg_match('#^discover/(icons|ads)/[0-9]{4}/[0-9]{2}/[0-9]{14}_[a-f0-9]{24}\.(jpg|png|gif|webp)$#', $objectKey)) {
            throw new \InvalidArgumentException('Invalid Discover image object key');
        }
    }

    private static function tokenForKey(string $objectKey): string
    {
        $payload = self::base64UrlEncode($objectKey);
        $signature = self::base64UrlEncode(hash_hmac('sha256', $payload, self::signingSecret(), true));
        return $payload . '.' . $signature;
    }

    private static function base64UrlEncode(string $value): string
    {
        return rtrim(strtr(base64_encode($value), '+/', '-_'), '=');
    }

    private static function base64UrlDecode(string $value): string
    {
        if (!preg_match('/^[A-Za-z0-9_-]+$/', $value)) {
            throw new \InvalidArgumentException('Invalid avatar token encoding');
        }
        $decoded = base64_decode(strtr($value, '-_', '+/'), true);
        if ($decoded === false) {
            throw new \InvalidArgumentException('Invalid avatar token encoding');
        }
        return $decoded;
    }
}
