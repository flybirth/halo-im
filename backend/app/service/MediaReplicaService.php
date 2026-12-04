<?php

namespace app\service;

use think\facade\Db;
use think\facade\Log;

class MediaReplicaException extends \RuntimeException
{
    public function __construct(private int $errCode, string $message)
    {
        parent::__construct($message);
    }

    public function errCode(): int
    {
        return $this->errCode;
    }
}

/**
 * Chat uploads write the nearest China-account bucket first: Guangzhou for
 * China hosts, Singapore overseas. Cross-region replication copies both ways.
 */
class MediaReplicaService
{
    private const GUANGZHOU_BUCKET = 'haloim-media-gz';
    private const GUANGZHOU_REGION = 'ap-guangzhou';
    private const SINGAPORE_BUCKET = 'haloim-media-sg';
    private const SINGAPORE_REGION = 'ap-singapore';

    public static function userIdFromToken(string $token): string
    {
        $token = trim($token);
        if ($token === '' || strlen($token) > 4096 || preg_match('/[\r\n\s]/', $token)) {
            throw new MediaReplicaException(1501, 'header must have token');
        }
        $base = rtrim((string)env('openim.api_url', 'http://openim-server:10002'), '/');
        $body = json_encode(['token' => $token]);
        $response = self::http('POST', $base . '/auth/parse_token', [
            'Content-Type: application/json',
            'operationID: media-replica',
            'token: ' . $token,
        ], is_string($body) ? $body : '{}', 4);
        $json = json_decode($response['body'], true);
        if (!is_array($json)) {
            throw new MediaReplicaException(500, 'token check failed');
        }
        if ((int)($json['errCode'] ?? 1) !== 0) {
            $code = (int)($json['errCode'] ?? 1501);
            throw new MediaReplicaException($code > 0 ? $code : 1501, 'token invalid');
        }
        $userId = (string)($json['data']['userID'] ?? $json['data']['userId'] ?? '');
        if ($userId === '' || strlen($userId) > 128 || preg_match('/[\r\n\/]/', $userId)) {
            throw new MediaReplicaException(1501, 'token invalid');
        }
        return $userId;
    }

    /** @return array{minPartSize:int,maxPartSize:int,maxNumSize:int} */
    public static function partLimit(): array
    {
        return MediaReplicaRules::partLimit();
    }

    /** @return array{size:int} */
    public static function partSizeOf(int $size): array
    {
        return ['size' => MediaReplicaRules::partSize($size)];
    }

    /** @param array<string, mixed> $req */
    public static function initiate(string $userId, array $req, string $urlPrefix): array
    {
        $name = (string)($req['name'] ?? '');
        MediaReplicaRules::assertName($name, $userId);
        $hash = strtolower((string)($req['hash'] ?? ''));
        MediaReplicaRules::assertHash($hash);
        $size = self::positiveInt($req['size'] ?? null, 'size must be greater than 0');
        $partSize = MediaReplicaRules::partSize($size);
        $partNumber = MediaReplicaRules::partCount($size, $partSize);
        $maxParts = self::intValue($req['maxParts'] ?? 0);
        if ($maxParts > 0 && $partNumber > 0 && $partNumber < $maxParts) {
            throw new \InvalidArgumentException('too many parts: ' . $partNumber);
        }
        $contentType = self::plain((string)($req['contentType'] ?? ''), 128);
        $cause = self::plain((string)($req['cause'] ?? ''), 64);
        $now = time();
        $key = MediaReplicaRules::hashKey($hash);
        $region = MediaReplicaRules::uploadRegion(
            MediaReplicaRules::prefersSingapore(MediaReplicaRules::hostFromUrlPrefix($urlPrefix))
        );
        $signer = self::signerForRegion($region);
        $peer = self::signerForRegion(self::peerRegion($region));
        if ($signer->exists($key)) {
            self::remember($name, $key, $hash, $size, $contentType, $userId, $cause, $now);
            self::replicateToPeer($key, $region);
            return ['url' => self::publicUrl($urlPrefix, $name)];
        }
        if (self::copyExists($peer, $key)) {
            self::remember($name, $key, $hash, $size, $contentType, $userId, $cause, $now);
            self::replicateToPeer($key, self::peerRegion($region));
            return ['url' => self::publicUrl($urlPrefix, $name)];
        }
        if ($size <= $partSize) {
            $temp = MediaReplicaRules::tempKey($hash, $size, bin2hex(random_bytes(16)), $now);
            $uploadId = MediaReplicaRules::encodeUploadId([
                'type' => 2,
                'key' => $temp,
                'size' => $size,
                'hash' => $hash,
                'region' => $region,
            ]);
            $sign = ['parts' => [[
                'partNumber' => 1,
                'url' => $signer->presign('PUT', $temp, MediaReplicaRules::EXPIRE_SECONDS, $now),
            ]]];
        } else {
            $cosId = self::beginMultipart($signer, $key);
            $uploadId = MediaReplicaRules::encodeUploadId([
                'type' => 1,
                'id' => $cosId,
                'key' => $key,
                'size' => $size,
                'hash' => $hash,
                'region' => $region,
            ]);
            $count = $maxParts < 0 ? $partNumber : $maxParts;
            $numbers = [];
            for ($i = 1; $i <= $count && $i <= $partNumber; $i++) {
                $numbers[] = $i;
            }
            $sign = $numbers === []
                ? ['parts' => []]
                : $signer->partAuthorization($key, $cosId, $numbers, $now);
        }
        return ['upload' => [
            'uploadID' => $uploadId,
            'partSize' => $partSize,
            'sign' => $sign,
            'expireTime' => ($now + MediaReplicaRules::EXPIRE_SECONDS) * 1000,
        ]];
    }

    /** @param array<string, mixed> $req */
    public static function authSign(array $req): array
    {
        $upload = MediaReplicaRules::decodeUploadId((string)($req['uploadID'] ?? ''));
        if ($upload['type'] !== 1) {
            throw new \InvalidArgumentException('presigned id not support auth sign');
        }
        $raw = $req['partNumbers'] ?? null;
        if (!is_array($raw) || $raw === []) {
            throw new \InvalidArgumentException('partNumbers is empty');
        }
        if (count($raw) > MediaReplicaRules::MAX_PARTS) {
            throw new \InvalidArgumentException('too many parts');
        }
        $numbers = [];
        foreach ($raw as $number) {
            $partNumber = self::positiveInt($number, 'invalid part number');
            if ($partNumber > MediaReplicaRules::MAX_PARTS) {
                throw new \InvalidArgumentException('invalid part number');
            }
            $numbers[] = $partNumber;
        }
        return self::signerForUpload($upload)->partAuthorization($upload['key'], $upload['id'], $numbers, time());
    }

    /** @param array<string, mixed> $req */
    public static function complete(string $userId, array $req, string $urlPrefix): array
    {
        $name = (string)($req['name'] ?? '');
        MediaReplicaRules::assertName($name, $userId);
        $upload = MediaReplicaRules::decodeUploadId((string)($req['uploadID'] ?? ''));
        $rawParts = $req['parts'] ?? null;
        if (!is_array($rawParts) || $rawParts === []) {
            throw new \InvalidArgumentException('parts are empty');
        }
        $md5s = [];
        foreach ($rawParts as $part) {
            $part = strtolower(trim((string)$part));
            if (strlen($part) !== 32 || !ctype_xdigit($part)) {
                throw new \InvalidArgumentException('invalid part md5');
            }
            $md5s[] = $part;
        }
        if (MediaReplicaRules::partHash($md5s) !== $upload['hash']) {
            throw new \InvalidArgumentException('md5 mismatching');
        }
        $expect = MediaReplicaRules::partCount($upload['size'], MediaReplicaRules::partSize($upload['size']));
        if (count($md5s) !== $expect) {
            throw new \InvalidArgumentException('md5 mismatching');
        }
        $contentType = self::plain((string)($req['contentType'] ?? ''), 128);
        $cause = self::plain((string)($req['cause'] ?? ''), 64);
        $hashKey = MediaReplicaRules::hashKey($upload['hash']);
        $signer = self::signerForUpload($upload);
        if ($upload['type'] === 1) {
            if (!$signer->exists($hashKey)) {
                self::finishMultipart($signer, $upload['key'], $upload['id'], $md5s);
            } else {
                self::abortMultipart($signer, $upload['key'], $upload['id']);
            }
        } else {
            if (!$signer->exists($hashKey)) {
                $head = self::head($signer, $upload['key']);
                if ($head === null || $head['size'] !== $upload['size'] || $head['etag'] !== $md5s[0]) {
                    throw new \InvalidArgumentException('upload size mismatching');
                }
                self::copyObject($signer, $upload['key'], $hashKey);
            }
            self::deleteQuietly($signer, $upload['key']);
        }
        self::remember($name, $hashKey, $upload['hash'], $upload['size'], $contentType, $userId, $cause, time());
        self::replicateToPeer($hashKey, (string)$upload['region']);
        return ['url' => self::publicUrl($urlPrefix, $name)];
    }

    /**
     * A bare Android mp3 is stored with no file suffix and Content-Type "mp3".
     * The installed player cannot open that. Redirect the hash URL to the same
     * path plus .mp3, and stream that second request as audio/mpeg.
     *
     * @return array{status:int,redirect:string,body:string,content_range:string}|null
     */
    public static function voicePlayback(string $name, string $host, string $range): ?array
    {
        $bare = MediaReplicaRules::bareVoiceName($name);
        if ($bare === null) {
            return null;
        }
        $object = self::voiceObject($bare['hash'], $host);
        if ($object === null) {
            if ($bare['stream']) {
                return ['status' => 404, 'redirect' => '', 'body' => '', 'content_range' => ''];
            }
            return null;
        }
        if (!$bare['stream']) {
            return [
                'status' => 302,
                'redirect' => MediaReplicaRules::voicePlayUrl($host, $bare['hash']),
                'body' => '',
                'content_range' => '',
            ];
        }
        [$status, , $payload] = $object['signer']->call('GET', $object['key'], [], '', [], 15, time());
        if ($status !== 200 || strlen($payload) > MediaReplicaRules::VOICE_PROXY_MAX_BYTES) {
            return ['status' => 404, 'redirect' => '', 'body' => '', 'content_range' => ''];
        }
        $playable = MediaReplicaRules::playableMpeg($payload);
        if ($playable === null) {
            return ['status' => 404, 'redirect' => '', 'body' => '', 'content_range' => ''];
        }
        $slice = MediaReplicaRules::voiceRange($playable, $range);
        return [
            'status' => $slice['status'],
            'redirect' => '',
            'body' => $slice['body'],
            'content_range' => $slice['content_range'],
        ];
    }

    /** @param array<string, mixed> $query */
    public static function readUrl(string $name, string $host, array $query): ?string
    {
        MediaReplicaRules::assertObjectName($name);
        $mogr = MediaReplicaRules::imageMogr($query);
        $row = self::find($name);
        $preferSingapore = MediaReplicaRules::prefersSingapore($host);
        if ($row) {
            $key = (string)($row['object_key'] ?? '');
            if (!str_starts_with($key, MediaReplicaRules::HASH_PREFIX)) {
                $key = MediaReplicaRules::hashKey((string)($row['hash'] ?? ''));
            }
            if (!$preferSingapore && self::copyExists(self::guangzhou(), $key)) {
                return self::withMogr(self::guangzhou()->presign('GET', $key, MediaReplicaRules::EXPIRE_SECONDS, time()), $mogr);
            }
            return self::withMogr(self::singapore()->presign('GET', $key, MediaReplicaRules::EXPIRE_SECONDS, time()), $mogr);
        }
        $location = self::openimLocation($name, $query);
        if ($location === null) {
            return null;
        }
        if (!$preferSingapore) {
            return $location;
        }
        $key = self::keyFromLocation($location);
        if ($key !== '' && str_starts_with($key, 'openim/') && self::copyExists(self::singapore(), $key)) {
            return self::withMogr(self::singapore()->presign('GET', $key, MediaReplicaRules::EXPIRE_SECONDS, time()), $mogr);
        }
        return $location;
    }

    private static function singapore(): MediaCosSigner
    {
        $bucket = trim((string)env('COS_SG_BUCKET', self::SINGAPORE_BUCKET));
        $region = trim((string)env('COS_SG_REGION', self::SINGAPORE_REGION));
        return self::signer($bucket, $region);
    }

    private static function guangzhou(): MediaCosSigner
    {
        $bucket = trim((string)env('COS_GZ_BUCKET', env('AWS_S3_MEDIA_BUCKET', self::GUANGZHOU_BUCKET)));
        $region = trim((string)env('COS_GZ_REGION', env('AWS_S3_MEDIA_REGION', self::GUANGZHOU_REGION)));
        return self::signer($bucket, $region);
    }

    /** @param array{region?:string} $upload */
    private static function signerForUpload(array $upload): MediaCosSigner
    {
        return self::signerForRegion(MediaReplicaRules::normalizeRegion((string)($upload['region'] ?? 'sg')));
    }

    private static function signerForRegion(string $region): MediaCosSigner
    {
        $region = MediaReplicaRules::normalizeRegion($region);
        return $region === 'gz' ? self::guangzhou() : self::singapore();
    }

    private static function peerRegion(string $region): string
    {
        return MediaReplicaRules::normalizeRegion($region) === 'gz' ? 'sg' : 'gz';
    }

    private static function signer(string $bucket, string $region): MediaCosSigner
    {
        $id = trim((string)env('COS_CN_SECRET_ID', env('AWS_ACCESS_KEY_ID', '')));
        $secret = trim((string)env('COS_CN_SECRET_KEY', env('AWS_SECRET_ACCESS_KEY', '')));
        if ($id === '' || $secret === '' || $bucket === '' || $region === '') {
            throw new \RuntimeException('media credentials are missing');
        }
        return new MediaCosSigner($id, $secret, $bucket, $region);
    }

    private static function beginMultipart(MediaCosSigner $signer, string $key): string
    {
        [$status, , $body] = $signer->call('POST', $key, ['uploads' => ''], '', [], 12, time());
        self::ensureOk($status, $body, 'initiate');
        if (!preg_match('#<UploadId>([^<]+)</UploadId>#', $body, $match)) {
            throw new \RuntimeException('initiate failed: upload id missing');
        }
        return $match[1];
    }

    /** @param string[] $md5s */
    private static function finishMultipart(MediaCosSigner $signer, string $key, string $uploadId, array $md5s): void
    {
        $xml = '<CompleteMultipartUpload>';
        foreach ($md5s as $index => $md5) {
            $xml .= '<Part><PartNumber>' . ($index + 1) . '</PartNumber><ETag>"' . $md5 . '"</ETag></Part>';
        }
        $xml .= '</CompleteMultipartUpload>';
        [$status, , $body] = $signer->call(
            'POST',
            $key,
            ['uploadId' => $uploadId],
            $xml,
            ['content-type' => 'application/xml'],
            20,
            time()
        );
        self::ensureOk($status, $body, 'complete');
    }

    private static function abortMultipart(MediaCosSigner $signer, string $key, string $uploadId): void
    {
        try {
            $signer->call('DELETE', $key, ['uploadId' => $uploadId], '', [], 8, time());
        } catch (\Throwable $e) {
            Log::warning('media replica abort failed');
        }
    }

    /**
     * @return array{signer:MediaCosSigner,key:string}|null
     */
    private static function voiceObject(string $hash, string $host): ?array
    {
        $key = MediaReplicaRules::hashKey($hash);
        $preferSingapore = MediaReplicaRules::prefersSingapore($host);
        $order = $preferSingapore ? [self::singapore(), self::guangzhou()] : [self::guangzhou(), self::singapore()];
        foreach ($order as $signer) {
            try {
                $meta = self::objectMeta($signer, $key);
            } catch (\Throwable $e) {
                continue;
            }
            if ($meta === null) {
                continue;
            }
            if ($meta['size'] <= 0 || $meta['size'] > MediaReplicaRules::VOICE_PROXY_MAX_BYTES) {
                return null;
            }
            $playable = MediaReplicaRules::isBareMp3Type($meta['content_type']);
            if (!$playable && MediaReplicaRules::needsMpegSniff($meta['content_type'])) {
                $playable = self::sniffMpeg($signer, $key);
            }
            if (!$playable) {
                return null;
            }
            return ['signer' => $signer, 'key' => $key];
        }
        return null;
    }

    private static function sniffMpeg(MediaCosSigner $signer, string $key): bool
    {
        [$status, , $payload] = $signer->call('GET', $key, [], '', ['range' => 'bytes=0-15'], 8, time());
        if (($status !== 206 && $status !== 200) || $payload === '') {
            return false;
        }
        return MediaReplicaRules::looksLikeMpeg($payload);
    }

    /** @return array{content_type:string,size:int}|null */
    private static function objectMeta(MediaCosSigner $signer, string $key): ?array
    {
        [$status, $headers, $body] = $signer->call('HEAD', $key, [], '', [], 4, time());
        if ($status === 404) {
            return null;
        }
        self::ensureOk($status, $body, 'head');
        return [
            'content_type' => (string)($headers['content-type'] ?? ''),
            'size' => (int)($headers['content-length'] ?? 0),
        ];
    }

    /** @return array{etag:string,size:int}|null */
    private static function head(MediaCosSigner $signer, string $key): ?array
    {
        [$status, $headers, $body] = $signer->call('HEAD', $key, [], '', [], 4, time());
        if ($status === 404) {
            return null;
        }
        self::ensureOk($status, $body, 'head');
        return [
            'etag' => strtolower(str_replace('"', '', (string)($headers['etag'] ?? ''))),
            'size' => (int)($headers['content-length'] ?? 0),
        ];
    }

    private static function copyExists(MediaCosSigner $signer, string $key): bool
    {
        try {
            return $signer->exists($key);
        } catch (\Throwable $e) {
            return false;
        }
    }

    private static function copyObject(MediaCosSigner $signer, string $source, string $dest): void
    {
        [$status, , $body] = $signer->call('PUT', $dest, [], '', [
            'x-cos-copy-source' => $signer->host() . '/' . ltrim($source, '/'),
        ], 15, time());
        self::ensureOk($status, $body, 'copy');
    }

    /** Copy to the other region. Best-effort and must not fail the upload. */
    private static function replicateToPeer(string $key, string $sourceRegion): void
    {
        try {
            $source = self::signerForRegion($sourceRegion);
            $peer = self::signerForRegion(self::peerRegion($sourceRegion));
            if ($peer->exists($key)) {
                return;
            }
            [$status, , $body] = $peer->call('PUT', $key, [], '', [
                'x-cos-copy-source' => $source->host() . '/' . ltrim($key, '/'),
            ], 20, time());
            self::ensureOk($status, $body, 'replica');
        } catch (\Throwable $e) {
            Log::warning('media replica to peer failed');
        }
    }

    private static function deleteQuietly(MediaCosSigner $signer, string $key): void
    {
        try {
            $signer->call('DELETE', $key, [], '', [], 8, time());
        } catch (\Throwable $e) {
            Log::warning('media replica delete failed');
        }
    }

    private static function ensureOk(int $status, string $body, string $action): void
    {
        if ($status >= 200 && $status < 300) {
            return;
        }
        $code = 'http-' . $status;
        if (preg_match('#<Code>([^<]+)</Code>#', $body, $match)) {
            $code = $match[1];
        }
        throw new \RuntimeException($action . ' failed: ' . $code);
    }

    private static function remember(
        string $name,
        string $key,
        string $hash,
        int $size,
        string $contentType,
        string $userId,
        string $cause,
        int $now
    ): void {
        $sha = hash('sha256', $name);
        $values = [
            'object_key' => $key,
            'hash' => $hash,
            'size' => $size,
            'content_type' => $contentType,
            'user_id' => $userId,
            'cause' => $cause,
        ];
        $existing = Db::name('media_objects')->where('name_sha', $sha)->find();
        if ($existing) {
            Db::name('media_objects')->where('name_sha', $sha)->update($values);
            return;
        }
        Db::name('media_objects')->insert($values + [
            'name_sha' => $sha,
            'name' => $name,
            'created_at' => date('Y-m-d H:i:s', $now),
        ]);
    }

    /** @return array<string, mixed>|null */
    private static function find(string $name): ?array
    {
        $row = Db::name('media_objects')->where('name_sha', hash('sha256', $name))->find();
        return is_array($row) ? $row : null;
    }

    /** @param array<string, mixed> $query */
    private static function openimLocation(string $name, array $query): ?string
    {
        $base = rtrim((string)env('openim.api_url', 'http://openim-server:10002'), '/');
        $path = implode('/', array_map('rawurlencode', explode('/', $name)));
        $url = $base . '/object/' . $path;
        $forward = [];
        foreach (['type', 'width', 'height', 'format', 'operationID'] as $key) {
            if (isset($query[$key]) && (string)$query[$key] !== '') {
                $forward[$key] = (string)$query[$key];
            }
        }
        if ($forward !== []) {
            $url .= '?' . http_build_query($forward);
        }
        $response = self::http('GET', $url, ['Accept: */*'], '', 4);
        if ($response['status'] !== 302 && $response['status'] !== 301) {
            return null;
        }
        $location = trim((string)($response['headers']['location'] ?? ''));
        if ($location === '' || !preg_match('#^https://#', $location)) {
            return null;
        }
        return $location;
    }

    private static function keyFromLocation(string $location): string
    {
        $parts = parse_url($location);
        if (!is_array($parts)) {
            return '';
        }
        return ltrim(rawurldecode((string)($parts['path'] ?? '')), '/');
    }

    private static function withMogr(string $url, string $mogr): string
    {
        if ($mogr === '') {
            return $url;
        }
        return $url . (str_contains($url, '?') ? '&' : '?') . $mogr;
    }

    private static function publicUrl(string $prefix, string $name): string
    {
        if (!preg_match('#^https://[A-Za-z0-9.-]+(?::\d+)?/object/$#', $prefix)) {
            throw new \InvalidArgumentException('url prefix is invalid');
        }
        return $prefix . $name;
    }

    private static function positiveInt($value, string $message): int
    {
        $number = self::intValue($value);
        if ($number <= 0) {
            throw new \InvalidArgumentException($message);
        }
        return $number;
    }

    private static function intValue($value): int
    {
        if (is_int($value)) {
            return $value;
        }
        if (is_float($value) && $value >= PHP_INT_MIN && $value <= PHP_INT_MAX && (int)$value == $value) {
            return (int)$value;
        }
        if (is_string($value) && preg_match('/^-?[0-9]{1,18}$/', $value)) {
            return (int)$value;
        }
        throw new \InvalidArgumentException('invalid number');
    }

    private static function plain(string $value, int $limit): string
    {
        $value = trim(str_replace(["\r", "\n", "\0"], '', $value));
        if (strlen($value) > $limit) {
            return substr($value, 0, $limit);
        }
        return $value;
    }

    /**
     * @param string[] $headers
     * @return array{status:int,headers:array<string,string>,body:string}
     */
    private static function http(string $method, string $url, array $headers, string $body, int $timeout): array
    {
        $context = stream_context_create([
            'http' => [
                'method' => $method,
                'header' => implode("\r\n", $headers),
                'content' => $body,
                'timeout' => $timeout,
                'ignore_errors' => true,
                'follow_location' => 0,
                'protocol_version' => 1.1,
            ],
        ]);
        $response = @file_get_contents($url, false, $context);
        $raw = isset($http_response_header) && is_array($http_response_header) ? $http_response_header : [];
        $status = 0;
        if (isset($raw[0]) && preg_match('#\s(\d{3})(?:\s|$)#', (string)$raw[0], $match)) {
            $status = (int)$match[1];
        }
        $map = [];
        foreach ($raw as $index => $line) {
            if ($index === 0 || !is_string($line)) {
                continue;
            }
            $colon = strpos($line, ':');
            if ($colon === false) {
                continue;
            }
            $map[strtolower(trim(substr($line, 0, $colon)))] = trim(substr($line, $colon + 1));
        }
        return ['status' => $status, 'headers' => $map, 'body' => $response === false ? '' : $response];
    }
}
