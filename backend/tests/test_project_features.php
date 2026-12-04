<?php

require_once dirname(__DIR__) . '/app/service/ProjectFeatureService.php';

use app\service\ProjectFeatureService;

$checks = 0;
$same = static function ($expected, $actual, string $label) use (&$checks): void {
    ++$checks;
    if ($expected !== $actual) {
        throw new RuntimeException($label . ' expected ' . var_export($expected, true) . ' got ' . var_export($actual, true));
    }
};

$off = ProjectFeatureService::flagsFromRow(null);
$same(false, $off['video_call'], 'missing project has no video call');
$same(false, $off['meeting'], 'missing project has no meeting');
$same(false, $off['live'], 'missing project has no live');

$on = ProjectFeatureService::flagsFromRow([
    'allow_video_call' => 1,
    'allow_meeting' => '1',
    'allow_live' => true,
]);
$same(true, $on['video_call'], '1 enables video call');
$same(true, $on['meeting'], 'string 1 enables meeting');
$same(true, $on['live'], 'true enables live');

$mixed = ProjectFeatureService::flagsFromRow([
    'allow_video_call' => 0,
    'allow_meeting' => 1,
    'allow_live' => 2,
]);
$same(false, $mixed['video_call'], '0 keeps video call off');
$same(true, $mixed['meeting'], 'meeting can be enabled alone');
$same(false, $mixed['live'], 'only 1 enables live');

echo "project feature checks {$checks}\n";
