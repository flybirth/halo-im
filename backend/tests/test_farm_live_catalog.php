<?php

require_once dirname(__DIR__) . '/app/service/FarmLiveCatalog.php';

use app\service\FarmLiveCatalog as Catalog;

$checks = 0;
$same = static function ($expected, $actual, string $label) use (&$checks): void {
    ++$checks;
    if ($expected !== $actual) {
        throw new RuntimeException($label . ' expected ' . var_export($expected, true) . ' got ' . var_export($actual, true));
    }
};

$encoded = Catalog::farmJson(['code' => 0, 'data' => ['rooms' => [['title' => '共识会议', 'playbackUrl' => 'https://play.example/a.m3u8']]]]);
$same(true, str_contains($encoded, '\\u5171\\u8bc6'), 'a chinese title is escaped');
$same(false, (bool)preg_match('/[^\x09\x0a\x0d\x20-\x7e]/', $encoded), 'the farm room body stays ascii');
$same(true, str_contains($encoded, 'https://play.example/a.m3u8'), 'a playback slash stays readable');
$same(true, Catalog::validStreamId('live_abc123'), 'a live id is accepted');
$same(false, Catalog::validStreamId('meeting_1'), 'a meeting id is not a farm room');
$same('farm:1820', Catalog::viewerId('1820'), 'the viewer id stays on the farm user');
$same('', Catalog::viewerId('farm:1820'), 'a prefixed id is not accepted twice');

$rooms = Catalog::rooms([
    ['stream_id' => 'live_room01', 'title' => '晚间场', 'creator_name' => '主播甲', 'started_at' => '2026-10-30 20:05:00'],
    ['stream_id' => 'bad', 'title' => '不要', 'creator_name' => '甲', 'started_at' => '2026-10-30 20:06:00'],
], ['live_room01' => 3]);
$same(1, count($rooms), 'only a real live id is listed');
$same('晚间场', $rooms[0]['title'], 'the room title is kept');
$same(3, $rooms[0]['viewerCount'], 'the viewer count is attached');
$same('20:05', $rooms[0]['startedAt'], 'the start clock is the hour and minute');

$fast = 'webrtc://play.example/live/live_room01?txSecret=ab0123456789ab0123456789ab012345&txTime=FF';
$live = Catalog::watch(
    ['stream_id' => 'live_room01', 'title' => '晚间场', 'creator_name' => '主播甲', 'status' => 'live'],
    4,
    $fast,
    1400000001
);
$same('live', $live['status'], 'an open room stays live');
$same($fast, $live['playbackUrl'], 'the fast-live address is returned');
$same(1400000001, $live['sdkAppId'], 'the player app id is returned');

$ended = Catalog::watch(
    ['stream_id' => 'live_room01', 'title' => '', 'creator_name' => '', 'status' => 'ended'],
    0,
    $fast
);
$same('ended', $ended['status'], 'a closed room is ended');
$same('直播', $ended['title'], 'a blank title uses the farm label');
$same(false, array_key_exists('playbackUrl', $ended), 'a closed room has no playback address');
$same('', Catalog::playbackUrl('https://play.example/live/live_room01.m3u8'), 'an hls address is not given to the farm page');
$same('', Catalog::playbackUrl('http://play.example/live/live_room01'), 'plain http is not a playback address');
$same($fast, Catalog::playbackUrl($fast), 'a signed webrtc address is kept');

$source = file_get_contents(dirname(__DIR__) . '/app/service/FarmLiveCatalog.php');
$same(true, str_contains($source, 's.push_farm = 1'), 'the farm room list keeps only a broadcast the host pushed');
echo "farm live catalog checks {$checks}\n";
