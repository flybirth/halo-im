<?php

namespace app\service;

/** Pure decisions for which copy a chat file uses. No network and no database. */
class MediaReplicaRules
{
    public const MIN_PART_SIZE = 1048576;
    public const MAX_PART_SIZE = 5368709120;
    public const MAX_PARTS = 1000;
    public const HASH_PREFIX = 'openim/data/hash/';
    public const TEMP_PREFIX = 'openim/temp/';
    public const EXPIRE_SECONDS = 604800;
    /** Voice is short. Larger hash objects, including video, stay on the COS redirect. */
    public const VOICE_PROXY_MAX_BYTES = 8388608;

    public static function prefersSingapore(string $host): bool
    {
        $host = strtolower(trim($host));
        $colon = strpos($host, ':');
        if ($colon !== false) {
            $host = substr($host, 0, $colon);
        }
        if ($host === 'iesdtpd.cn' || str_ends_with($host, '.iesdtpd.cn')) {
            return false;
        }
        if ($host === 'krghsg.cn' || str_ends_with($host, '.krghsg.cn')
            || $host === 'xansbk.cn' || str_ends_with($host, '.xansbk.cn')) {
            return false;
        }
        return true;
    }

    public static function uploadRegion(bool $preferSingapore): string
    {
        return $preferSingapore ? 'sg' : 'gz';
    }

    public static function normalizeRegion(string $region): string
    {
        $region = strtolower(trim($region));
        if ($region === 'hk') {
            return 'gz';
        }
        if ($region === 'sg' || $region === 'gz') {
            return $region;
        }
        throw new \InvalidArgumentException('invalid upload id');
    }

    public static function hostFromUrlPrefix(string $urlPrefix): string
    {
        $host = parse_url($urlPrefix, PHP_URL_HOST);
        if (!is_string($host) || $host === '') {
            throw new \InvalidArgumentException('url prefix is invalid');
        }
        return $host;
    }

    /** @return array{minPartSize:int,maxPartSize:int,maxNumSize:int} */
    public static function partLimit(): array
    {
        return [
            'minPartSize' => self::MIN_PART_SIZE,
            'maxPartSize' => self::MAX_PART_SIZE,
            'maxNumSize' => self::MAX_PARTS,
        ];
    }

    public static function partSize(int $size): int
    {
        if ($size <= 0) {
            throw new \InvalidArgumentException('size must be greater than 0');
        }
        if ($size > self::MAX_PART_SIZE * self::MAX_PARTS) {
            throw new \InvalidArgumentException('size is too large');
        }
        if ($size <= self::MIN_PART_SIZE * self::MAX_PARTS) {
            return self::MIN_PART_SIZE;
        }
        $partSize = intdiv($size, self::MAX_PARTS);
        if ($size % self::MAX_PARTS !== 0) {
            $partSize++;
        }
        return $partSize;
    }

    public static function partCount(int $size, int $partSize): int
    {
        if ($partSize <= 0) {
            throw new \InvalidArgumentException('part size is invalid');
        }
        $count = intdiv($size, $partSize);
        if ($size % $partSize > 0) {
            $count++;
        }
        return $count;
    }

    /** @param string[] $partMd5s */
    public static function partHash(array $partMd5s): string
    {
        return md5(implode(',', $partMd5s));
    }

    public static function assertHash(string $hash): void
    {
        if (strlen($hash) !== 32 || !ctype_xdigit($hash)) {
            throw new \InvalidArgumentException('invalid md5');
        }
    }

    public static function assertName(string $name, string $userId): void
    {
        if ($name === '') {
            throw new \InvalidArgumentException('name is empty');
        }
        if ($name[0] === '/') {
            throw new \InvalidArgumentException('name cannot start with /');
        }
        if (strlen($name) > 1024 || !preg_match('//u', $name)) {
            throw new \InvalidArgumentException('name is invalid');
        }
        if ($userId === '' || !str_starts_with($name, $userId . '/')) {
            throw new \InvalidArgumentException('name must start with the user id');
        }
    }

    public static function assertObjectName(string $name): void
    {
        if ($name === '' || $name[0] === '/' || strlen($name) > 1024 || !preg_match('//u', $name)) {
            throw new \InvalidArgumentException('name is invalid');
        }
    }

    public static function hashKey(string $hash): string
    {
        self::assertHash($hash);
        return self::HASH_PREFIX . strtolower($hash);
    }

    /**
     * Installed phones only sniff an ID3 tag as mp3, and iOS will not play a
     * file whose name has no media suffix. A bare hash URL is redirected to
     * the same path plus .mp3, which is then returned as audio/mpeg.
     *
     * @return array{hash:string,stream:bool}|null
     */
    public static function bareVoiceName(string $name): ?array
    {
        if (!preg_match('#^openim/data/hash/([a-fA-F0-9]{32})(\.mp3)?$#', $name, $match)) {
            return null;
        }
        return [
            'hash' => strtolower($match[1]),
            'stream' => isset($match[2]) && $match[2] !== '',
        ];
    }

    public static function isBareMp3Type(string $contentType): bool
    {
        $type = self::mediaType($contentType);
        return $type === 'mp3' || $type === 'audio/mp3' || $type === 'audio/mpeg';
    }

    /** COS often stores this voice as octet-stream and only the presigned URL says mp3. */
    public static function needsMpegSniff(string $contentType): bool
    {
        $type = self::mediaType($contentType);
        return $type === '' || $type === 'application/octet-stream' || $type === 'binary/octet-stream';
    }

    public static function looksLikeMpeg(string $bytes): bool
    {
        if (strlen($bytes) >= 3 && substr($bytes, 0, 3) === 'ID3') {
            return true;
        }
        if (strlen($bytes) >= 2 && ord($bytes[0]) === 0xFF && (ord($bytes[1]) & 0xE0) === 0xE0) {
            return ((ord($bytes[1]) >> 1) & 0x03) === 1;
        }
        return false;
    }

    private static function mediaType(string $contentType): string
    {
        return strtolower(trim(explode(';', $contentType, 2)[0]));
    }

    public static function voicePlayUrl(string $host, string $hash): string
    {
        self::assertHash($hash);
        $host = strtolower(trim($host));
        if (!preg_match('/^[a-z0-9.-]+(?::\d+)?$/', $host)) {
            throw new \InvalidArgumentException('url prefix is invalid');
        }
        return 'https://' . $host . '/object/' . self::hashKey($hash) . '.mp3';
    }

    /** Prepend an empty ID3 tag so the installed sniff treats a raw frame as mp3. */
    public static function playableMpeg(string $bytes): ?string
    {
        if ($bytes === '') {
            return null;
        }
        if (strlen($bytes) >= 3 && substr($bytes, 0, 3) === 'ID3') {
            return $bytes;
        }
        if (strlen($bytes) >= 2 && ord($bytes[0]) === 0xFF && (ord($bytes[1]) & 0xE0) === 0xE0) {
            $layer = (ord($bytes[1]) >> 1) & 0x03;
            if ($layer === 1) {
                return "ID3\x03\x00\x00\x00\x00\x00\x00" . $bytes;
            }
        }
        return null;
    }

    /**
     * @return array{status:int,body:string,content_range:string}
     */
    public static function voiceRange(string $body, string $header): array
    {
        $total = strlen($body);
        $header = trim($header);
        if ($header === '') {
            return ['status' => 200, 'body' => $body, 'content_range' => ''];
        }
        if (!preg_match('/^bytes=(\d{0,12})-(\d{0,12})$/i', $header, $match) || ($match[1] === '' && $match[2] === '')) {
            return ['status' => 416, 'body' => '', 'content_range' => 'bytes */' . $total];
        }
        if ($match[1] === '') {
            $length = (int)$match[2];
            if ($length <= 0) {
                return ['status' => 416, 'body' => '', 'content_range' => 'bytes */' . $total];
            }
            if ($length > $total) {
                $length = $total;
            }
            $start = $total - $length;
            $end = $total - 1;
        } else {
            $start = (int)$match[1];
            $end = $match[2] === '' ? $total - 1 : (int)$match[2];
            if ($total === 0 || $start >= $total || $start > $end) {
                return ['status' => 416, 'body' => '', 'content_range' => 'bytes */' . $total];
            }
            if ($end >= $total) {
                $end = $total - 1;
            }
        }
        return [
            'status' => 206,
            'body' => substr($body, $start, $end - $start + 1),
            'content_range' => 'bytes ' . $start . '-' . $end . '/' . $total,
        ];
    }

    public static function tempKey(string $hash, int $size, string $uuid, int $now): string
    {
        self::assertHash($hash);
        if (!preg_match('/^[a-f0-9]{32}$/', $uuid)) {
            throw new \InvalidArgumentException('temp id is invalid');
        }
        return self::TEMP_PREFIX
            . gmdate('Y/m/d/H/i/s', $now) . '/'
            . strtolower($hash) . '_' . $size . '_' . $uuid . '.presigned';
    }

    /** @param array<string, mixed> $upload */
    public static function assertOwnedKey(array $upload): void
    {
        $key = (string)($upload['key'] ?? '');
        $hash = strtolower((string)($upload['hash'] ?? ''));
        if (str_contains($key, '..') || str_contains($key, '\\') || $key === '') {
            throw new \InvalidArgumentException('invalid upload id');
        }
        $type = (int)($upload['type'] ?? 0);
        if ($type === 1 && $key === self::hashKey($hash)) {
            return;
        }
        if ($type === 2 && str_starts_with($key, self::TEMP_PREFIX) && str_contains($key, $hash . '_')) {
            return;
        }
        throw new \InvalidArgumentException('invalid upload id');
    }

    /**
     * @param array<string, scalar|null> $query
     */
    public static function imageMogr(array $query): string
    {
        $type = (string)($query['type'] ?? '');
        if ($type === '') {
            return '';
        }
        if ($type !== 'image') {
            throw new \InvalidArgumentException('invalid query type');
        }
        $width = max(0, (int)($query['width'] ?? 0));
        $height = max(0, (int)($query['height'] ?? 0));
        $style = [];
        if ($width > 0 || $height > 0) {
            $style[] = ($width > 0 ? (string)$width : '') . 'x' . ($height > 0 ? (string)$height : '');
        }
        $format = strtolower((string)($query['format'] ?? ''));
        if (in_array($format, ['png', 'jpg', 'jpeg', 'gif', 'webp'], true)) {
            $style[] = 'format/' . $format;
        }
        if ($style === []) {
            return '';
        }
        return 'imageMogr2/thumbnail/' . implode('/', $style) . '/ignore-error/1';
    }

    /**
     * Where a GET should send the reader.
     * known: this name was uploaded through the Singapore path.
     * guangzhou/singapore: that copy already answers HEAD.
     */
    public static function readTarget(bool $known, bool $preferSingapore, bool $guangzhou, bool $singapore): string
    {
        if ($known) {
            if ($preferSingapore || !$guangzhou) {
                return 'singapore';
            }
            return 'guangzhou';
        }
        if ($preferSingapore && $singapore) {
            return 'singapore';
        }
        return 'openim';
    }

    /** @param array<string, mixed> $fields */
    public static function encodeUploadId(array $fields): string
    {
        $payload = ['a' => (int)$fields['type']];
        if ((string)($fields['id'] ?? '') !== '') {
            $payload['b'] = (string)$fields['id'];
        }
        $payload['c'] = (string)$fields['key'];
        $payload['d'] = (int)$fields['size'];
        $payload['e'] = strtolower((string)$fields['hash']);
        $region = strtolower((string)($fields['region'] ?? ''));
        if ($region === 'hk') {
            $region = 'gz';
        }
        if ($region === 'sg' || $region === 'gz') {
            $payload['f'] = $region;
        }
        $json = json_encode($payload, JSON_UNESCAPED_SLASHES);
        if (!is_string($json)) {
            throw new \RuntimeException('upload id encoding failed');
        }
        return base64_encode($json);
    }

    /** @return array{type:int,id:string,key:string,size:int,hash:string,region:string} */
    public static function decodeUploadId(string $uploadId): array
    {
        $json = base64_decode($uploadId, true);
        if (!is_string($json) || $json === '') {
            throw new \InvalidArgumentException('invalid upload id');
        }
        $payload = json_decode($json, true);
        if (!is_array($payload)) {
            throw new \InvalidArgumentException('invalid upload id');
        }
        $region = self::normalizeRegion((string)($payload['f'] ?? 'sg'));
        $upload = [
            'type' => (int)($payload['a'] ?? 0),
            'id' => (string)($payload['b'] ?? ''),
            'key' => (string)($payload['c'] ?? ''),
            'size' => (int)($payload['d'] ?? 0),
            'hash' => strtolower((string)($payload['e'] ?? '')),
            'region' => $region,
        ];
        self::assertHash($upload['hash']);
        if ($upload['size'] <= 0 || ($upload['type'] !== 1 && $upload['type'] !== 2)) {
            throw new \InvalidArgumentException('invalid upload id');
        }
        if ($upload['type'] === 1 && $upload['id'] === '') {
            throw new \InvalidArgumentException('invalid upload id');
        }
        self::assertOwnedKey($upload);
        return $upload;
    }
}
