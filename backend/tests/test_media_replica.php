<?php

require_once dirname(__DIR__) . '/app/service/MediaCosSigner.php';
require_once dirname(__DIR__) . '/app/service/MediaReplicaRules.php';

use app\service\MediaCosSigner;
use app\service\MediaReplicaRules;

$checks = 0;
$same = static function ($expected, $actual, string $label) use (&$checks): void {
    ++$checks;
    if ($expected !== $actual) {
        throw new RuntimeException($label . ' expected ' . var_export($expected, true) . ' got ' . var_export($actual, true));
    }
};

$signer = new MediaCosSigner('AKIDexample', 'secretEXAMPLE', 'linkxim-sg-1490141561', 'ap-singapore');
$auth = $signer->authorization(
    'PUT',
    '/openim/data/hash/0123456789abcdef0123456789abcdef',
    [],
    ['host' => 'linkxim-sg-1490141561.cos.ap-singapore.myqcloud.com'],
    1700000000,
    1700003600
);
$same(
    'q-sign-algorithm=sha1&q-ak=AKIDexample&q-sign-time=1700000000;1700003600&q-key-time=1700000000;1700003600&q-header-list=host&q-url-param-list=&q-signature=42989b717861eb645a7a6e9e92bf320963faa7f6',
    $auth,
    'a fixed COS signature matches'
);
$presign = $signer->presign('GET', 'openim/data/hash/0123456789abcdef0123456789abcdef', 3600, 1700000000);
$same(true, str_contains($presign, 'q-sign-time=1700000000%3B1700003600'), 'a presigned URL encodes the time separator');
$same(true, str_contains($presign, '/openim/data/hash/'), 'a presigned path keeps slashes');

$parts = $signer->partAuthorization('openim/data/hash/0123456789abcdef0123456789abcdef', 'upload-1', [1, 2], 1700000000);
$same(true, str_contains($parts['url'], 'openim%2Fdata%2Fhash%2F'), 'a multipart URL encodes slashes');
$same('uploadId', $parts['query'][0]['key'], 'multipart query carries the upload id');
$same('2', $parts['parts'][1]['query'][0]['values'][0], 'the second part is numbered 2');
$same(true, str_starts_with($parts['header'][0]['values'][0], 'q-sign-algorithm=sha1'), 'multipart authorization is a COS header');

$same(false, MediaReplicaRules::prefersSingapore('pc.iesdtpd.cn'), 'the domestic PC host stays on Guangzhou');
$same(false, MediaReplicaRules::prefersSingapore('imcdn11.iesdtpd.cn'), 'an imcdn host stays on Guangzhou');
$same(false, MediaReplicaRules::prefersSingapore('PC.IESDTPD.CN:443'), 'a domestic host with a port stays on Guangzhou');
$same(true, MediaReplicaRules::prefersSingapore('linkx.buzz'), 'the overseas site prefers Singapore');
$same(true, MediaReplicaRules::prefersSingapore('notiesdtpd.cn'), 'a lookalike suffix is not the domestic line');
$same(false, MediaReplicaRules::prefersSingapore('haloim.krghsg.cn'), 'Halo China CDN stays on the Guangzhou bucket');
$same(false, MediaReplicaRules::prefersSingapore('haloim.xansbk.cn'), 'the second Halo China line stays on the Guangzhou bucket');
$same(true, MediaReplicaRules::prefersSingapore('haloim.top'), 'Halo international prefers Singapore');
$same(true, MediaReplicaRules::prefersSingapore('app.haloim.top'), 'Halo app host prefers Singapore');
$same('gz', MediaReplicaRules::uploadRegion(false), 'China hosts upload to Guangzhou');
$same('sg', MediaReplicaRules::uploadRegion(true), 'overseas hosts upload to Singapore');
$same('gz', MediaReplicaRules::normalizeRegion('hk'), 'an old Hong Kong upload id maps to Guangzhou');
$same('haloim.krghsg.cn', MediaReplicaRules::hostFromUrlPrefix('https://haloim.krghsg.cn/object/'), 'the upload prefix keeps the request host');
$same('app.haloim.top', MediaReplicaRules::hostFromUrlPrefix('https://app.haloim.top/object/'), 'the overseas prefix keeps the app host');

$limit = MediaReplicaRules::partLimit();
$same(1048576, $limit['minPartSize'], 'the minimum part is 1 MB');
$same(1000, $limit['maxNumSize'], 'COS allows 1000 parts');
$same(1048576, MediaReplicaRules::partSize(90 * 1024 * 1024), 'a 90 MB video still uses 1 MB parts');
$same(90, MediaReplicaRules::partCount(90 * 1024 * 1024, 1048576), 'a 90 MB video is 90 parts');
$same(1, MediaReplicaRules::partCount(500, 1048576), 'a small picture is one part');
$same(md5('aa,bb'), MediaReplicaRules::partHash(['aa', 'bb']), 'the file hash is the md5 of the part md5 list');

$same('singapore', MediaReplicaRules::readTarget(true, true, false, true), 'an overseas reader of a new overseas file uses Singapore');
$same('guangzhou', MediaReplicaRules::readTarget(true, false, true, true), 'a domestic reader uses Guangzhou once the copy has arrived');
$same('singapore', MediaReplicaRules::readTarget(true, false, false, true), 'a domestic reader uses Singapore while the copy is still moving');
$same('openim', MediaReplicaRules::readTarget(false, false, false, false), 'an old domestic file stays on the Guangzhou redirect');
$same('singapore', MediaReplicaRules::readTarget(false, true, true, true), 'an old file is read from Singapore after it has been copied');
$same('openim', MediaReplicaRules::readTarget(false, true, true, false), 'an old file with no Singapore copy keeps the Guangzhou redirect');

$same('imageMogr2/thumbnail/100x200/format/jpg/ignore-error/1', MediaReplicaRules::imageMogr([
    'type' => 'image', 'width' => '100', 'height' => '200', 'format' => 'jpg',
]), 'a thumbnail request keeps the COS image style');
$same('', MediaReplicaRules::imageMogr([]), 'a plain file request adds no image style');

$id = MediaReplicaRules::encodeUploadId([
    'type' => 2,
    'key' => 'openim/temp/2026/11/15/00/00/00/0123456789abcdef0123456789abcdef_12_0123456789abcdef0123456789abcdef.presigned',
    'size' => 12,
    'hash' => '0123456789abcdef0123456789abcdef',
    'region' => 'gz',
]);
$decoded = MediaReplicaRules::decodeUploadId($id);
$same(2, $decoded['type'], 'a small upload is marked presigned');
$same(12, $decoded['size'], 'the upload id keeps the size');
$same('gz', $decoded['region'], 'a China upload keeps the Guangzhou region');
$same(true, str_starts_with($decoded['key'], 'openim/temp/'), 'a presigned upload stays in the temp prefix');
$legacy = MediaReplicaRules::encodeUploadId([
    'type' => 2,
    'key' => 'openim/temp/2026/11/15/00/00/00/0123456789abcdef0123456789abcdef_12_0123456789abcdef0123456789abcdef.presigned',
    'size' => 12,
    'hash' => '0123456789abcdef0123456789abcdef',
]);
$same('sg', MediaReplicaRules::decodeUploadId($legacy)['region'], 'an old upload id defaults to Singapore');
$hkLegacy = MediaReplicaRules::decodeUploadId(base64_encode(
    '{"a":2,"c":"openim/temp/2026/11/15/00/00/00/0123456789abcdef0123456789abcdef_12_0123456789abcdef0123456789abcdef.presigned","d":12,"e":"0123456789abcdef0123456789abcdef","f":"hk"}'
));
$same('gz', $hkLegacy['region'], 'an old Hong Kong upload id is read as Guangzhou');

$rejected = false;
try {
    MediaReplicaRules::decodeUploadId(base64_encode('{"a":1,"b":"u","c":"avatars/a","d":12,"e":"0123456789abcdef0123456789abcdef"}'));
} catch (InvalidArgumentException $e) {
    $rejected = true;
}
$same(true, $rejected, 'an upload id for another folder is rejected');
$badRegion = false;
try {
    MediaReplicaRules::decodeUploadId(base64_encode('{"a":2,"c":"openim/temp/2026/11/15/00/00/00/0123456789abcdef0123456789abcdef_12_0123456789abcdef0123456789abcdef.presigned","d":12,"e":"0123456789abcdef0123456789abcdef","f":"xx"}'));
} catch (InvalidArgumentException $e) {
    $badRegion = true;
}
$same(true, $badRegion, 'an unknown upload region is rejected');

$hash = '94a64a0f86b8f351459d319a4a948953';
$bare = MediaReplicaRules::bareVoiceName('openim/data/hash/' . $hash);
$same($hash, $bare['hash'], 'a bare voice hash is recognized');
$same(false, $bare['stream'], 'the stored voice URL is not the mp3 alias');
$alias = MediaReplicaRules::bareVoiceName('openim/data/hash/' . strtoupper($hash) . '.mp3');
$same(true, $alias['stream'], 'the mp3 alias is streamed');
$same($hash, $alias['hash'], 'the mp3 alias keeps the same object');
$same(null, MediaReplicaRules::bareVoiceName('openim/data/hash/' . $hash . '.jpg'), 'a picture hash is not treated as voice');
$same(null, MediaReplicaRules::bareVoiceName('openim/data/hash/' . $hash . '.mp3.mp3'), 'a doubled suffix is not voice');
$same(true, MediaReplicaRules::isBareMp3Type('mp3'), 'the stored Android type is the bare word mp3');
$same(true, MediaReplicaRules::isBareMp3Type('audio/mpeg; charset=binary'), 'a real mpeg type is voice');
$same(false, MediaReplicaRules::isBareMp3Type('image/jpeg'), 'a picture type is not voice');
$same(true, MediaReplicaRules::needsMpegSniff('application/octet-stream'), 'an unlabeled object can still be voice');
$same(false, MediaReplicaRules::needsMpegSniff('image/jpeg'), 'a picture is not sniffed as voice');
$same(true, MediaReplicaRules::looksLikeMpeg(hex2bin('fff3c8c4')), 'a raw mpeg frame is voice');
$same(true, MediaReplicaRules::looksLikeMpeg('ID3'), 'an ID3 tag is voice');
$same(false, MediaReplicaRules::looksLikeMpeg(hex2bin('fff1')), 'aac is not this voice');
$same(false, MediaReplicaRules::looksLikeMpeg(hex2bin('ffd8ff')), 'a jpeg is not voice');
$same(
    'https://imcdn33.iesdtpd.cn/object/openim/data/hash/' . $hash . '.mp3',
    MediaReplicaRules::voicePlayUrl('IMCDN33.iesdtpd.cn', $hash),
    'the player is sent to the same host with an mp3 suffix'
);
$raw = hex2bin('fff3c8c4');
$playable = MediaReplicaRules::playableMpeg($raw);
$same('ID3', substr($playable, 0, 3), 'a raw mpeg frame is given an ID3 tag');
$same($raw, substr($playable, 10), 'the mpeg frame stays after the tag');
$same($playable, MediaReplicaRules::playableMpeg($playable), 'an ID3 file is not tagged twice');
$same(null, MediaReplicaRules::playableMpeg(hex2bin('fff1')), 'aac is not wrapped as mp3');
$ranged = MediaReplicaRules::voiceRange($playable, 'bytes=0-1');
$same(206, $ranged['status'], 'a player probe receives a partial response');
$same('ID', $ranged['body'], 'the probe is the start of the ID3 tag');
$same('bytes 0-1/' . strlen($playable), $ranged['content_range'], 'the probe reports the full length');
$same(200, MediaReplicaRules::voiceRange($playable, '')['status'], 'a full download is 200');
$same(416, MediaReplicaRules::voiceRange($playable, 'bytes=99-100')['status'], 'a range past the end is rejected');

$same(true, str_contains(file_get_contents(dirname(__DIR__) . '/route/app.php'), "object/initiate_multipart_upload"), 'the upload route is public');
$same(true, str_contains(file_get_contents(dirname(__DIR__) . '/database/migrations/20261115_media_objects.sql'), 'uk_media_object_name'), 'the name table has a unique name');

echo "PASS {$checks} checks\n";
