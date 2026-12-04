<?php
declare(strict_types=1);

// Read-only evidence: exact stream record + Tencent's actual control-plane result.
// No stop/expiry service, generated playback URL, private key or token is printed.
$options = getopt('', ['app-root:', 'stream-id:']);
$root = realpath($options['app-root'] ?? dirname(__DIR__));
$streamId = (string)($options['stream-id'] ?? '');
if (!$root || !preg_match('/^live_[a-f0-9]{20}$/D', $streamId)) exit(2);
try {
    require $root . '/vendor/autoload.php';
    $app = new \think\App($root . '/'); $app->initialize();
    $record = \think\facade\Db::table('live_streams')->where('stream_id', $streamId)
        ->field('stream_id,status,host_last_seen_at,started_at,stopped_at')->find();
    $provider = new \app\service\TencentLiveService();
    $cloud = $provider->queryStreamState($streamId);
    echo json_encode(['read_only' => true, 'record' => $record, 'cloud' => $cloud,
        'verified_inactive' => in_array($cloud['state'] ?? '', ['inactive', 'forbid'], true),
        'mutation_performed' => false], JSON_UNESCAPED_SLASHES) . "\n";
    exit(($cloud['state'] ?? 'unknown') === 'unknown' ? 3 : 0);
} catch (Throwable $error) {
    echo json_encode(['read_only' => true, 'error_class' => get_class($error), 'mutation_performed' => false]) . "\n";
    exit(1);
}
