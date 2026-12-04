<?php

declare(strict_types=1);

/**
 * OFFLINE ACK UNIT TEST ONLY. No App/bootstrap/vendor initialization, sockets,
 * real Redis/Lua, SQL, push notifications, or actual SDK sends are performed.
 * Executes the real controller's private sendCallHistoryMessage method through
 * reflection, with explicit SDK/token/log/cache substitutes defined below.
 * Actual Lua/concurrency coverage lives in verify_call_state_redis.php.
 * Run: php backend/tests/verify_call_history_ack.php
 */

namespace Linkx\Tests\CallHistoryAck {
    final class AssertionFailure extends \RuntimeException {}

    /** Tiny marker fake; these two CAS operations are NOT a Lua integration test. */
    final class MemoryMarkers
    {
        public array $values = [];
        public array $writes = [];

        private function key(string $key): void
        {
            if (!preg_match('/^call:history-message:[a-f0-9]{64}$/D', $key)) {
                throw new \LogicException('ACK test attempted an unexpected marker');
            }
        }

        public function set(string $key, string $value, array $options): bool
        {
            $this->key($key);
            if ($options !== ['NX', 'EX' => 604800]) throw new \LogicException('Unexpected marker reservation options');
            if (array_key_exists($key, $this->values)) return false;
            $this->values[$key] = $value;
            $this->writes[] = ['reserve', $key, $value];
            return true;
        }

        public function get(string $key)
        {
            $this->key($key);
            return $this->values[$key] ?? false;
        }

        public function del(string $key): int
        {
            $this->key($key);
            $existed = array_key_exists($key, $this->values);
            unset($this->values[$key]);
            $this->writes[] = ['delete', $key];
            return $existed ? 1 : 0;
        }

        public function eval(string $script, array $arguments, int $keyCount)
        {
            $success = "if redis.call('GET', KEYS[1]) == ARGV[1] then return redis.call('SET', KEYS[1], ARGV[2], 'EX', 604800) end; return 0";
            $failure = "if redis.call('GET', KEYS[1]) ~= ARGV[1] then return 0 end; if ARGV[2] == '' then return redis.call('DEL', KEYS[1]) end; return redis.call('SET', KEYS[1], ARGV[2], 'EX', 604800)";
            if ($keyCount !== 1 || count($arguments) !== 3 || !in_array($script, [$success, $failure], true)) {
                throw new \LogicException('Marker fake cannot evaluate arbitrary Lua');
            }
            [$key, $owner, $replacement] = $arguments;
            $this->key($key);
            if ($this->get($key) !== $owner) return 0;
            if ($script === $failure && $replacement === '') return $this->del($key);
            $this->values[$key] = $replacement;
            $this->writes[] = ['replace', $key, $replacement];
            return true;
        }
    }

    final class Fixture
    {
        public static ?string $token = 'synthetic-admin-token';
        public static array $ack = [];
        public static bool $transportThrows = false;
        public static array $sends = [];
        public static array $logs = [];
        public static int $tokenReads = 0;
        public static MemoryMarkers $markers;

        public static function reset(): void
        {
            self::$token = 'synthetic-admin-token';
            self::$ack = ['errCode' => 0, 'data' => ['serverMsgID' => 'synthetic-server-message-id']];
            self::$transportThrows = false;
            self::$sends = [];
            self::$logs = [];
            self::$tokenReads = 0;
            self::$markers = new MemoryMarkers();
        }
    }

    final class Checks
    {
        public int $count = 0;
        public string $last = '';

        public function same($expected, $actual, string $label): void
        {
            ++$this->count;
            $this->last = $label;
            if ($expected !== $actual) throw new AssertionFailure($label);
        }

        public function yes(bool $actual, string $label): void { $this->same(true, $actual, $label); }
    }
}

namespace OpenImSdk\Core {
    final class Utils
    {
        public static function getAdminToken(): ?string
        {
            ++\Linkx\Tests\CallHistoryAck\Fixture::$tokenReads;
            return \Linkx\Tests\CallHistoryAck\Fixture::$token;
        }
    }
}

namespace OpenImSdk\Api {
    final class Message
    {
        public function sendMsg(...$arguments): array
        {
            \Linkx\Tests\CallHistoryAck\Fixture::$sends[] = $arguments;
            if (\Linkx\Tests\CallHistoryAck\Fixture::$transportThrows) throw new \RuntimeException('Synthetic SDK transport failure');
            return \Linkx\Tests\CallHistoryAck\Fixture::$ack;
        }
    }
}

namespace think\facade {
    final class Cache
    {
        public static function store(string $name)
        {
            if ($name !== 'redis') throw new \LogicException('Unexpected offline cache');
            return new class {
                public function handler(): \Linkx\Tests\CallHistoryAck\MemoryMarkers { return \Linkx\Tests\CallHistoryAck\Fixture::$markers; }
            };
        }
    }

    final class Log
    {
        public static function __callStatic(string $level, array $arguments): void
        {
            \Linkx\Tests\CallHistoryAck\Fixture::$logs[] = [$level, $arguments];
        }
    }

    final class Db
    {
        public static function __callStatic(string $name, array $arguments) { throw new \LogicException('SQL is forbidden in offline ACK tests'); }
    }

    final class Config
    {
        public static function __callStatic(string $name, array $arguments) { throw new \LogicException('Runtime configuration is forbidden in offline ACK tests'); }
    }
}

namespace {
    use Linkx\Tests\CallHistoryAck\Checks;
    use Linkx\Tests\CallHistoryAck\Fixture;

    if (PHP_SAPI !== 'cli' || count($argv) !== 1) {
        fwrite(STDERR, "Run this offline unit test as a standalone CLI script without arguments.\n");
        exit(1);
    }
    $controllerFile = is_file(__DIR__ . '/CallController.php')
        ? __DIR__ . '/CallController.php'
        : dirname(__DIR__) . '/app/controller/CallController.php';
    require $controllerFile;
    $class = new ReflectionClass(app\controller\CallController::class);
    $controller = $class->newInstanceWithoutConstructor();
    $method = $class->getMethod('sendCallHistoryMessage');
    $method->setAccessible(true);
    $checks = new Checks();
    $passed = [];
    $failures = [];

    $invoke = static function (string $room, ?bool $strict = true) use ($controller, $method): void {
        $arguments = ['synthetic-caller', 'Synthetic caller', '', 'synthetic-callee', '', $room, 'c101', 'no_reply', 0];
        // null deliberately omits the strict argument to exercise its default.
        if ($strict !== null) $arguments[] = $strict;
        $method->invokeArgs($controller, $arguments);
    };
    $marker = static function (string $room) { return Fixture::$markers->get('call:history-message:' . hash('sha256', $room)); };
    $throws = static function (callable $work, string $label) use ($checks): void {
        $caught = false;
        try { $work(); } catch (RuntimeException $error) { $caught = true; }
        $checks->same(true, $caught, $label);
    };
    $test = static function (string $name, callable $work) use (&$passed, &$failures, $checks): void {
        Fixture::reset();
        try { $work(); $passed[] = $name; }
        catch (Throwable $error) { $failures[] = ['case' => $name, 'check' => $checks->last, 'error_class' => get_class($error)]; }
    };

    $test('token_failure_is_retryable', static function () use ($invoke, $marker, $throws, $checks): void {
        $room = 'offline-ack-token-failure';
        Fixture::$token = null;
        $throws(static function () use ($invoke, $room): void { $invoke($room); }, 'strict token failure throws');
        $checks->same(0, count(Fixture::$sends), 'token failure never submits SDK send');
        $checks->same(false, $marker($room), 'token failure releases marker');
        Fixture::$token = 'synthetic-admin-token';
        $invoke($room);
        $checks->same(1, count(Fixture::$sends), 'token recovery permits one retry');
        $checks->same('no_reply', $marker($room), 'token recovery stores acknowledged marker');
    });

    $test('business_rejection_is_retryable', static function () use ($invoke, $marker, $throws, $checks): void {
        $room = 'offline-ack-business-rejection';
        Fixture::$ack = ['errCode' => 500, 'errMsg' => 'Synthetic rejection'];
        $throws(static function () use ($invoke, $room): void { $invoke($room); }, 'strict business rejection throws');
        $checks->same(1, count(Fixture::$sends), 'business rejection submitted once');
        $checks->same(false, $marker($room), 'explicit business rejection releases marker');
        Fixture::$ack = ['errCode' => 0, 'data' => ['serverMsgID' => 'synthetic-accepted-retry']];
        $invoke($room);
        $checks->same(2, count(Fixture::$sends), 'explicit rejection allows corrected retry');
        $checks->same('no_reply', $marker($room), 'corrected retry acknowledged');
    });

    foreach ([
        'empty_ack' => [],
        'zero_code_transport_detail' => ['errCode' => 0, 'errDlt' => 'Synthetic SDK transport error'],
        'missing_message_id' => ['errCode' => 0, 'data' => []],
        'client_message_id_only' => ['errCode' => 0, 'data' => ['clientMsgID' => 'synthetic-client-only']],
    ] as $name => $ack) {
        $test($name . '_is_unknown', static function () use ($name, $ack, $invoke, $marker, $throws, $checks): void {
            $room = 'offline-ack-' . $name;
            Fixture::$ack = $ack;
            $throws(static function () use ($invoke, $room): void { $invoke($room); }, $name . ' strict call throws');
            $checks->same(1, count(Fixture::$sends), $name . ' submitted once');
            $checks->same('unknown:' . $room, $marker($room), $name . ' retains unknown marker');
            Fixture::$ack = ['errCode' => 0, 'data' => ['serverMsgID' => 'synthetic-next-ack']];
            $tokenReads = Fixture::$tokenReads;
            $throws(static function () use ($invoke, $room): void { $invoke($room); }, $name . ' repeat requires reconciliation');
            $checks->same(1, count(Fixture::$sends), $name . ' repeat does not resend');
            $checks->same($tokenReads, Fixture::$tokenReads, $name . ' repeat stops before token acquisition');
            $checks->same('unknown:' . $room, $marker($room), $name . ' repeat preserves unknown state');
        });
    }

    $test('transport_exception_is_unknown', static function () use ($invoke, $marker, $throws, $checks): void {
        $room = 'offline-ack-transport-exception';
        Fixture::$transportThrows = true;
        $throws(static function () use ($invoke, $room): void { $invoke($room); }, 'transport exception becomes strict failure');
        $checks->same('unknown:' . $room, $marker($room), 'transport exception retains unknown marker');
        Fixture::$transportThrows = false;
        $throws(static function () use ($invoke, $room): void { $invoke($room); }, 'unknown transport result is not automatically replayed');
        $checks->same(1, count(Fixture::$sends), 'unknown transport send remains a single attempt');
    });

    $test('server_ack_is_idempotent', static function () use ($invoke, $marker, $checks): void {
        $room = 'offline-ack-server-success';
        $invoke($room);
        $checks->same('no_reply', $marker($room), 'server message ID commits acknowledged marker');
        $checks->same(1, count(Fixture::$sends), 'server ACK submitted exactly once');
        $payload = Fixture::$sends[0];
        $checks->same(110, $payload[8], 'actual controller sends persisted custom history type');
        $body = json_decode($payload[7]['data'], true, 512, JSON_THROW_ON_ERROR);
        $checks->same($room, $body['roomName'], 'actual controller preserves original room ID');
        $checks->same('no_reply', $body['result'], 'actual controller preserves terminal result');
        $invoke($room);
        $checks->same(1, count(Fixture::$sends), 'acknowledged duplicate does not resend');
        $checks->same('no_reply', $marker($room), 'acknowledged duplicate preserves marker');
    });

    foreach (['token', 'business', 'transport', 'empty'] as $failure) {
        $test('default_non_strict_' . $failure, static function () use ($failure, $invoke, $marker, $checks): void {
            $room = 'offline-ack-default-' . $failure;
            if ($failure === 'token') Fixture::$token = null;
            elseif ($failure === 'business') Fixture::$ack = ['errCode' => 500, 'errMsg' => 'Synthetic rejection'];
            elseif ($failure === 'transport') Fixture::$transportThrows = true;
            else Fixture::$ack = [];
            $invoke($room, null);
            $checks->same(false, $marker($room), 'default non-strict failure releases marker without throwing');
            $checks->same($failure === 'token' ? 0 : 1, count(Fixture::$sends), 'default non-strict send count');
        });
    }

    $test('default_non_strict_legacy_ack', static function () use ($invoke, $marker, $checks): void {
        $room = 'offline-ack-default-legacy';
        Fixture::$ack = ['errCode' => 0];
        $invoke($room, null);
        $checks->same('no_reply', $marker($room), 'default mode preserves historical zero-code ACK handling');
        $invoke($room, null);
        $checks->same(1, count(Fixture::$sends), 'default acknowledged duplicate stays deduplicated');
    });

    echo json_encode([
        'result' => $failures ? 'FAIL' : 'PASS',
        'scope' => 'OFFLINE_ACK_UNIT_ONLY_REAL_CONTROLLER_WITH_SDK_AND_MARKER_FAKES',
        'checks' => $checks->count,
        'cases_passed' => count($passed),
        'failures' => $failures,
        'controller_file' => $class->getFileName(),
        'controller_sha256' => hash_file('sha256', $class->getFileName()),
        'real_sends' => 0,
        'real_redis_or_sql_connections' => 0,
    ], JSON_UNESCAPED_SLASHES | JSON_THROW_ON_ERROR) . "\n";
    exit($failures ? 1 : 0);
}
