<?php

require_once dirname(__DIR__) . '/app/service/SystemNoticeService.php';

use app\service\SystemNoticeService;

date_default_timezone_set('Asia/Shanghai');

$sentence = new ReflectionMethod(SystemNoticeService::class, 'sentence');
$sentence->setAccessible(true);
$primary = new ReflectionMethod(SystemNoticeService::class, 'primary');
$primary->setAccessible(true);
$say = static function (array $source, string $phase) use ($sentence): string {
    return $sentence->invoke(null, $source, $phase);
};
$checks = 0;
$same = static function ($expected, $actual, string $label) use (&$checks): void {
    ++$checks;
    if ($expected !== $actual) {
        throw new RuntimeException($label . ' expected ' . var_export($expected, true) . ' got ' . var_export($actual, true));
    }
};

$preview = ['title' => '周末场', 'creator_id' => '', 'starts_at' => '2026-10-30 20:00:00'];
$same('10月30日 20:00 开播：周末场', $say($preview, 'scheduled'), 'a preview tells people when it starts');
$same('周末场 正在直播', $say($preview, 'live'), 'a live notice says the broadcast is on');
$same('周末场 已结束', $say($preview, 'ended'), 'an ended notice stays and says it ended');
$same('预告已取消：周末场', $say($preview, 'cancelled'), 'cancelling keeps a cancelled notice');
$same('预告已过期：周末场', $say($preview, 'expired'), 'a missed preview says it expired');
$same('Halo 直播 正在直播', $say(['title' => '  ', 'creator_id' => ''], 'live'), 'a blank title uses the live default');

$items = [
    ['id' => 3, 'phase' => 'ended', 'body' => '已结束', 'stream_id' => 'live_old'],
    ['id' => 8, 'phase' => 'scheduled', 'body' => '即将开播', 'stream_id' => ''],
    ['id' => 5, 'phase' => 'live', 'body' => '正在直播', 'stream_id' => 'live_now'],
];
$chosen = $primary->invoke(null, $items);
$same('live', $chosen['phase'], 'a live notice stays ahead of a preview');
$same('live_now', $chosen['stream_id'], 'the live notice keeps its room');
$waiting = $primary->invoke(null, [$items[0], $items[1]]);
$same('scheduled', $waiting['phase'], 'a preview stays ahead of an ended notice');
$latest = $primary->invoke(null, [
    ['id' => 2, 'phase' => 'ended', 'body' => '较早', 'stream_id' => 'live_a'],
    ['id' => 9, 'phase' => 'ended', 'body' => '较新', 'stream_id' => 'live_b'],
]);
$same(9, $latest['id'], 'the newest notice of the same kind is shown');
$same(null, $primary->invoke(null, []), 'an empty inbox has no chosen notice');

$visible = new ReflectionMethod(SystemNoticeService::class, 'visibleTo');
$visible->setAccessible(true);
$same(true, $visible->invoke(null, ['kind' => 'live'], 1), 'live notices stay visible to every project');
$same(true, $visible->invoke(null, ['kind' => 'announcement', 'audience' => 'platform', 'project_id' => 0], 2), 'platform notices reach every project');
$same(true, $visible->invoke(null, ['kind' => 'announcement', 'audience' => 'project', 'project_id' => 1], 1), 'a project notice reaches that project');
$same(false, $visible->invoke(null, ['kind' => 'announcement', 'audience' => 'project', 'project_id' => 1], 2), 'a project notice stays inside its project');

$unreadFirst = $primary->invoke(null, [
    ['id' => 4, 'kind' => 'live', 'phase' => 'live', 'body' => '直播中', 'unread' => false],
    ['id' => 9, 'kind' => 'announcement', 'phase' => 'published', 'body' => '平台通知', 'unread' => true],
]);
$same(9, $unreadFirst['id'], 'an unread announcement is shown ahead of a live notice');

echo "system notice copy checks {$checks}\n";
