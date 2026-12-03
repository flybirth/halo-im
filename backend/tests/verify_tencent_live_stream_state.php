<?php

declare(strict_types=1);

// Exercise the installed Tencent TC3 signer and response/error parsing against
// an inert HTTP client. All credentials/streams are synthetic; no DB or network.
namespace Linkx\Tests\LiveStreamState {
    final class Fixture {
        public static array $requests = [];
        public static $response = [];
        public static int $status = 200;
        public static function reset($response, int $status = 200): void {
            self::$requests = []; self::$response = $response; self::$status = $status;
        }
    }
}

namespace GuzzleHttp {
    final class Client {
        private array $options;
        public function __construct(array $options) { $this->options = $options; }
        public function post(string $uri, array $options): object {
            \Linkx\Tests\LiveStreamState\Fixture::$requests[] = ['client' => $this->options, 'uri' => $uri, 'request' => $options];
            $response = \Linkx\Tests\LiveStreamState\Fixture::$response;
            if ($response instanceof \Throwable) throw $response;
            return new class($response, \Linkx\Tests\LiveStreamState\Fixture::$status) {
                private $response;
                private int $status;
                public function __construct($response, int $status) { $this->response = $response; $this->status = $status; }
                public function getStatusCode(): int { return $this->status; }
                public function getReasonPhrase(): string { return $this->status === 200 ? 'OK' : 'HTTP Error'; }
                public function getBody(): self { return $this; }
                public function getContents(): string { return is_string($this->response) ? $this->response : json_encode($this->response); }
            };
        }
    }
}

namespace {
    use Linkx\Tests\LiveStreamState\Fixture as F;
    use app\service\TencentLiveService;

    spl_autoload_register(static function (string $class): void {
        if (strncmp($class, 'TencentCloud\\', 13) !== 0) return;
        $path = dirname(__DIR__) . '/vendor/tencentcloud/tencentcloud-sdk-php/src/' . str_replace('\\', '/', $class) . '.php';
        if (is_file($path)) require $path;
    });
    require dirname(__DIR__) . '/app/service/TencentLiveService.php';

    final class FixtureLiveService extends TencentLiveService {
        public array $fixtureConfig;
        public bool $configurationError = false;
        public function __construct(array $config) { $this->fixtureConfig = $config; }
        public function config(): array {
            if ($this->configurationError) throw new \RuntimeException('synthetic-private-configuration');
            return $this->fixtureConfig;
        }
    }
    function env(string $name, $default = null) { return $GLOBALS['fixture_environment'][$name] ?? $default; }

    $checks = 0;
    $same = static function ($expected, $actual, string $message) use (&$checks): void {
        ++$checks;
        if ($expected !== $actual) throw new \RuntimeException($message);
    };
    $config = [
        'push_domain' => 'push.example.test', 'playback_domain' => 'play.example.test',
        'app_name' => 'live', 'secret_id' => 'synthetic-id', 'secret_key' => 'synthetic-key',
        'auth_key' => 'synthetic-playback-only', 'state_query_timeout' => 3,
    ];
    $service = new FixtureLiveService($config);
    $requestId = '01234567-89ab-cdef-0123-456789abcdef';
    $stream = 'live_synthetic_state_test';

    F::reset([]);
    $same(['configured' => true, 'reason' => 'ready'], $service->streamStateReadiness(), 'Readiness succeeds on configuration only');
    $same([], F::$requests, 'Readiness never calls cloud');
    foreach (['active', 'inactive', 'forbid'] as $state) {
        F::reset(['Response' => ['StreamState' => $state, 'RequestId' => $requestId, 'IgnoredPrivateField' => 'synthetic-private']]);
        $same(['state' => $state, 'request_id' => $requestId], $service->queryStreamState($stream), 'Exact provider states and request ID retained; extra fields dropped');
        $same(1, count(F::$requests), 'One read request; no automatic retry or stop');
        $request = F::$requests[0];
        $same('https://live.tencentcloudapi.com', $request['client']['base_uri'], 'Endpoint fixed to Tencent HTTPS');
        $same('DescribeLiveStreamState', $request['request']['headers']['X-TC-Action'], 'Only read-only cloud action');
        $same('2018-08-01', $request['request']['headers']['X-TC-Version'], 'Correct API version');
        $same(false, isset($request['request']['headers']['X-TC-Region']), 'Cloud live does not need Region');
        $same(true, str_starts_with($request['request']['headers']['Authorization'], 'TC3-HMAC-SHA256 Credential=synthetic-id/'), 'Installed SDK signs using TC3');
        $same(['AppName' => 'live', 'DomainName' => 'push.example.test', 'StreamName' => $stream], json_decode($request['request']['body'], true), 'Payload encoded exactly once and uses PUSH domain');
        $same(3, $request['request']['timeout'], 'Bounded request timeout');
        $same(false, $request['request']['allow_redirects'], 'Signed request cannot follow redirect');
    }

    foreach (['', '../stream', 'stream?key=private', "stream\n", str_repeat('a', 129)] as $invalid) {
        F::reset([]);
        $same(['state' => 'unknown', 'reason' => 'invalid_stream_id'], $service->queryStreamState($invalid), 'Invalid stream is unknown');
        $same([], F::$requests, 'Invalid stream sends no request');
    }
    foreach ([
        ['push_domain', '', 'missing_push_domain'],
        ['secret_id', '', 'missing_credentials'],
        ['secret_key', '', 'missing_credentials'],
        ['push_domain', 'https://push.example.test', 'configuration_invalid'],
        ['push_domain', 'push.example.test/path', 'configuration_invalid'],
        ['push_domain', 'user@push.example.test', 'configuration_invalid'],
        ['app_name', '../live', 'configuration_invalid'],
    ] as [$key, $value, $reason]) {
        $service->fixtureConfig = array_replace($config, [$key => $value]); F::reset([]);
        $same(['configured' => false, 'reason' => $reason], $service->streamStateReadiness(), 'Missing/invalid readiness classified');
        $same(['state' => 'unknown', 'reason' => $reason], $service->queryStreamState($stream), 'Never infer offline from configuration');
        $same([], F::$requests, 'Missing configuration cannot send cloud request');
    }
    $service->fixtureConfig = $config;
    foreach ([null, '', 'offline', 'Active', 0, false, ['inactive']] as $unknown) {
        F::reset(['Response' => ['StreamState' => $unknown, 'RequestId' => $requestId]]);
        $same(['state' => 'unknown', 'reason' => 'malformed_response', 'request_id' => $requestId], $service->queryStreamState($stream), 'Unrecognized provider state cannot expire room');
    }
    F::reset(['Response' => ['StreamState' => 'active', 'RequestId' => 'synthetic-private-key-or-url']]);
    $same(['state' => 'active'], $service->queryStreamState($stream), 'Unsafe request IDs are dropped');

    foreach ([
        'AuthFailure.SignatureFailure' => 'permission_denied',
        'UnauthorizedOperation' => 'permission_denied',
        'RequestLimitExceeded' => 'rate_limited',
        'ResourceNotFound.StreamNotExist' => 'provider_error',
        'ResourceNotFound.StopService' => 'provider_error',
        'FailedOperation' => 'provider_error',
        'InternalError' => 'provider_error',
    ] as $code => $reason) {
        F::reset(['Response' => ['Error' => ['Code' => $code, 'Message' => 'synthetic-private-signature-and-token'], 'RequestId' => $requestId]]);
        $same(['state' => 'unknown', 'reason' => $reason, 'request_id' => $requestId], $service->queryStreamState($stream), 'API rejection always unknown with safe classification');
        $same(1, count(F::$requests), 'Rejection never triggers another action');
    }
    foreach ([
        ['cURL error 28: synthetic timeout with private request', 'timeout'],
        ['synthetic DNS/connection error with private request', 'transport_error'],
    ] as [$message, $reason]) {
        F::reset(new \RuntimeException($message));
        $same(['state' => 'unknown', 'reason' => $reason], $service->queryStreamState($stream), 'Wrapped transport error safely classified');
    }
    F::reset(['Response' => ['StreamState' => 'inactive']], 503);
    $same(['state' => 'unknown', 'reason' => 'provider_error'], $service->queryStreamState($stream), 'HTTP failure cannot assert offline even if body says inactive');
    // Promote SDK JSON warnings to exceptions for this fixture so malformed
    // payloads exercise the Throwable fallback without noisy diagnostic output.
    set_error_handler(static function ($severity, $message): void { throw new \ErrorException('Malformed SDK fixture response', 0, $severity); });
    foreach (['not json', 'null', '{"Other":[]}', '{"Response":null}', '{"Response":"inactive"}'] as $malformed) {
        F::reset($malformed);
        $same('unknown', $service->queryStreamState($stream)['state'], 'Malformed wire response cannot close room');
    }
    restore_error_handler();
    $service->configurationError = true;
    $same(['configured' => false, 'reason' => 'configuration_unavailable'], $service->streamStateReadiness(), 'Readiness config error is safe');
    $same(['state' => 'unknown', 'reason' => 'query_failed'], $service->queryStreamState($stream), 'Config exception cannot close room');
    $service->configurationError = false;
    foreach ([-10 => 1, 100 => 5] as $timeout => $clamped) {
        $service->fixtureConfig = array_replace($config, ['state_query_timeout' => $timeout]);
        F::reset(['Response' => ['StreamState' => 'active']]); $service->queryStreamState($stream);
        $same($clamped, F::$requests[0]['request']['timeout'], 'Timeout cannot escape 1-5 seconds');
    }
    $service->fixtureConfig = array_replace($config, ['secret_token' => 'synthetic-temporary-token']);
    F::reset(['Response' => ['StreamState' => 'active']]); $service->queryStreamState($stream);
    $same('synthetic-temporary-token', F::$requests[0]['request']['headers']['X-TC-Token'], 'Temporary CAM session token supported');

    $loadConfig = static function (array $environment): array {
        $GLOBALS['fixture_environment'] = $environment;
        return require dirname(__DIR__) . '/config/tencent_live.php';
    };
    $loaded = $loadConfig([]);
    $same('', $loaded['push_domain'], 'Push domain never defaults to a different account');
    $same('', $loaded['secret_key'], 'API key never inferred from a playback or RTC key');
    $cloud = ['TENCENT_CLOUD_SECRET_ID' => 'synthetic-cloud-id', 'TENCENT_CLOUD_SECRET_KEY' => 'synthetic-cloud-key', 'TENCENT_CLOUD_TOKEN' => 'synthetic-cloud-token'];
    $loaded = $loadConfig($cloud);
    $same(['synthetic-cloud-id', 'synthetic-cloud-key', 'synthetic-cloud-token'], [$loaded['secret_id'], $loaded['secret_key'], $loaded['secret_token']], 'Complete CLOUD credential namespace reused');
    $loaded = $loadConfig($cloud + ['TENCENT_LIVE_SECRET_ID' => 'synthetic-live-id']);
    $same(['synthetic-live-id', '', ''], [$loaded['secret_id'], $loaded['secret_key'], $loaded['secret_token']], 'Partial LIVE never silently borrows CLOUD key/token');
    $loaded = $loadConfig($cloud + ['TENCENT_LIVE_SECRET_KEY' => 'synthetic-live-key']);
    $same(['', 'synthetic-live-key', ''], [$loaded['secret_id'], $loaded['secret_key'], $loaded['secret_token']], 'Reverse partial LIVE pair also fails closed');
    $loaded = $loadConfig($cloud + ['TENCENT_LIVE_SECRET_ID' => 'synthetic-live-id', 'TENCENT_LIVE_SECRET_KEY' => 'synthetic-live-key']);
    $same(['synthetic-live-id', 'synthetic-live-key'], [$loaded['secret_id'], $loaded['secret_key']], 'Dedicated LIVE pair takes priority');
    $loaded = $loadConfig(['TENCENT_RTC_SECRET_KEY' => 'synthetic-rtc-key', 'TENCENT_LIVE_AUTH_KEY' => 'synthetic-play-key']);
    $same(['', ''], [$loaded['secret_id'], $loaded['secret_key']], 'TRTC/playback secrets cannot sign cloud API');
    $same(5, $loadConfig(['TENCENT_LIVE_STATE_QUERY_TIMEOUT' => 60])['state_query_timeout'], 'Config timeout capped for worker budget');

    echo json_encode(['status' => 'PASS', 'ok' => true, 'checks' => $checks, 'transport' => 'inert_fixture', 'sdk' => 'installed_tencent_tc3', 'cloud_writes' => 0, 'database_access' => false], JSON_PRETTY_PRINT) . PHP_EOL;
}
