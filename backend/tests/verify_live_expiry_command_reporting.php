<?php

declare(strict_types=1);

// Real CLI execute() with inert provider/service/output fixtures. In particular,
// a service may commit one row then fail: FAILED must not claim all were retained.
namespace Linkx\Tests\LiveExpiryCommand {
    final class Fixture {
        public static array $readiness = ['configured' => true, 'reason' => 'ready'];
        public static array $counts = ['checked' => 1, 'expired' => 1, 'failed' => 0, 'unknown' => 0];
        public static bool $readinessFailure = false;
        public static bool $serviceFailure = false;
        public static int $syntheticCommitted = 0;
    }
}
namespace think\console {
    class Command {}
    final class Input {}
    final class Output {
        public array $lines = [];
        public function writeln(string $line): void { $this->lines[] = $line; }
    }
}
namespace app\service {
    final class TencentLiveService {
        public function streamStateReadiness(): array {
            if (\Linkx\Tests\LiveExpiryCommand\Fixture::$readinessFailure) throw new \RuntimeException('synthetic-private-provider-data');
            return \Linkx\Tests\LiveExpiryCommand\Fixture::$readiness;
        }
    }
    final class LiveExpiryService {
        public function __construct($provider) {}
        public function run(): array {
            if (\Linkx\Tests\LiveExpiryCommand\Fixture::$serviceFailure) {
                ++\Linkx\Tests\LiveExpiryCommand\Fixture::$syntheticCommitted;
                throw new \RuntimeException('synthetic-private-SQL-and-token');
            }
            return \Linkx\Tests\LiveExpiryCommand\Fixture::$counts;
        }
    }
}
namespace {
    use Linkx\Tests\LiveExpiryCommand\Fixture as F;
    require dirname(__DIR__) . '/app/command/ExpireLives.php';
    $checks = 0;
    $same = static function ($expected, $actual, string $label) use (&$checks): void {
        ++$checks; if ($expected !== $actual) throw new \RuntimeException($label);
    };
    $run = static function (): array {
        $output = new think\console\Output();
        $method = new \ReflectionMethod(app\command\ExpireLives::class, 'execute');
        $exit = $method->invoke(new app\command\ExpireLives(), new think\console\Input(), $output);
        return [$exit, $output->lines, json_decode($output->lines[0] ?? '', true)];
    };
    [$exit, $lines, $data] = $run();
    $same(0, $exit, 'Successful run exits zero'); $same('PASS', $data['status'], 'Successful run stays PASS');
    $same(1, $data['counts']['expired'], 'Completed counts retained');
    F::$readiness = ['configured' => false, 'reason' => 'missing_credentials'];
    [$exit, $lines, $data] = $run();
    $same(1, $exit, 'Missing credentials remains nonzero'); $same('PARTIAL', $data['status'], 'Missing config cannot claim acceptance');
    F::$readiness = ['configured' => true, 'reason' => 'ready'];
    foreach ([['failed' => 1, 'unknown' => 0], ['failed' => 0, 'unknown' => 1]] as $counts) {
        F::$counts = $counts;
        [$exit, $lines, $data] = $run();
        $same(1, $exit, 'Row failure/unknown is nonzero'); $same('PARTIAL', $data['status'], 'Row failure/unknown is reported');
        $same($counts, $data['counts'], 'Failure counters not swallowed');
    }
    F::$serviceFailure = true;
    [$exit, $lines, $data] = $run();
    $same(1, F::$syntheticCommitted, 'Fixture represents one already committed row');
    $same(1, $exit, 'Partial commit exception is nonzero');
    $same(1, count($lines), 'Exactly one safe failed marker is logged');
    $same('FAILED', $data['status'], 'Exception is explicitly reported');
    $same(false, $data['result_complete'], 'Failure is not complete acceptance');
    $same(true, $data['results_may_be_partial'], 'Does not hide possible earlier mutations');
    $same(false, array_key_exists('records_retained', $data), 'Never promises all records were retained');
    $same('reconcile_streams', $data['failure_stage'], 'Safe failing stage logged');
    $same('RuntimeException', $data['error_class'], 'Safe error class logged');
    $same(false, str_contains($lines[0], 'synthetic-private'), 'Private exception data never logged');
    F::$serviceFailure = false; F::$readinessFailure = true;
    [$exit, $lines, $data] = $run();
    $same(1, $exit, 'Provider failure is nonzero');
    $same('provider_readiness', $data['failure_stage'], 'Provider failure not mislabeled as database failure');
    $same('FAILED', $data['status'], 'Provider exception is recorded');
    $same(false, str_contains($lines[0], 'synthetic-private'), 'Provider private data never logged');
    echo json_encode(['status' => 'PASS', 'checks' => $checks, 'source_execution' => true,
        'provider_and_storage' => 'inert_fixtures', 'network_access' => false, 'external_writes' => false]) . PHP_EOL;
}
