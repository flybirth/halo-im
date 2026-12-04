<?php

namespace app\service;

/** Tencent COS q-sign. Client part URLs must use this, not an AWS query signature. */
class MediaCosSigner
{
    public function __construct(
        private string $secretId,
        private string $secretKey,
        private string $bucket,
        private string $region
    ) {
        if ($this->secretId === '' || $this->secretKey === '' || $this->bucket === '' || $this->region === '') {
            throw new \InvalidArgumentException('COS signer is incomplete');
        }
    }

    public function host(): string
    {
        return $this->bucket . '.cos.' . $this->region . '.myqcloud.com';
    }

    public function bucket(): string
    {
        return $this->bucket;
    }

    /** Decoded object path. The signature uses this form. */
    public static function objectPath(string $key): string
    {
        return '/' . ltrim($key, '/');
    }

    /** Presigned URL path. Slashes stay literal. */
    public static function encodedPath(string $key): string
    {
        return '/' . self::encodeUriComponent(ltrim($key, '/'), '/');
    }

    /** Multipart part URL path. Slashes are percent-encoded, matching the COS SDK. */
    public static function encodedKey(string $key): string
    {
        return self::encodeUriComponent(ltrim($key, '/'));
    }

    public function authorization(string $method, string $path, array $query, array $headers, int $start, int $end): string
    {
        $signTime = $start . ';' . $end;
        $headerItems = [];
        $headerNames = [];
        foreach ($headers as $name => $value) {
            $encodedName = self::safeUrlEncode(strtolower((string)$name));
            $headerItems[] = [$encodedName, self::safeUrlEncode((string)$value)];
            $headerNames[] = $encodedName;
        }
        usort($headerItems, static fn(array $a, array $b): int => $a[0] <=> $b[0]);
        $headerNames = array_values(array_unique($headerNames));
        sort($headerNames);
        $formatHeaders = implode('&', array_map(static fn(array $item): string => $item[0] . '=' . $item[1], $headerItems));

        $queryItems = [];
        $queryNames = [];
        foreach ($query as $name => $value) {
            $encodedName = self::safeUrlEncode(strtolower((string)$name));
            $queryItems[] = [$encodedName, self::safeUrlEncode((string)$value)];
            $queryNames[] = $encodedName;
        }
        usort($queryItems, static fn(array $a, array $b): int => $a[0] <=> $b[0]);
        $queryNames = array_values(array_unique($queryNames));
        sort($queryNames);
        $formatParameters = implode('&', array_map(static fn(array $item): string => $item[0] . '=' . $item[1], $queryItems));

        $formatString = strtolower($method) . "\n" . $path . "\n" . $formatParameters . "\n" . $formatHeaders . "\n";
        $stringToSign = "sha1\n" . $signTime . "\n" . sha1($formatString) . "\n";
        $signKey = hash_hmac('sha1', $signTime, $this->secretKey);
        $signature = hash_hmac('sha1', $stringToSign, $signKey);

        return implode('&', [
            'q-sign-algorithm=sha1',
            'q-ak=' . $this->secretId,
            'q-sign-time=' . $signTime,
            'q-key-time=' . $signTime,
            'q-header-list=' . implode(';', $headerNames),
            'q-url-param-list=' . implode(';', $queryNames),
            'q-signature=' . $signature,
        ]);
    }

    public function presign(string $method, string $key, int $expires, int $now, array $query = []): string
    {
        $path = self::objectPath($key);
        $auth = $this->authorization($method, $path, $query, ['host' => $this->host()], $now, $now + $expires);
        $extra = self::encodeUriComponent($auth, '&=');
        $url = 'https://' . $this->host() . self::encodedPath($key);
        if ($query !== []) {
            $pairs = [];
            foreach ($query as $name => $value) {
                $pairs[] = rawurlencode((string)$name) . '=' . rawurlencode((string)$value);
            }
            $url .= '?' . implode('&', $pairs) . '&' . $extra;
            return $url;
        }
        return $url . '?' . $extra;
    }

    /**
     * Header signature for one multipart upload. The part query is added by the client after signing.
     *
     * @param int[] $partNumbers
     */
    public function partAuthorization(string $key, string $uploadId, array $partNumbers, int $now): array
    {
        $auth = $this->authorization('PUT', self::objectPath($key), [], ['host' => $this->host()], $now, $now + 86400);
        $parts = [];
        foreach ($partNumbers as $partNumber) {
            $parts[] = [
                'partNumber' => (int)$partNumber,
                'query' => [['key' => 'partNumber', 'values' => [(string)(int)$partNumber]]],
            ];
        }
        return [
            'url' => 'https://' . $this->host() . '/' . self::encodedKey($key),
            'query' => [['key' => 'uploadId', 'values' => [$uploadId]]],
            'header' => [
                ['key' => 'Authorization', 'values' => [$auth]],
                ['key' => 'Host', 'values' => [$this->host()]],
            ],
            'parts' => $parts,
        ];
    }

    public function exists(string $key): bool
    {
        [$status, , $body] = $this->call('HEAD', $key, [], '', [], 4, time());
        if ($status === 200) {
            return true;
        }
        if ($status === 404) {
            return false;
        }
        $code = 'http-' . $status;
        if (preg_match('#<Code>([^<]+)</Code>#', $body, $match)) {
            $code = $match[1];
        }
        throw new \RuntimeException('head failed: ' . $code);
    }

    /**
     * @param array<string, string> $query
     * @param array<string, string> $headers
     * @return array{0:int,1:array<string,string>,2:string}
     */
    public function call(string $method, string $key, array $query, string $body, array $headers, int $timeout, int $now): array
    {
        $signedHeaders = ['host' => $this->host()];
        foreach ($headers as $name => $value) {
            $signedHeaders[strtolower((string)$name)] = (string)$value;
        }
        if ($body !== '') {
            $signedHeaders['content-md5'] = base64_encode(md5($body, true));
        }
        $auth = $this->authorization($method, self::objectPath($key), $query, $signedHeaders, $now, $now + 600);
        $url = 'https://' . $this->host() . self::encodedPath($key);
        if ($query !== []) {
            $pairs = [];
            foreach ($query as $name => $value) {
                $pairs[] = rawurlencode((string)$name) . '=' . rawurlencode((string)$value);
            }
            $url .= '?' . implode('&', $pairs);
        }
        $lines = ['Authorization: ' . $auth];
        foreach ($signedHeaders as $name => $value) {
            if ($name === 'host') {
                continue;
            }
            $lines[] = $name . ': ' . $value;
        }
        $http = [
            'method' => strtoupper($method),
            'header' => implode("\r\n", $lines),
            'timeout' => $timeout,
            'ignore_errors' => true,
            'follow_location' => 0,
            'protocol_version' => 1.1,
        ];
        if ($body !== '') {
            $http['content'] = $body;
        }
        $context = stream_context_create(['http' => $http]);
        $response = @file_get_contents($url, false, $context);
        $rawHeaders = isset($http_response_header) && is_array($http_response_header) ? $http_response_header : [];
        return [self::statusCode($rawHeaders), self::headerMap($rawHeaders), $response === false ? '' : $response];
    }

    public static function encodeUriComponent(string $value, string $excluded = ''): string
    {
        $out = '';
        $length = strlen($value);
        for ($i = 0; $i < $length; $i++) {
            $c = $value[$i];
            $byte = ord($c);
            if (($byte >= 48 && $byte <= 57) || ($byte >= 65 && $byte <= 90) || ($byte >= 97 && $byte <= 122)
                || strpos("-_.!~*'()", $c) !== false || strpos($excluded, $c) !== false) {
                $out .= $c;
                continue;
            }
            $out .= sprintf('%%%02X', $byte);
        }
        return $out;
    }

    public static function safeUrlEncode(string $value): string
    {
        return str_replace(
            ['!', "'", '(', ')', '*'],
            ['%21', '%27', '%28', '%29', '%2A'],
            self::encodeUriComponent($value)
        );
    }

    private static function statusCode(array $headers): int
    {
        if (!isset($headers[0]) || !preg_match('#\s(\d{3})(?:\s|$)#', (string)$headers[0], $match)) {
            return 0;
        }
        return (int)$match[1];
    }

    /** @return array<string, string> */
    private static function headerMap(array $headers): array
    {
        $map = [];
        foreach ($headers as $index => $line) {
            if ($index === 0 || !is_string($line)) {
                continue;
            }
            $colon = strpos($line, ':');
            if ($colon === false) {
                continue;
            }
            $map[strtolower(trim(substr($line, 0, $colon)))] = trim(substr($line, $colon + 1));
        }
        return $map;
    }
}
