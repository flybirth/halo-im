<?php

declare(strict_types=1);

// Execute real host heartbeat/start/ready code using an in-memory SQL fixture.
// Interleavings are injected before row-lock/update; NOT a real concurrency or
// SQL integration test. No application bootstrap, network, Redis, or accounts.
namespace Linkx\Tests\LiveHostRace {
    final class Fixture {
        public static array $rows = [];
        public static array $writes = [];
        public static array $events = [];
        public static array $locks = [];
        public static int $depth = 0;
        public static int $rollbacks = 0;
        public static $beforeLock = null;
        public static $beforeUpdate = null;
        public static bool $throwOnUpdate = false;
        public static function reset(string $status = 'live'): void {
            self::$rows = [1 => ['id' => 1, 'stream_id' => 'live_synthetic_original', 'room_name' => 'synthetic-room',
                'creator_id' => 'synthetic-host', 'title' => 'Synthetic broadcast', 'status' => $status,
                'host_last_seen_at' => '2020-01-01 00:00:00', 'updated_at' => '2020-01-01 00:00:00',
                'started_at' => $status === 'starting' ? null : '2020-01-01 00:00:00', 'stopped_at' => null]];
            self::$writes = self::$events = self::$locks = []; self::$depth = self::$rollbacks = 0;
            self::$beforeLock = self::$beforeUpdate = null; self::$throwOnUpdate = false;
        }
        public static function stopOriginal(): void {
            self::$rows[1]['status'] = 'stopped'; self::$rows[1]['stopped_at'] = '2020-01-01 00:01:00';
        }
    }
    final class Query {
        private string $table;
        private array $filters = [];
        private bool $locked = false;
        public function __construct(string $table) { $this->table = $table; }
        public function where(string $key, $value): self { $this->filters[] = [$key, [$value]]; return $this; }
        public function whereIn(string $key, array $values): self { $this->filters[] = [$key, $values]; return $this; }
        public function field(string $fields): self { return $this; }
        public function order(string $field, string $direction): self { return $this; }
        public function lock(bool $lock): self { $this->locked = $lock; return $this; }
        private function matches(array $row): bool {
            foreach ($this->filters as [$key, $values]) if (!in_array($row[$key] ?? null, $values, true)) return false;
            return true;
        }
        public function find(): ?array {
            if ($this->locked) {
                if (Fixture::$depth < 1) throw new \LogicException('Row lock outside transaction');
                Fixture::$locks[] = $this->table;
            }
            if ($this->table === 'users') return ['id' => 1, 'user_id' => 'synthetic-host'];
            if ($this->table === 'live_reservations') return null;
            if ($this->table !== 'live_streams') throw new \LogicException('Unexpected fixture table');
            if ($this->locked) {
                if (Fixture::$depth < 1) throw new \LogicException('Row lock outside transaction');
                if (Fixture::$beforeLock) { $callback = Fixture::$beforeLock; Fixture::$beforeLock = null; $callback(); }
            }
            foreach (array_reverse(Fixture::$rows, true) as $row) if ($this->matches($row)) return $row;
            return null;
        }
        public function update(array $changes): int {
            if ($this->table !== 'live_streams') throw new \LogicException('Unexpected fixture update');
            if (Fixture::$beforeUpdate) { $callback = Fixture::$beforeUpdate; Fixture::$beforeUpdate = null; $callback(); }
            if (Fixture::$throwOnUpdate) throw new \RuntimeException('synthetic-private-SQL-failure');
            $count = 0;
            foreach (Fixture::$rows as $id => $row) if ($this->matches($row)) {
                Fixture::$rows[$id] = array_replace($row, $changes); ++$count;
                Fixture::$writes[] = ['type' => 'update', 'id' => $id, 'changes' => $changes, 'filters' => $this->filters, 'transaction_depth' => Fixture::$depth];
            }
            return $count;
        }
        public function insertGetId(array $row): int {
            if ($this->table !== 'live_streams' || Fixture::$depth < 1) throw new \LogicException('Unexpected fixture insert');
            $id = count(Fixture::$rows) + 1;
            Fixture::$rows[$id] = ['id' => $id, 'started_at' => null, 'stopped_at' => null] + $row;
            Fixture::$writes[] = ['type' => 'insert', 'id' => $id];
            return $id;
        }
    }
}

namespace think\facade {
    final class Db {
        public static function table(string $table): \Linkx\Tests\LiveHostRace\Query { return new \Linkx\Tests\LiveHostRace\Query($table); }
        public static function transaction(callable $callback) {
            $snapshot = \Linkx\Tests\LiveHostRace\Fixture::$rows;
            ++\Linkx\Tests\LiveHostRace\Fixture::$depth;
            try { return $callback(); }
            catch (\Throwable $error) { \Linkx\Tests\LiveHostRace\Fixture::$rows = $snapshot; ++\Linkx\Tests\LiveHostRace\Fixture::$rollbacks; throw $error; }
            finally { --\Linkx\Tests\LiveHostRace\Fixture::$depth; }
        }
    }
}

namespace think {
    final class Request {
        public string $userId;
        private array $data;
        public function __construct(array $data, string $user = 'synthetic-host') { $this->data = $data; $this->userId = $user; }
        public function post(string $key, $default = null) { return $this->data[$key] ?? $default; }
    }
}

namespace app\service {
    final class I18nService {
        public static function ok($request, array $data): array { return ['code' => 0, 'data' => $data]; }
        public static function fail($request, int $code, string $key): array { return ['code' => $code, 'key' => $key]; }
    }
    final class LivePermissionService { public static function current(int $id): array { return ['can_start' => true]; } }
    final class TencentLiveService {
        public function isAvailable(): bool { return true; }
        public function playbackUrl(string $id, string $format): string { return 'fixture://offline/' . $id; }
    }
    final class TencentRtcService {
        public function isAvailable(): bool { return true; }
        public function credentials(string $room, string $user): array { return ['fixture' => true]; }
    }
    final class RealtimeEventService {
        public static function publishLive(string $id, string $type, array $payload): void {
            \Linkx\Tests\LiveHostRace\Fixture::$events[] = ['id' => $id, 'type' => $type];
        }
    }
    final class LiveAudience {
        public static function virtual(): int { return 0; }
    }
    final class LiveReservationService {
        public static string $opens = '';
        public static function audienceOpensAt(string $userId, string $streamId, ?int $now = null): string { return self::$opens; }
        public static function attach(string $userId, string $streamId): void {}
    }
    final class SystemNoticeService {
        public static function liveStarted(array $stream): void {}
    }
}

namespace {
    use Linkx\Tests\LiveHostRace\Fixture as F;
    use app\service\LiveInteractionService as Host;
    if (!function_exists('mb_substr')) {
        require dirname(__DIR__) . '/vendor/symfony/polyfill-mbstring/Mbstring.php';
        require dirname(__DIR__) . '/vendor/symfony/polyfill-mbstring/bootstrap.php';
    }
    require dirname(__DIR__) . '/app/service/LiveExpiryPolicy.php';
    require dirname(__DIR__) . '/app/service/LiveInteractionService.php';
    require dirname(__DIR__) . '/app/controller/LiveController.php';
    $checks = 0;
    $same = static function ($expected, $actual, string $label) use (&$checks): void {
        ++$checks; if ($expected !== $actual) throw new \RuntimeException($label);
    };
    $controller = new app\controller\LiveController();
    $request = new think\Request(['stream_id' => 'live_synthetic_original']);
    foreach (['live', 'starting'] as $state) {
        F::reset($state); $result = Host::touchHost(F::$rows[1]);
        $same($state, $result['status'], 'Heartbeat preserves active lifecycle');
        $same(F::$rows[1], $result, 'Returns current locked record, not candidate snapshot');
        $same(1, count(F::$writes), 'One heartbeat mutation');
        $same(1, F::$writes[0]['transaction_depth'], 'Mutation is within row-lock transaction');
        $same(true, in_array(['status', ['starting', 'live']], F::$writes[0]['filters'], true), 'UPDATE also excludes terminal records');
        $same(false, array_key_exists('status', F::$writes[0]['changes']), 'Heartbeat cannot change lifecycle');
    }
    F::reset(); $stale = F::$rows[1]; F::stopOriginal(); $terminal = F::$rows[1];
    $same(null, Host::touchHost($stale), 'Already stopped candidate is refused');
    $same($terminal, F::$rows[1], 'Stopped timestamps remain untouched');
    $same([], F::$writes, 'No terminal write');
    F::$rows = [];
    $same(null, Host::touchHost($stale), 'Deleted record cannot be recreated by heartbeat');

    F::reset(); F::$beforeLock = static fn () => F::stopOriginal();
    $result = $controller->heartbeat($request);
    $same(404, $result['code'], 'Concurrent stop beats heartbeat and does not return old live');
    $same('stopped', F::$rows[1]['status'], 'Concurrent stop remains terminal');
    $same('2020-01-01 00:00:00', F::$rows[1]['host_last_seen_at'], 'Stopped heartbeats are not refreshed');
    $same([], F::$writes, 'Losing heartbeat makes no write');
    F::reset('starting'); F::$beforeLock = static function (): void { F::$rows[1]['status'] = 'live'; };
    $same('live', $controller->heartbeat($request)['data']['status'], 'Concurrent ready returns current live, not stale starting');
    F::reset('stopped');
    $same(404, $controller->heartbeat($request)['code'], 'Terminal heartbeat rejected before touch');
    F::reset();
    $same(404, $controller->heartbeat(new think\Request(['stream_id' => 'live_synthetic_original'], 'synthetic-other'))['code'], 'Other creator cannot refresh this host');
    $same([], F::$writes, 'Unauthorized heartbeat has no write');

    F::reset(); F::$beforeLock = static fn () => F::stopOriginal();
    $result = $controller->start(new think\Request(['title' => 'Synthetic replacement']));
    $same(0, $result['code'], 'Explicit start can create a replacement after concurrent stop');
    $same(2, $result['data']['id'], 'New start has a different DB identity');
    $same(true, $result['data']['stream_id'] !== 'live_synthetic_original', 'New start has a different cloud stream');
    $same('starting', $result['data']['status'], 'Replacement starts in pending lifecycle');
    $same('stopped', F::$rows[1]['status'], 'Original stopped row is never resurrected');
    $same('2020-01-01 00:00:00', F::$rows[1]['host_last_seen_at'], 'Original stopped heartbeat untouched');
    $same(['insert'], array_column(F::$writes, 'type'), 'Only replacement row inserted');
    $same(['users', 'live_streams'], F::$locks, 'Start retains creator row lock before room lock');
    $same($result['data']['stream_id'], F::$events[0]['id'], 'Event refers only to the replacement');
    $same(2, $controller->start(new think\Request([]))['data']['id'], 'Retry after concurrent stop reuses replacement');
    $same(2, count(F::$rows), 'Repeated start cannot create another active replacement');
    F::reset();
    $same(1, $controller->start(new think\Request([]))['data']['id'], 'Existing live room is reused when still current');
    $same(1, count(F::$rows), 'Normal retry does not create duplicate room');

    F::reset(); F::$beforeUpdate = static fn () => F::stopOriginal();
    $same(409, $controller->ready($request)['code'], 'Stop between ready read and conditional UPDATE wins');
    $same('stopped', F::$rows[1]['status'], 'Ready cannot resurrect terminal row');
    $same([], F::$events, 'Failed ready cannot publish a live event');
    $same(409, $controller->ready($request)['code'], 'Repeated late ready remains terminal');
    F::reset('starting');
    $same('live', $controller->ready($request)['data']['status'], 'Normal ready still works');

    foreach (['heartbeat', 'start'] as $method) {
        F::reset(); F::$throwOnUpdate = true; $thrown = null;
        try { $controller->$method($request); } catch (\Throwable $error) { $thrown = $error; }
        $same(true, $thrown instanceof \RuntimeException, 'Database failure propagates to normal API error boundary');
        $same('synthetic-private-SQL-failure', $thrown->getMessage(), 'Original failure is not replaced or silently swallowed');
        $same([], F::$events, 'Failed transaction does not emit success');
        $same(1, count(F::$rows), 'Failed operation creates no replacement');
        $same('2020-01-01 00:00:00', F::$rows[1]['host_last_seen_at'], 'Failed transaction rolls back heartbeat');
        $same(true, F::$rollbacks > 0, 'Failure follows rollback path');
    }

    F::reset('starting');
    \app\service\LiveReservationService::$opens = '2099-01-01 00:00:00';
    $waiting = $controller->heartbeat($request);
    $same('starting', $waiting['data']['status'], 'Future reservation stays starting on heartbeat');
    $same('starting', F::$rows[1]['status'], 'Future reservation row stays starting');
    $same([], F::$events, 'Future reservation does not announce viewers');

    F::reset('starting');
    \app\service\LiveReservationService::$opens = '';
    $opened = $controller->heartbeat($request);
    $same('live', $opened['data']['status'], 'Heartbeat opens viewers once the reservation time has passed');
    $same('live', F::$rows[1]['status'], 'Due heartbeat writes live');
    $same(['live.ready'], array_column(F::$events, 'type'), 'Due heartbeat publishes ready once');
    $again = $controller->heartbeat($request);
    $same('live', $again['data']['status'], 'Later heartbeat stays live');
    $same(['live.ready'], array_column(F::$events, 'type'), 'Later heartbeat does not publish ready again');
    \app\service\LiveReservationService::$opens = '';
    echo json_encode(['status' => 'PASS', 'checks' => $checks, 'source_execution' => true,
        'storage' => 'in_memory_fixture', 'race' => 'deterministic_interleaving_not_parallel_mysql',
        'network_access' => false, 'external_writes' => false]) . PHP_EOL;
}
