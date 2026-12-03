<?php

declare(strict_types=1);

/**
 * Real test MySQL + Redis integration; cloud state/time/realtime delivery are fixtures.
 * Never executes HTTP controllers, cloud calls, push, real event publication or DDL.
 * All synthetic SQL rows remain in an outer transaction and are rolled back. The
 * service receives ONLY exact IDs created by this process. Redis uses an empty,
 * explicitly supplied test namespace and a command/key-checking forwarding adapter.
 *
 * Reviewed test container invocation (replace digests with reviewed source hashes):
 * php /tmp/REVIEWED_STAGE/tests/verify_live_expiry_integration.php \
 *   --app-root=/var/www/html --source-dir=/tmp/REVIEWED_STAGE/app/service \
 *   --namespace=linkx-live-expiry-test-YYYYMMDD-UNIQUE \
 *   --environment=test.linkx.buzz --allow-synthetic-writes=1 \
 *   --service-sha256=SHA256 --policy-sha256=SHA256
 *
 * No arguments or a non-test runtime fails BEFORE application bootstrap/storage.
 * Raw exceptions, SQL, configuration, cloud URLs and credentials are never printed.
 */

final class LiveExpiryIntegrationChecks
{
    public int $count = 0;
    public string $stage = 'arguments';

    public function same($expected, $actual, string $label): void
    {
        $this->stage = $label;
        ++$this->count;
        if ($expected !== $actual) throw new RuntimeException('Assertion failed');
    }
}

/** The only deliberately substituted output: never touch global realtime Redis keys. */
final class LiveExpiryIntegrationEvents
{
    public static array $allowed = [];
    public static array $events = [];

    public static function publishLive(string $streamId, string $type, array $payload = []): ?array
    {
        if (!isset(self::$allowed[$streamId]) || $type !== 'live.host.expired') {
            throw new LogicException('Unexpected synthetic event');
        }
        $event = ['stream_id' => $streamId, 'type' => $type, 'payload' => $payload];
        self::$events[] = $event;
        return $event;
    }
}

/** Uses actual Redis, but prevents the tested service escaping the test namespace. */
final class LiveExpiryIntegrationRedis
{
    private $redis;
    private string $prefix;
    public array $touched = [];
    public const RELEASE = 'if redis.call("get",KEYS[1]) == ARGV[1] then return redis.call("del",KEYS[1]) else return 0 end';

    public function __construct($redis, string $prefix)
    {
        $this->redis = $redis;
        $this->prefix = $prefix;
    }

    private function key($value): void
    {
        if (!is_string($value) || strpos($value, $this->prefix) !== 0 || strlen($value) <= strlen($this->prefix)) {
            throw new LogicException('Redis key escaped integration namespace');
        }
        $this->touched[$value] = true;
    }

    public function rawCommand(...$arguments)
    {
        $command = strtoupper((string)($arguments[0] ?? ''));
        if ($command === 'SET' && count($arguments) === 6
            && $arguments[3] === 'NX' && $arguments[4] === 'EX'
            && in_array((int)$arguments[5], [60, 900], true)) {
            $this->key($arguments[1]);
        } elseif ($command === 'EVAL' && count($arguments) === 5
            && $arguments[1] === self::RELEASE && (string)$arguments[2] === '1') {
            $this->key($arguments[3]);
        } else {
            throw new LogicException('Unexpected raw Redis command');
        }
        return liveExpiryRaw($this->redis, $arguments);
    }

    public function __call(string $method, array $arguments)
    {
        $command = strtolower($method);
        $arity = ['get' => 1, 'set' => 2, 'setex' => 3, 'del' => 1, 'ttl' => 1];
        if (!isset($arity[$command]) || count($arguments) !== $arity[$command]) {
            throw new LogicException('Unexpected Redis operation');
        }
        $this->key($arguments[0]);
        return $this->redis->$method(...$arguments);
    }
}

function liveExpiryRaw($redis, array $arguments)
{
    return $redis instanceof Predis\Client
        ? $redis->executeRaw($arguments)
        : $redis->rawCommand(...$arguments);
}

function liveExpiryArguments(array $argv): array
{
    $options = [];
    $allowed = ['app-root', 'source-dir', 'namespace', 'environment', 'allow-synthetic-writes', 'service-sha256', 'policy-sha256'];
    foreach (array_slice($argv, 1) as $argument) {
        if (!preg_match('/^--([a-z0-9-]+)=(.+)$/D', $argument, $match)
            || !in_array($match[1], $allowed, true) || isset($options[$match[1]])) {
            throw new InvalidArgumentException('Invalid CLI argument');
        }
        $options[$match[1]] = $match[2];
    }
    if (($options['environment'] ?? '') !== 'test.linkx.buzz'
        || ($options['allow-synthetic-writes'] ?? '') !== '1'
        || !preg_match('/^linkx-live-expiry-test-[a-z0-9][a-z0-9-]{0,47}$/D', $options['namespace'] ?? '')
        || !preg_match('/^[a-f0-9]{64}$/D', $options['service-sha256'] ?? '')
        || !preg_match('/^[a-f0-9]{64}$/D', $options['policy-sha256'] ?? '')) {
        throw new InvalidArgumentException('Explicit reviewed test arguments required');
    }
    return $options;
}

/** Read-only namespace check, never KEYS/FLUSH or a glob passed to DEL. */
function liveExpiryNamespaceEmpty($redis, string $prefix): bool
{
    $cursor = '0';
    do {
        $page = liveExpiryRaw($redis, ['SCAN', $cursor, 'MATCH', $prefix . '*', 'COUNT', '200']);
        if (!is_array($page) || count($page) !== 2 || !is_array($page[1])) {
            throw new RuntimeException('Invalid Redis scan response');
        }
        if ($page[1] !== []) return false;
        $cursor = (string)$page[0];
    } while ($cursor !== '0');
    return true;
}

ini_set('display_errors', '0');
error_reporting(E_ALL & ~E_DEPRECATED & ~E_USER_DEPRECATED);
ob_start();
$checks = new LiveExpiryIntegrationChecks();
$report = ['result' => 'FAIL', 'real_mysql' => false, 'real_redis' => false,
    'cloud_state_fixture' => true, 'clock_fixture' => true, 'realtime_delivery_fixture' => true,
    'race_mode' => 'controlled_db_heartbeat_update_before_row_lock_not_parallel_processes'];
$raw = $redis = $pdo = null;
$ownsNamespace = $transaction = false;
$ids = [];
$prefix = $owner = $creator = '';
$exitCode = 1;

try {
    if (PHP_SAPI !== 'cli') throw new LogicException('CLI required');
    $options = liveExpiryArguments($argv);
    $checks->stage = 'test environment guard';
    if (getenv('ANDROID_PUSH_WS_URL') !== 'wss://test.linkx.buzz/android-push/ws'
        || getenv('DATABASE_HOSTNAME') !== 'mysql-php' || getenv('DATABASE_DATABASE') !== 'openim'
        || getenv('REDIS_HOST') !== 'redis' || !in_array(getenv('REDIS_SELECT'), [false, '', '0'], true)) {
        throw new LogicException('Not the reviewed isolated test runtime');
    }
    $checks->stage = 'source identity';
    $root = realpath($options['app-root'] ?? dirname(__DIR__));
    $source = realpath($options['source-dir'] ?? ($root . '/app/service'));
    if (!$root || !$source || !is_file($root . '/vendor/autoload.php')) throw new RuntimeException('Source unavailable');
    foreach (['LiveExpiryService.php' => 'service-sha256', 'LiveExpiryPolicy.php' => 'policy-sha256'] as $name => $option) {
        $path = $source . DIRECTORY_SEPARATOR . $name;
        if (is_link($path) || !is_file($path) || !hash_equals($options[$option], (string)hash_file('sha256', $path))) {
            throw new RuntimeException('Reviewed artifact mismatch');
        }
        $report[$option] = $options[$option];
    }
    require $root . '/vendor/autoload.php';
    if (class_exists('app\\service\\RealtimeEventService', false)) throw new LogicException('Realtime publisher already loaded');
    class_alias(LiveExpiryIntegrationEvents::class, 'app\\service\\RealtimeEventService');
    require_once $source . '/LiveExpiryPolicy.php';
    require_once $source . '/LiveExpiryService.php';
    $app = new think\App($root . DIRECTORY_SEPARATOR);
    $app->initialize();
    $checks->stage = 'storage configuration';
    $dbConfig = $app->config->get('database.connections.mysql', []);
    $cacheConfig = $app->config->get('cache.stores.redis', []);
    if ($app->config->get('database.default') !== 'mysql'
        || ($dbConfig['type'] ?? '') !== 'mysql' || ($dbConfig['hostname'] ?? '') !== 'mysql-php'
        || ($dbConfig['database'] ?? '') !== 'openim' || ($dbConfig['prefix'] ?? '') !== ''
        || ($cacheConfig['host'] ?? '') !== 'redis' || (int)($cacheConfig['select'] ?? 0) !== 0) {
        throw new LogicException('Storage config differs from test guard');
    }
    $cacheConfig['persistent'] = false;
    $cacheConfig['prefix'] = '';
    $driver = new think\cache\driver\Redis($cacheConfig);
    unset($dbConfig, $cacheConfig);
    $raw = $driver->handler();
    if (!$raw instanceof Redis && !$raw instanceof Predis\Client) throw new RuntimeException('Real Redis driver required');
    $prefix = $options['namespace'] . ':';
    $checks->same(true, liveExpiryNamespaceEmpty($raw, $prefix), 'test namespace initially empty');
    $redis = new LiveExpiryIntegrationRedis($raw, $prefix);
    $owner = bin2hex(random_bytes(16));
    $checks->same(true, (bool)$redis->rawCommand('SET', $prefix . 'test-owner', $owner, 'NX', 'EX', '900'), 'exclusive namespace claim');
    $ownsNamespace = true;
    $report['real_redis'] = true;
    $report['namespace'] = $options['namespace'];
    $tables = think\facade\Db::query(
        'SELECT TABLE_NAME, ENGINE FROM information_schema.tables WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME IN (?, ?)',
        ['live_streams', 'live_cohosts']
    );
    $checks->same(2, count($tables), 'both SQL tables exist');
    foreach ($tables as $table) $checks->same('innodb', strtolower((string)$table['ENGINE']), 'transactional table engine');
    $pdo = think\facade\Db::connect()->getPdo();
    $checks->same('mysql', $pdo->getAttribute(PDO::ATTR_DRIVER_NAME), 'actual MySQL connection');
    $checks->same(false, $pdo->inTransaction(), 'no inherited transaction');
    think\facade\Db::startTrans();
    $transaction = true;
    $report['real_mysql'] = true;
    $checks->same(true, $pdo->inTransaction(), 'synthetic outer transaction active');
    $now = 1800000000;
    $creator = 'qa-live-expiry-' . $owner;
    $guest = 'qa-guest-' . $owner;
    $provider = new class extends app\service\TencentLiveService {
        public array $states = [];
        public int $queries = 0;
        public $beforeReturn = null;
        public function queryStreamState(string $streamId): array
        {
            if (!array_key_exists($streamId, $this->states)) throw new LogicException('Cloud query outside synthetic IDs');
            ++$this->queries;
            if ($this->beforeReturn !== null) {
                $callback = $this->beforeReturn;
                $this->beforeReturn = null;
                $callback($streamId);
            }
            return ['state' => $this->states[$streamId]];
        }
    };
    $service = new app\service\LiveExpiryService($provider, $redis, static function () use (&$now): int { return $now; }, $prefix);
    $make = static function (string $case, int $age, string $status = 'live') use (&$ids, &$now, $owner, $creator, $guest, $provider): string {
        $id = 'qa_live_expiry_' . $owner . '_' . $case;
        if (think\facade\Db::table('live_streams')->where('stream_id', $id)->find()) throw new LogicException('Synthetic collision');
        think\facade\Db::table('live_streams')->insert([
            'stream_id' => $id, 'room_name' => $id, 'creator_id' => $creator,
            'title' => 'QA LIVE EXPIRY - transaction rollback only', 'status' => $status,
            'created_at' => date('Y-m-d H:i:s', $now - 1000), 'updated_at' => date('Y-m-d H:i:s', $now - $age),
            'started_at' => date('Y-m-d H:i:s', $now - 1000), 'host_last_seen_at' => date('Y-m-d H:i:s', $now - $age),
            'screen_presenter_id' => $guest,
        ]);
        $ids[] = $id;
        $provider->states[$id] = 'inactive';
        LiveExpiryIntegrationEvents::$allowed[$id] = true;
        return $id;
    };
    $row = static fn (string $id): array => think\facade\Db::table('live_streams')->where('stream_id', $id)->where('creator_id', $creator)->find();
    $observation = static fn (string $id): string => $prefix . 'observation:' . hash('sha256', $id);
    $run = static function (string $id) use ($service, $checks, $pdo, &$ids): array {
        if (!in_array($id, $ids, true)) throw new LogicException('Run outside owned SQL rows');
        $result = $service->run([$id]);
        $checks->same(true, $pdo->inTransaction(), 'service preserves outer transaction');
        $checks->same(0, $result['failed'] ?? -1, 'service reports no swallowed failure');
        return $result;
    };
    $seedObservation = static function (string $id) use ($redis, $observation, $row, &$now): void {
        $redis->setex($observation($id), 600, json_encode([
            'fingerprint' => app\service\LiveExpiryPolicy::fingerprint($row($id)),
            'state' => 'inactive', 'first_inactive_at' => $now - 40,
        ], JSON_THROW_ON_ERROR));
    };

    foreach (['fresh' => 0, 'boundary' => 180] as $case => $age) {
        $id = $make($case, $age);
        $seedObservation($id);
        $beforeQueries = $provider->queries;
        $checks->same(1, $run($id)['fresh'], $case . ' heartbeat retained');
        $checks->same($beforeQueries, $provider->queries, $case . ' skips cloud query');
        $checks->same('live', $row($id)['status'], $case . ' remains live');
        $checks->same(false, (bool)$redis->get($observation($id)), $case . ' clears prior inactive observation');
    }
    foreach (['active', 'unknown'] as $state) {
        $id = $make($state, 360);
        $provider->states[$id] = $state;
        $seedObservation($id);
        $checks->same(1, $run($id)[$state], $state . ' cloud classification');
        $checks->same('live', $row($id)['status'], $state . ' cannot expire');
        $checks->same(false, (bool)$redis->get($observation($id)), $state . ' clears previous observation');
        $provider->states[$id] = 'inactive';
        $checks->same(1, $run($id)['observing'], $state . ' interruption requires a new first inactive observation');
        $reset = json_decode((string)$redis->get($observation($id)), true, 512, JSON_THROW_ON_ERROR);
        $checks->same($now, $reset['first_inactive_at'], $state . ' resets confirmation clock');
    }

    $inactive = $make('inactive', 360);
    foreach (['approved', 'pending', 'already_left'] as $seat) {
        think\facade\Db::table('live_cohosts')->insert([
            'stream_id' => $inactive, 'user_id' => $guest . '_' . $seat,
            'created_at' => date('Y-m-d H:i:s', $now - 100), 'last_seen_at' => date('Y-m-d H:i:s', $now - 100),
            'status' => $seat === 'already_left' ? 'revoked' : $seat, 'screen_status' => 'approved',
            'left_at' => $seat === 'already_left' ? date('Y-m-d H:i:s', $now - 50) : null,
        ]);
    }
    $leftBefore = think\facade\Db::table('live_cohosts')->where('stream_id', $inactive)->whereNotNull('left_at')->find();
    $checks->same(1, $run($inactive)['observing'], 'first inactive observation preserves room');
    $checks->same('live', $row($inactive)['status'], 'first inactive remains live');
    $first = json_decode((string)$redis->get($observation($inactive)), true, 512, JSON_THROW_ON_ERROR);
    $checks->same($now, $first['first_inactive_at'], 'observation stores controlled clock');
    $checks->same(true, $redis->ttl($observation($inactive)) > 0, 'observation has real Redis expiry');
    $now += 29;
    $checks->same(1, $run($inactive)['observing'], '29 seconds is not confirmation');
    $again = json_decode((string)$redis->get($observation($inactive)), true, 512, JSON_THROW_ON_ERROR);
    $checks->same($first['first_inactive_at'], $again['first_inactive_at'], 'early second check does not reset timer');
    ++$now;
    $checks->same(1, $run($inactive)['expired'], 'two inactive checks separated by 30 seconds expire');
    $checks->same('stopped', $row($inactive)['status'], 'SQL room terminalized');
    $checks->same('', $row($inactive)['screen_presenter_id'], 'screen presenter released');
    $checks->same(date('Y-m-d H:i:s', $now), $row($inactive)['stopped_at'], 'terminal time matches injected clock');
    $checks->same(0, think\facade\Db::table('live_cohosts')->where('stream_id', $inactive)->whereNull('left_at')->count(), 'all open seats closed');
    $seats = think\facade\Db::table('live_cohosts')->where('stream_id', $inactive)->whereIn('user_id', [$guest . '_approved', $guest . '_pending'])->select()->toArray();
    foreach ($seats as $seat) {
        $checks->same('expired', $seat['status'], 'open seat marked expired');
        $checks->same('none', $seat['screen_status'], 'seat screen state released');
        $checks->same(date('Y-m-d H:i:s', $now), $seat['left_at'], 'seat terminal time');
    }
    $checks->same($leftBefore, think\facade\Db::table('live_cohosts')->where('id', $leftBefore['id'])->find(), 'already-left seat preserved');
    $checks->same(false, (bool)$redis->get($observation($inactive)), 'expired observation removed');
    $checks->same(1, count(LiveExpiryIntegrationEvents::$events), 'one isolated terminal event');
    $checks->same('heartbeat_timeout_and_cloud_inactive', LiveExpiryIntegrationEvents::$events[0]['payload']['reason'] ?? '', 'terminal reason');
    $queriesBefore = $provider->queries;
    $checks->same(0, $run($inactive)['checked'], 'repeated expiry is inert');
    $checks->same($queriesBefore, $provider->queries, 'terminal stream not queried again');
    $checks->same(1, count(LiveExpiryIntegrationEvents::$events), 'terminal event not duplicated');

    $race = $make('heartbeat_race', 360);
    $checks->same(1, $run($race)['observing'], 'race first inactive observation');
    $now += 30;
    $provider->beforeReturn = static function (string $id) use ($race, $creator, &$now): void {
        if ($id !== $race) throw new LogicException('Race hook outside owned room');
        think\facade\Db::table('live_streams')->where('stream_id', $race)->where('creator_id', $creator)->update([
            'host_last_seen_at' => date('Y-m-d H:i:s', $now), 'updated_at' => date('Y-m-d H:i:s', $now),
        ]);
    };
    $checks->same(1, $run($race)['raced'], 'row-lock recheck rejects heartbeat restored during cloud query');
    $checks->same('live', $row($race)['status'], 'restored heartbeat remains live');
    $checks->same(false, (bool)$redis->get($observation($race)), 'race observation removed');
    $checks->same(1, count(LiveExpiryIntegrationEvents::$events), 'race emits no terminal event');
    $checks->same(1, $run($race)['fresh'], 'next run recognizes restored heartbeat');

    $leaseRace = $make('lease_race', 360);
    $checks->same(1, $run($leaseRace)['observing'], 'lease race first observation');
    $now += 30;
    $otherLease = 'qa-other-owner-' . $owner;
    $provider->beforeReturn = static function (string $id) use ($leaseRace, $redis, $prefix, $otherLease): void {
        if ($id !== $leaseRace) throw new LogicException('Lease hook outside owned room');
        $redis->setex($prefix . 'lease', 60, $otherLease);
    };
    $checks->same(1, $run($leaseRace)['raced'], 'lost worker lease cannot terminalize');
    $checks->same('live', $row($leaseRace)['status'], 'lost lease leaves room intact');
    $checks->same($otherLease, $redis->get($prefix . 'lease'), 'finally does not delete a replacement lease');
    $checks->same(true, $service->run([$leaseRace])['busy'] ?? false, 'another lease prevents a second worker');
    $checks->same($otherLease, $redis->get($prefix . 'lease'), 'busy return preserves replacement lease');
    $redis->rawCommand('EVAL', LiveExpiryIntegrationRedis::RELEASE, '1', $prefix . 'lease', $otherLease);
    $checks->same(false, (bool)$redis->get($prefix . 'lease'), 'synthetic replacement lease cleaned exactly');

    $stopped = $make('already_stopped', 360, 'stopped');
    $checks->same(0, $run($stopped)['checked'], 'preexisting synthetic terminal is not considered');
    $checks->same('stopped', $row($stopped)['status'], 'terminal state unchanged');
    $checks->same(false, (bool)$redis->get($prefix . 'cursor'), 'exact-ID integration does not advance global scan cursor');
    $checks->same(false, (bool)$redis->get($prefix . 'lease'), 'worker lease released');
    $report['synthetic_streams'] = count($ids);
    $report['cloud_fixture_queries'] = $provider->queries;
    $report['isolated_events'] = count(LiveExpiryIntegrationEvents::$events);
    $report['result'] = 'PASS';
    $exitCode = 0;
} catch (Throwable $error) {
    $report['failed_check'] = $checks->stage;
    $report['error_class'] = get_class($error);
} finally {
    if ($transaction) {
        try {
            if (!$pdo || !$pdo->inTransaction()) throw new RuntimeException('Outer transaction unexpectedly missing');
            think\facade\Db::rollback();
            $checks->same(false, $pdo->inTransaction(), 'outer rollback completed');
            if ($ids) {
                $checks->same(0, think\facade\Db::table('live_streams')->whereIn('stream_id', $ids)->count(), 'synthetic streams absent after rollback');
                $checks->same(0, think\facade\Db::table('live_cohosts')->whereIn('stream_id', $ids)->count(), 'synthetic seats absent after rollback');
            }
            $report['sql_cleanup'] = 'rolled_back';
        } catch (Throwable $error) {
            $report['result'] = 'FAIL';
            $report['sql_cleanup'] = 'failed';
            $report['cleanup_error_class'] = get_class($error);
            $exitCode = 1;
        }
    }
    if ($ownsNamespace && $redis !== null) {
        try {
            if ($redis->get($prefix . 'test-owner') !== $owner) throw new LogicException('Namespace ownership lost');
            $deleted = 0;
            foreach (array_keys($redis->touched) as $key) {
                if ($key !== $prefix . 'test-owner') $deleted += $redis->del($key);
            }
            $deleted += $redis->rawCommand('EVAL', LiveExpiryIntegrationRedis::RELEASE, '1', $prefix . 'test-owner', $owner);
            $checks->same(true, liveExpiryNamespaceEmpty($raw, $prefix), 'only test namespace fully cleaned');
            $report['redis_cleanup_deleted_exact_keys'] = $deleted;
            $report['redis_cleanup'] = 'complete';
        } catch (Throwable $error) {
            $report['result'] = 'FAIL';
            $report['redis_cleanup'] = 'failed';
            $report['cleanup_error_class'] = get_class($error);
            $exitCode = 1;
        }
    }
    if ($raw instanceof Redis) $raw->close();
    elseif ($raw instanceof Predis\Client) $raw->disconnect();
}

$report['checks'] = $checks->count;
$report['incidental_output_suppressed'] = trim((string)ob_get_clean()) !== '';
echo json_encode($report, JSON_UNESCAPED_SLASHES | JSON_THROW_ON_ERROR) . "\n";
exit($exitCode);
