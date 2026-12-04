<?php
declare(strict_types=1);

// Only reads the dedicated test database and DescribeLiveStreamState. Credentials
// arrive through stdin, never through argv, logs, source files or generated URLs.
ini_set('display_errors', '0');
error_reporting(E_ALL & ~E_DEPRECATED & ~E_USER_DEPRECATED);
ob_start();
try {
    if (PHP_SAPI !== 'cli'
        || getenv('ANDROID_PUSH_WS_URL') !== 'wss://test.linkx.buzz/android-push/ws'
        || getenv('DATABASE_HOSTNAME') !== 'mysql-php'
        || getenv('DATABASE_DATABASE') !== 'openim') throw new RuntimeException('Wrong test runtime');
    $options = getopt('', ['stream-id:']);
    $stream = (string)($options['stream-id'] ?? '');
    if (!preg_match('/^live_[a-f0-9]{20}$/D', $stream)) throw new RuntimeException('Invalid stream');
    $input = json_decode(stream_get_contents(STDIN, 8193), true, 4, JSON_THROW_ON_ERROR);
    if (!is_array($input) || count($input) !== 2
        || !preg_match('/^AKID[A-Za-z0-9]{12,64}$/D', (string)($input['secret_id'] ?? ''))
        || !preg_match('/^[A-Za-z0-9]{16,128}$/D', (string)($input['secret_key'] ?? ''))) throw new RuntimeException('Invalid credential shape');
    require '/var/www/html/vendor/autoload.php';
    $app = new \think\App('/var/www/html/'); $app->initialize();
    $config = (array)\think\facade\Config::get('tencent_live', []);
    $config['push_domain'] = '235454.push.tlivecloud.com';
    $config['secret_id'] = $input['secret_id'];
    $config['secret_key'] = $input['secret_key'];
    $config['secret_token'] = '';
    \think\facade\Config::set($config, 'tencent_live');
    unset($input, $config);
    $record = \think\facade\Db::table('live_streams')->where('stream_id', $stream)
        ->field('stream_id,status,host_last_seen_at,started_at,stopped_at')->find();
    $cloud = (new \app\service\TencentLiveService())->queryStreamState($stream);
    ob_end_clean();
    echo json_encode(['read_only' => true, 'checked_at_utc' => gmdate('c'), 'record' => $record,
        'cloud' => $cloud, 'verified_inactive' => in_array($cloud['state'] ?? '', ['inactive', 'forbid'], true),
        'mutation_performed' => false], JSON_UNESCAPED_SLASHES) . "\n";
    exit(($cloud['state'] ?? 'unknown') === 'unknown' ? 3 : 0);
} catch (Throwable $error) {
    if (ob_get_level()) ob_end_clean();
    echo json_encode(['read_only' => true, 'status' => 'FAIL', 'error_class' => get_class($error), 'mutation_performed' => false]) . "\n";
    exit(1);
}
