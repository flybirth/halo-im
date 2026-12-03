<?php

require __DIR__ . '/../app/service/ClientUpdatePolicy.php';

use app\service\ClientUpdatePolicy;

function assertSameValue($expected, $actual, string $label): void
{
    if ($expected !== $actual) {
        fwrite(STDERR, $label . ' expected ' . var_export($expected, true) . ' got ' . var_export($actual, true) . PHP_EOL);
        exit(1);
    }
}

assertSameValue(0, ClientUpdatePolicy::compare('1.0.6', 'v1.0.6'), 'equal with v prefix');
assertSameValue(-1, ClientUpdatePolicy::compare('1.0.6', '1.0.7'), 'older');
assertSameValue(1, ClientUpdatePolicy::compare('1.0.10', '1.0.9'), 'numeric not lexical');
assertSameValue(-1, ClientUpdatePolicy::compare('', '1.0.1'), 'blank installed is older');

$quiet = ClientUpdatePolicy::decide('1.0.6', '1.0.7', false, false, true);
assertSameValue(false, $quiet['force_update'], 'prompt off does not force');
assertSameValue(false, $quiet['prompt_update'], 'prompt off stays quiet');

$prompt = ClientUpdatePolicy::decide('1.0.6', '1.0.6', false, true, true);
assertSameValue(false, $prompt['force_update'], 'same version is not forced');
assertSameValue(true, $prompt['prompt_update'], 'newer package can prompt');

$force = ClientUpdatePolicy::decide('1.0.6', '1.0.9', true, false, false);
assertSameValue(true, $force['force_update'], 'high version forces');
assertSameValue(false, $force['prompt_update'], 'force is not a dismissible prompt');

$current = ClientUpdatePolicy::decide('1.0.9', '1.0.9', true, true, false);
assertSameValue(false, $current['force_update'], 'current version is not forced');
assertSameValue(false, $current['prompt_update'], 'current version is not prompted');

echo "ok\n";
