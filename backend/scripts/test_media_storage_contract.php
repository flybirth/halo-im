<?php

declare(strict_types=1);

use app\service\MediaStorageService;
use think\facade\Config;

$root = dirname(__DIR__);
require $root . '/vendor/autoload.php';

$app = new think\App($root);
think\Container::setInstance($app);
Config::set([
    'driver' => 's3',
    'avatar_public_url' => 'https://linkx.buzz/front/api/media/avatar',
    'url_signing_secret' => str_repeat('contract-secret-', 3),
    's3' => [
        'bucket' => 'contract-bucket',
        'region' => 'ap-east-1',
        'endpoint' => '',
        'path_style' => false,
    ],
], 'media_storage');

$key = 'avatars/' . str_repeat('a', 24) . '/2026/08/20260814120000_' . str_repeat('b', 24) . '.png';
$token = MediaStorageService::tokenForObjectKey($key);
if (MediaStorageService::objectKeyFromToken($token) !== $key) {
    throw new RuntimeException('Signed avatar token must round-trip to the original object key');
}
if (strpos(MediaStorageService::avatarUrl($key), 'https://linkx.buzz/front/api/media/avatar?id=') !== 0) {
    throw new RuntimeException('Avatar URL must use the stable private-media proxy');
}

$rejected = false;
try {
    MediaStorageService::objectKeyFromToken($token . 'tampered');
} catch (InvalidArgumentException $e) {
    $rejected = true;
}
if (!$rejected) {
    throw new RuntimeException('Tampered avatar tokens must be rejected');
}

$rejected = false;
try {
    MediaStorageService::tokenForObjectKey('../private-object');
} catch (InvalidArgumentException $e) {
    $rejected = true;
}
if (!$rejected) {
    throw new RuntimeException('Non-avatar S3 keys must be rejected');
}

echo "Media storage contract: PASS\n";
