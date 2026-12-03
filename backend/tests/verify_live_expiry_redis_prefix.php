<?php
declare(strict_types=1);

spl_autoload_register(static function (string $class): void {
    if (str_starts_with($class, 'Predis\\')) {
        $file = dirname(__DIR__) . '/vendor/predis/predis/src/' . str_replace('\\', '/', substr($class, 7)) . '.php';
        if (is_file($file)) require $file;
    }
});
require dirname(__DIR__) . '/app/service/TencentLiveService.php';
require dirname(__DIR__) . '/app/service/LiveExpiryService.php';

/** Exercise installed Predis prefix processing without opening any connection. */
final class LiveExpiryPrefixRedis extends \Predis\Client
{
    public array $recorded = [];
    public function executeCommand(\Predis\Command\CommandInterface $command)
    {
        $this->recorded[] = [$command->getId(), $command->getArguments()];
        return 'synthetic-response';
    }
}

$redis = new LiveExpiryPrefixRedis([], ['prefix' => 'qa-installed-prefix:']);
$service = new \app\service\LiveExpiryService(null, $redis);
$raw = new ReflectionMethod($service, 'raw');
$checks = 0;
$same = static function ($expected, $actual) use (&$checks): void {
    ++$checks;
    if ($expected !== $actual) throw new RuntimeException('Redis prefix contract failed');
};
try {
    $raw->invoke($service, ['SET', 'live:expiry:lease', 'synthetic-token', 'NX', 'EX', '60']);
    $redis->get('live:expiry:lease');
    $same('SET', $redis->recorded[0][0]);
    $same('qa-installed-prefix:live:expiry:lease', $redis->recorded[0][1][0]);
    $same($redis->recorded[0][1][0], $redis->recorded[1][1][0]);
    $raw->invoke($service, ['EVAL', 'return redis.call("get",KEYS[1])', '1', 'live:expiry:lease', 'synthetic-token']);
    $same('EVAL', $redis->recorded[2][0]);
    $same('qa-installed-prefix:live:expiry:lease', $redis->recorded[2][1][2]);
    $same('synthetic-token', $redis->recorded[2][1][3]);
    $redis->setex('live:expiry:observation:synthetic', 600, '{}');
    $same('qa-installed-prefix:live:expiry:observation:synthetic', $redis->recorded[3][1][0]);
    echo json_encode(['status' => 'PASS', 'checks' => $checks, 'driver' => 'installed_predis', 'network_access' => false]) . "\n";
} catch (Throwable $error) {
    echo json_encode(['status' => 'FAIL', 'checks' => $checks]) . "\n";
    exit(1);
}
