<?php

declare(strict_types=1);

// Executes the real SDK Utils::send/getAdminToken with an inert HTTP client
// and an in-memory token cache. No network, files, real tokens or accounts.
namespace Linkx\Tests\OpenImRetry {
    final class Fixture {
        public static array $requests = [];
        public static array $responses = [];
        public static $duringRequest = null;
        public static function reset(array $responses): void {
            self::$requests = []; self::$responses = $responses; self::$duringRequest = null;
        }
    }
}

namespace GuzzleHttp {
    final class RequestOptions {
        public const CONNECT_TIMEOUT = 'connect_timeout';
        public const TIMEOUT = 'timeout';
        public const JSON = 'json';
        public const HEADERS = 'headers';
    }
    final class Client {
        public function __construct(array $options) {}
        public function post(string $url, array $options): object {
            if (parse_url($url, PHP_URL_HOST) !== 'offline.invalid') throw new \LogicException('Nonfixture transport forbidden');
            $path = parse_url($url, PHP_URL_PATH);
            \Linkx\Tests\OpenImRetry\Fixture::$requests[] = ['path' => $path, 'data' => $options['json'], 'token' => $options['headers']['token'] ?? ''];
            $next = array_shift(\Linkx\Tests\OpenImRetry\Fixture::$responses);
            if (!$next || $next[0] !== $path) throw new \LogicException('Unexpected request or retry');
            if (\Linkx\Tests\OpenImRetry\Fixture::$duringRequest) (\Linkx\Tests\OpenImRetry\Fixture::$duringRequest)();
            return new class($next[1]) {
                private array $response;
                public function __construct(array $response) { $this->response = $response; }
                public function getBody(): self { return $this; }
                public function getContents(): string { return json_encode($this->response); }
            };
        }
    }
}

namespace OpenImSdk\Core {
    final class Validator { public static function validateArray(array $data): array { return $data; } }
    final class TokenManager {
        public const CACHE_TYPE_FILE = 'file';
        public array $tokens = [];
        public int $clears = 0;
        public int $saves = 0;
        public function __construct(...$unused) { if ($unused) throw new \LogicException('Unexpected file-cache initialization'); }
        public function getAdminToken(string $user = 'imAdmin'): ?string { return $this->tokens[$user] ?? null; }
        public function saveAdminToken(string $user, string $token, ?int $expiry = null): bool { ++$this->saves; $this->tokens[$user] = $token; return true; }
        public function clearToken(string $user, bool $admin = false): bool {
            if (!$admin) throw new \LogicException('Unexpected actor token invalidation');
            ++$this->clears; unset($this->tokens[$user]); return true;
        }
    }
}

namespace {
    require dirname(__DIR__) . '/OpenImSdk/src/Core/Config.php';
    require dirname(__DIR__) . '/OpenImSdk/src/Core/Url.php';
    require dirname(__DIR__) . '/OpenImSdk/src/Core/Utils.php';
    use Linkx\Tests\OpenImRetry\Fixture as F;
    use OpenImSdk\Core\Config;
    use OpenImSdk\Core\TokenManager;
    use OpenImSdk\Core\Utils;
    use OpenImSdk\Core\Url;
    Config::setConfig(['host' => 'https://offline.invalid', 'secret' => 'synthetic-secret']);
    $checks = 0;
    $same = static function ($expected, $actual, string $label) use (&$checks): void { ++$checks; if ($expected !== $actual) throw new \RuntimeException($label); };
    $fixture = static function (array $responses): TokenManager {
        F::reset($responses); $cache = new TokenManager(); $cache->tokens['imAdmin'] = 'synthetic-admin-before'; Utils::setTokenManager($cache); return $cache;
    };
    $failure = ['errCode' => 1507, 'errMsg' => 'synthetic rejection'];

    foreach ([Url::$createGroup, Url::$inviteUserToGroup, Url::$kickGroupMember] as $path) {
        $cache = $fixture([[$path, $failure]]);
        $result = Utils::send($path, ['groupID' => 'synthetic-group'], 'synthetic failure', 'synthetic-actor');
        $same($failure, $result, 'Actor rejection returned without modification');
        $same(1, count(F::$requests), 'Actor operation never replayed after 1507');
        $same('synthetic-actor', F::$requests[0]['token'], 'Actor operation uses only the original actor credential');
        $same(0, $cache->clears, 'Actor rejection never clears admin credential');
        $same(0, $cache->saves, 'Actor rejection never acquires an admin credential');
        $same('synthetic-admin-before', $cache->getAdminToken(), 'Existing admin cache remains untouched');
    }

    // An actor-only process must not create the SDK's separate file cache just
    // to classify a failed actor credential or implicitly acquire an admin.
    F::reset([[Url::$createGroup, $failure]]);
    $property = new \ReflectionProperty(Utils::class, 'tokenManager'); $property->setValue(null, null);
    $same($failure, Utils::send(Url::$createGroup, [], 'synthetic failure', 'synthetic-actor'), 'Actor works without initializing admin cache');
    $same(null, $property->getValue(), 'Actor classification does not instantiate a token cache');
    $same(1, count(F::$requests), 'Uninitialized cache does not cause a privileged retry');

    $cache = $fixture([
        [Url::$createGroup, $failure],
        [Url::$getAdminToken, ['errCode' => 0, 'data' => ['token' => 'synthetic-admin-after', 'expireTimeSeconds' => 3600]]],
        [Url::$createGroup, ['errCode' => 0, 'data' => ['ok' => true]]],
    ]);
    $result = Utils::send(Url::$createGroup, ['ownerUserID' => 'synthetic-owner'], 'synthetic failure', 'synthetic-admin-before');
    $same(0, $result['errCode'], 'Known admin request recovers successfully');
    $same([Url::$createGroup, Url::$getAdminToken, Url::$createGroup], array_column(F::$requests, 'path'), 'Admin refresh retains existing one-refresh one-retry flow');
    $same(['synthetic-admin-before', '', 'synthetic-admin-after'], array_column(F::$requests, 'token'), 'Only original admin request gets a refreshed admin credential');
    $same(F::$requests[0]['data'], F::$requests[2]['data'], 'Admin retry preserves exact operation arguments');
    $same(1, $cache->clears, 'Admin cache cleared once'); $same(1, $cache->saves, 'Admin cache saved once');

    $cache = $fixture([[Url::$createGroup, $failure]]);
    $same($failure, Utils::send(Url::$createGroup, [], 'synthetic failure', 'unrecognized-credential'), 'Unrecognized credential cannot claim admin recovery');
    $same(1, count(F::$requests), 'Unknown credential is never elevated');

    foreach ([1501, 1502, 1002] as $code) {
        $error = ['errCode' => $code]; $cache = $fixture([[Url::$createGroup, $error]]);
        $same($error, Utils::send(Url::$createGroup, [], 'synthetic failure', 'synthetic-admin-before'), 'Non-1507 response behavior unchanged');
        $same(1, count(F::$requests), 'Other errors do not create retry loops');
    }

    $cache = $fixture([
        [Url::$createGroup, $failure],
        [Url::$getAdminToken, ['errCode' => 0, 'data' => ['token' => 'synthetic-admin-after']]],
        [Url::$createGroup, $failure],
    ]);
    $same($failure, Utils::send(Url::$createGroup, [], 'synthetic failure', 'synthetic-admin-before'), 'Repeated admin failure remains a failure');
    $same(3, count(F::$requests), 'Admin recovery attempts no second replay');

    // Classification is tied to the credential originally submitted, not a
    // token-cache value that changes while its HTTP request is in flight.
    $cache = $fixture([[Url::$createGroup, $failure]]);
    F::$duringRequest = static function () use ($cache): void { $cache->tokens['imAdmin'] = 'synthetic-actor'; };
    $same($failure, Utils::send(Url::$createGroup, [], 'synthetic failure', 'synthetic-actor'), 'Cache replacement cannot elevate an already-started actor request');
    $same(1, count(F::$requests), 'Credential role remains captured before transport');

    echo json_encode(['result' => 'PASS', 'checks' => $checks, 'evidenceLevel' => 'real-sdk-utils-with-memory-cache-and-inert-http', 'realRequests' => 0, 'realTokensIssued' => 0, 'utilsSha256' => hash_file('sha256', dirname(__DIR__) . '/OpenImSdk/src/Core/Utils.php')], JSON_UNESCAPED_SLASHES) . PHP_EOL;
}
