<?php

return [
    'commands' => [
        'mines:reconcile' => \app\command\ReconcileMinePackets::class,
        'im:import-groups' => \app\command\ImportImGroups::class,
        'resend:messages' => \app\command\ResendMessages::class,
        'im:backfill-accounts' => \app\command\BackfillImAccounts::class,
        'im:reconcile-group-members' => \app\command\ReconcileGroupMembers::class,
        'discover:sync-news' => \app\command\SyncDiscoverNews::class,
        'meeting:expire' => \app\command\ExpireMeetings::class,
        'call:expire' => \app\command\ExpireCalls::class,
        'live:expire' => \app\command\ExpireLives::class,
        'live:reservations' => \app\command\TickLiveReservations::class,
    ],
];
