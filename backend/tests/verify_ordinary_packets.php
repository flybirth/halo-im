<?php

namespace app\service {
    final class OpenImService
    {
        public static int $memberCount = 3;
        public static ?\Closure $onMemberLookup = null;
        public static function init(): void { \OpenImSdk\Core\Config::setConfig(['secret' => 'ordinary-test-only']); }
        public static function getGroupInfo(string $id): ?array
        {
            return $id === 'ordinary-group' ? ['groupID' => $id, 'ownerUserID' => 'sender', 'memberCount' => self::$memberCount] : null;
        }
        public static function getGroupMember(string $id, string $user): ?array
        {
            $hook = self::$onMemberLookup;
            self::$onMemberLookup = null;
            $hook?->__invoke();
            return in_array($user, ['sender', 'peer', 'member'], true) || preg_match('/^burst-[0-9]+$/D', $user)
                ? ['userID' => $user] : null;
        }
        public static function importFriend($ownerUserID, $friendUserIDs): array
        {
            return ['errCode' => 0];
        }
        public static function ensureFriends(string $left, string $right): void
        {
        }
    }
    final class MinePublication
    {
        public const RETRY_SECONDS = 120;
        public static int $mode = 0;
        public static int $sends = 0;
        public static function token(): string { return 'fixture'; }
        public static function call(string $path, string $id, string $token, array $data, string $prefix): array
        {
            if ($path === '/msg/check_msg_is_send_success') {
                return ['errCode' => 0, 'data' => ['status' => self::$mode === 0 ? 2 : 0]];
            }
            if ($prefix !== 'ordinary' || !in_array($data['sessionType'], [1, 3], true)) throw new \LogicException('wrong publication route');
            ++self::$sends;
            return ['errCode' => self::$mode, 'data' => ['sendTime' => time() * 1000]];
        }
    }
}

namespace {
    use app\service\MineLedger;
    use app\service\MineMoney;
    use app\service\MinePublication;
    use app\service\OrdinaryPackets as Packets;
    use app\service\OrdinaryPublication;
    use think\facade\Db;

    $root = getenv('ORDINARY_TEST_APP') ?: dirname(__DIR__);
    if (getenv('DATABASE_DATABASE') !== 'ordinary_packet_test') throw new \RuntimeException('Use the disposable ordinary_packet_test database');
    require $root . '/vendor/autoload.php';
    $app = (new \think\App($root))->initialize();
    set_exception_handler(static function (\Throwable $error): void {
        fwrite(STDERR, get_class($error) . ': ' . $error->getMessage() . '\n' . $error->getTraceAsString() . '\n');
        exit(1);
    });
    $app->config->set(['database' => getenv('DATABASE_DATABASE'),
        'hostname' => getenv('DATABASE_HOSTNAME'), 'username' => getenv('DATABASE_USERNAME'),
        'password' => getenv('DATABASE_PASSWORD')], 'database.connections.mysql');
    foreach (['MineLedger', 'OrdinaryPackets', 'OrdinaryPublication'] as $file) {
        require (getenv('ORDINARY_TEST_SERVICES') ?: $root . '/app/service') . '/' . $file . '.php';
    }

    function check(bool $condition, string $name): void
    {
        if (!$condition) throw new \RuntimeException('FAIL ' . $name);
    }

    function denied(callable $work): void
    {
        try { $work(); } catch (\DomainException|\OverflowException) { return; }
        throw new \RuntimeException('Expected rejection');
    }

    function balance(string $user): string
    {
        return (string)Db::table('mine_accounts')->where('owner_key', MineLedger::user($user))->value('balance');
    }

    function send(string $request, string $kind, string $amount, int $count): array
    {
        return Packets::send('sender', ['request_id' => str_pad($request, 20, '0'), 'greeting' => '好运',
            'kind' => $kind, 'group_id' => $kind === 'single' ? '' : 'ordinary-group',
            'recipient_id' => $kind === 'single' ? 'peer' : '', 'shares' => $count, 'amount' => $amount]);
    }

    foreach ([['sender', 'peer'], ['peer', 'sender']] as [$owner, $friend]) {
        Db::execute(
            'INSERT INTO user_friends (owner_im_user_id, friend_im_user_id, status) VALUES (?,?,1) '
            . 'ON DUPLICATE KEY UPDATE status=1',
            [$owner, $friend]
        );
    }

    if (in_array($argv[1] ?? '', ['worker', 'worker-no-redis'], true)) {
        if ($argv[1] === 'worker-no-redis') putenv('REDIS_PORT=1');
        try {
            Packets::claim($argv[2], $argv[3]);
            echo 'claimed';
        } catch (\DomainException $error) {
            echo $error->getCode() === 429 ? 'busy' : 'rejected';
        }
        exit(0);
    }
    if (($argv[1] ?? '') === 'refund') {
        echo Packets::refund($argv[2]) ? 'refunded' : 'rejected';
        exit(0);
    }
    if (($argv[1] ?? '') === 'mine-refund') {
        echo \app\service\MinePackets::refund($argv[2]) ? 'refunded' : 'rejected';
        exit(0);
    }

    foreach ([1, 2, 7, 100] as $count) {
        foreach ([$count, $count * 20000, $count * 123] as $total) {
            for ($i = 0; $i < 20; $i++) {
                $parts = Packets::split($total, $count);
                check(count($parts) === $count && array_sum($parts) === $total && min($parts) >= 1 && max($parts) <= 20000, 'split bounds');
            }
        }
    }
    denied(fn () => Packets::split(1, 2));
    denied(fn () => Packets::split(20001, 1));
    denied(fn () => send('smaller', 'random', '0.02', 3));
    denied(fn () => send('member-count', 'equal', '0.01', 4));
    denied(fn () => send('share-count', 'equal', '0.01', 101));
    denied(fn () => send('over-cap', 'single', '200.01', 1));
    denied(fn () => send('underfunded', 'single', '100.01', 1));
    echo "PASS amount bounds and share count\n";

    $single = send('one', 'single', '2.00', 1);
    check($single['status'] === 'open' && balance('sender') === '98.00', 'single send');
    check(send('one', 'single', '2.00', 1)['id'] === $single['id'] && MinePublication::$sends === 1, 'send idempotency');
    denied(fn () => send('one', 'single', '2.01', 1));
    denied(fn () => Packets::detail($single['id'], 'outsider'));
    denied(fn () => Packets::claim($single['id'], 'sender'));
    $claim = Packets::claim($single['id'], 'peer');
    $again = Packets::claim($single['id'], 'peer');
    check($claim === $again && $claim['my_amount'] === '2.00' && balance('peer') === '2.00', 'single claim idempotency');
    check(count(Packets::detail($single['id'], 'sender')['feedback']) === 1, 'single sender feedback');
    echo "PASS single send, authorization, duplicate send and claim\n";

    $equal = send('equal', 'equal', '1.25', 2);
    denied(fn () => Packets::claim($equal['id'], 'outsider'));
    check(Packets::claim($equal['id'], 'sender')['my_amount'] === '1.25', 'sender can claim');
    check(Packets::detail($equal['id'], 'member')['claims'] === [], 'hide unsettled details from unclaimed group member');
    Db::table('ordinary_packets')->where('id', $equal['id'])->update(['expires_at' => '2000-01-01 00:00:00']);
    check(Packets::detail($equal['id'], 'sender')['status'] === 'refund_pending', 'expired card before refund');
    denied(fn () => Packets::claim($equal['id'], 'member'));
    $refunder = proc_open([PHP_BINARY, __FILE__, 'refund', $equal['id']], [1 => ['pipe', 'w'], 2 => ['pipe', 'w']], $refundPipes);
    denied(fn () => Packets::claim($equal['id'], 'peer'));
    $refund = trim(stream_get_contents($refundPipes[1]));
    $refundError = stream_get_contents($refundPipes[2]);
    foreach ($refundPipes as $pipe) fclose($pipe);
    check(proc_close($refunder) === 0 && $refund === 'refunded' && !Packets::refund($equal['id']), 'refund and concurrent claim ' . $refundError);
    $settled = Packets::detail($equal['id'], 'sender');
    check(balance('sender') === '98.00' && count($settled['feedback']) === 2, 'refund amount and private feedback');
    $member = Packets::detail($equal['id'], 'member');
    check(count($member['claims']) === 1 && $member['feedback'] === [], 'closed details and private feedback');
    echo "PASS equal group, private feedback, expiry and precise refund\n";

    $random = send('race', 'random', '0.01', 1);
    $workers = [];
    foreach (['peer', 'member'] as $user) {
        $process = proc_open([PHP_BINARY, __FILE__, 'worker', $random['id'], $user], [1 => ['pipe', 'w'], 2 => ['pipe', 'w']], $pipes);
        $workers[] = [$process, $pipes];
    }
    $outcomes = [];
    foreach ($workers as [$process, $pipes]) {
        $outcomes[] = trim(stream_get_contents($pipes[1]));
        $error = stream_get_contents($pipes[2]);
        foreach ($pipes as $pipe) fclose($pipe);
        check(proc_close($process) === 0, 'worker failed ' . $error);
    }
    sort($outcomes);
    check($outcomes[0] === 'claimed' || $outcomes[1] === 'claimed', 'last share has a winner');
    check(count(array_filter($outcomes, fn ($value) => $value === 'claimed')) === 1
        && count(Packets::claims($random['id'])) === 1, 'last share contention');
    check(Packets::detail($random['id'], 'sender')['best_claim_id'] !== null, 'best claim');
    echo "PASS concurrent last share and best claim\n";

    MinePublication::$mode = 1303;
    $failed = send('publish-reject', 'single', '1.00', 1);
    check($failed['status'] === 'cancelled' && !Packets::refund($failed['id']), 'definitive rejection automatically refunds');
    MinePublication::$mode = 500;
    $unknown = send('publish-unknown', 'single', '1.00', 1);
    $sends = MinePublication::$sends;
    check($unknown['status'] === 'publish_unknown' && !Packets::refund($unknown['id']), 'uncertain send retains funds');
    send('publish-unknown', 'single', '1.00', 1);
    check(MinePublication::$sends === $sends, 'uncertain send is not repeated');
    MinePublication::$mode = 0;
    OrdinaryPublication::reconcile($unknown['id'], false);
    check(Packets::packet($unknown['id'])['status'] === 'open', 'confirmed ambiguous publication becomes open');
    echo "PASS publication failure and reconciliation\n";

    $group = send('dismiss', 'equal', '1.00', 2);
    $testTree = dirname(getenv('ORDINARY_TEST_SERVICES') ?: $root . '/app/service', 2);
    require $testTree . '/app/service/OpenImWebhookService.php';
    require $testTree . '/app/controller/admin/MineController.php';
    $dismiss = new \ReflectionMethod(\app\service\OpenImWebhookService::class, 'handleAfterDismissGroup');
    $dismiss->invoke(null, ['groupID' => 'ordinary-group']);
    denied(fn () => Packets::claim($group['id'], 'peer'));
    $admin = new \app\controller\admin\MineController();
    $query = $app->request->withGet(['type' => 'ordinary', 'group_name' => 'Fixture group', 'status' => 'refund_pending', 'kind' => 'equal']);
    $adminList = json_decode($admin->index($query)->getContent(), true);
    check(($adminList['data']['total'] ?? 0) === 1 && ($adminList['data']['rows'][0]['id'] ?? null) === $group['id'], 'admin pending refund filters');
    $query->withGet(['type' => 'ordinary', 'packet_id' => $group['id']]);
    $adminDetail = json_decode($admin->detail($query)->getContent(), true);
    check(($adminDetail['data']['packet']['status'] ?? null) === 'refund_pending', 'admin pending refund detail');
    check(Packets::refund($group['id']) && Packets::packet($group['id'])['refund_reason'] === 'dismissed', 'early dismissal refund');
    $history = MineLedger::history(MineLedger::user('sender'), 1, 'ordinary_refund', 'income');
    check($history['total'] === 2 && $history['rows'][0]['packet_id'] === $group['id'], 'wallet refund filter');
    $remaining = Db::table('ordinary_packets')->where('sender_id', 'sender')->sum('remaining');
    $received = MineMoney::add(MineMoney::fromStorage(balance('peer')), MineMoney::fromStorage(balance('member')));
    check(MineMoney::fromStorage((string)$remaining) + $received + MineMoney::fromStorage(balance('sender')) === 10000, 'global conservation');
    echo "PASS group dismissal, wallet and conservation\n";

    Db::table('mine_accounts')->where('owner_key', MineLedger::user('sender'))->update(['balance' => MineMoney::storageValue(PHP_INT_MAX - 100)]);
    denied(fn () => MineLedger::adjust('sender', 1, 1, 'refund reserve', 'ordinary-headroom', null));
    Db::table('ordinary_packets')->where('id', $unknown['id'])->update(['expires_at' => '2000-01-01 00:00:00']);
    check(Packets::refund($unknown['id']) && balance('sender') === MineMoney::format(PHP_INT_MAX), 'reserved refund can reach exact maximum');
    echo "PASS shared wallet refund headroom\n";

    // The packet ID is random. Use a reverse-ID seed to verify that time
    // takes precedence and that equal timestamps stay ordered across pages.
    $row = Packets::packet($single['id']);
    $row['sender_id'] = 'report-order-fixture';
    for ($n = 1; $n <= 31; ++$n) {
        $row['id'] = str_pad(dechex($n), 32, '0', STR_PAD_LEFT);
        $row['request_id'] = $row['id'];
        $row['created_at'] = $n === 1 ? '2026-01-02 00:00:00' : '2026-01-01 00:00:00';
        Db::table('ordinary_packets')->insert($row);
    }
    $query->withGet(['type' => 'ordinary', 'user_id' => $row['sender_id']]);
    $report = json_decode($admin->index($query)->getContent(), true)['data'];
    check($report['total'] === 31 && $report['rows'][0]['id'] === str_pad('1', 32, '0', STR_PAD_LEFT)
        && $report['rows'][1]['id'] === $row['id'], 'report date descending and ID tie breaker ' .
        json_encode([$report['total'], array_column(array_slice($report['rows'], 0, 2), 'id')]));
    $query->withGet(['type' => 'ordinary', 'user_id' => $row['sender_id'], 'page' => 2]);
    $nextPage = json_decode($admin->index($query)->getContent(), true)['data'];
    check(count($nextPage['rows']) === 1 && str_ends_with($nextPage['rows'][0]['id'], '2'), 'report pagination preserves tie order');
    echo "PASS admin time order and pagination\n";

    // Use a separate group lifecycle inside the disposable database.
    Db::table('ordinary_packet_dismissed_groups')->where('group_id', 'ordinary-group')->delete();
    \app\service\OpenImService::$memberCount = 105;
    $full = send('max-shares', 'random', '1.00', 100);
    check($full['shares'] === 100, 'maximum group shares');
    for ($i = 1; $i <= 100; ++$i) Packets::claim($full['id'], 'burst-' . $i);
    $records = Packets::claims($full['id']);
    check(count($records) === 100 && array_sum(array_map(fn ($record) => MineMoney::fromStorage($record['amount']), $records)) === 100,
        '100 minimum-denomination claims conserve the total');
    check(Packets::packet($full['id'])['status'] === 'filled' && !Packets::refund($full['id']), 'fully claimed packet has no refund');
    check(Packets::detail($full['id'], 'sender')['best_claim_id'] === $records[0]['id'], 'tied handiest award uses first claim');
    denied(fn () => Packets::claim($full['id'], 'burst-101'));
    echo "PASS 100-share packet, minimum amounts and first-claim tie break\n";

    $burst = send('burst', 'random', '7.00', 7);
    $jobs = [];
    foreach (range(1, 16) as $i) {
        $user = 'burst-' . $i;
        $job = proc_open([PHP_BINARY, __FILE__, 'worker', $burst['id'], $user],
            [1 => ['pipe', 'w'], 2 => ['pipe', 'w']], $pipes);
        $jobs[$user] = [$job, $pipes];
    }
    $retry = [];
    foreach ($jobs as $user => [$job, $pipes]) {
        $result = trim(stream_get_contents($pipes[1]));
        $error = stream_get_contents($pipes[2]);
        foreach ($pipes as $pipe) fclose($pipe);
        check(proc_close($job) === 0 && in_array($result, ['claimed', 'busy', 'rejected'], true), 'burst worker ' . $error);
        if ($result === 'busy') $retry[] = $user;
    }
    foreach ($retry as $user) {
        if (Packets::packet($burst['id'])['status'] === 'filled') break;
        Packets::claim($burst['id'], $user);
    }
    $claims = Packets::claims($burst['id']);
    check(count($claims) === 7 && count(array_unique(array_column($claims, 'user_id'))) === 7
        && array_sum(array_map(fn ($row) => MineMoney::fromStorage($row['amount']), $claims)) === 700,
        'concurrent distinct requests and retries conserve all seven shares');
    echo "PASS 16 concurrent participants on seven shares plus retry\n";

    $snapshot = send('snapshot-race', 'equal', '1.00', 2);
    \app\service\OpenImService::$onMemberLookup = fn () => Packets::claim($snapshot['id'], 'peer');
    $beforeClaim = Packets::detail($snapshot['id'], 'peer');
    $afterClaim = Packets::detail($snapshot['id'], 'peer');
    check($beforeClaim['claimed'] === 0 && $beforeClaim['my_amount'] === null && $beforeClaim['claims'] === [],
        'detail must use one claim snapshot');
    check($afterClaim['claimed'] === 1 && $afterClaim['my_amount'] === '1.00' && count($afterClaim['claims']) === 1,
        'next snapshot includes committed claim');
    echo "PASS ordinary detail remains consistent when a claim commits during a read\n";

    $mineId = bin2hex(random_bytes(16));
    MineLedger::adjust('mine-fixture-sender', 1000, 1, 'Isolated test fixture', $mineId, null);
    MineLedger::adjust('burst-200', 300, 1, 'Isolated test fixture', $mineId, null);
    \app\service\MinePackets::transaction(function () use ($mineId) {
        Db::table('mine_packets')->insert([
            'id' => $mineId, 'group_id' => 'ordinary-group', 'sender_id' => 'mine-fixture-sender', 'sender_name' => 'Mine fixture',
            'owner_id' => 'mine-fixture-owner', 'request_id' => $mineId, 'request_hash' => str_repeat('a', 64), 'rule_id' => 0,
            'rule_snapshot' => '{"shares":2,"mines":1,"odds":"0.2000","ttl_seconds":300}',
            'mines' => '[2]', 'portions' => '[112,885]', 'original' => '10.00', 'deduction' => '0.03',
            'distributed' => '9.97', 'remaining' => '9.97', 'payout' => '2.00', 'fee_rate' => 500, 'share_rate' => 1000,
            'fee_source' => 'system', 'share_source' => 'system', 'status' => 'open', 'publish_attempted' => 1,
            'published_at' => \app\service\MinePackets::now(), 'expires_at' => gmdate('Y-m-d H:i:s', time() + 300),
        ]);
        $senderKey = MineLedger::user('mine-fixture-sender');
        $accounts = MineLedger::lock([$senderKey, MineLedger::SYSTEM]);
        MineLedger::post($accounts[$senderKey], -1000, 'send', 'send:' . $mineId, $mineId);
        MineLedger::post($accounts[MineLedger::SYSTEM], 3, 'deduction', 'send:' . $mineId, $mineId);
    });
    denied(fn () => \app\service\MinePackets::claim($mineId, 'burst-201'));
    check((int)\app\service\MinePackets::packet($mineId)['claimed'] === 0, 'insufficient mine balance does not hold a share');
    \app\service\MinePackets::claim($mineId, 'burst-200');
    \app\service\MinePackets::claim($mineId, 'burst-200');
    check(balance('burst-200') === '2.12' && balance('mine-fixture-sender') === '1.70'
        && balance('mine-fixture-owner') === '0.20'
        && (string)Db::table('mine_accounts')->where('owner_key', MineLedger::SYSTEM)->value('balance') === '0.13',
        'mine payout and split posted only once');
    Db::table('mine_packets')->where('id', $mineId)->update(['expires_at' => '2000-01-01 00:00:00']);
    check(\app\service\MinePackets::refund($mineId) && !\app\service\MinePackets::refund($mineId)
        && balance('mine-fixture-sender') === '10.55', 'mine expiry refunds only the remaining share');
    echo "PASS mine payout, platform and owner shares, insufficient balance and expiry refund\n";

    $mixed = \app\service\MinePackets::packet($mineId);
    $mixed['id'] = $mixed['request_id'] = bin2hex(random_bytes(16));
    $mixed['sender_id'] = 'sender';
    $mixed['status'] = 'open';
    $mixed['claimed'] = 0;
    $mixed['remaining'] = '9.97';
    $mixed['refunded'] = '0.00';
    Db::table('mine_packets')->insert($mixed);
    Db::table('ordinary_packets')->where('id', $snapshot['id'])->update(['expires_at' => '2000-01-01 00:00:00']);
    Db::table('mine_accounts')->where('owner_key', MineLedger::user('sender'))
        ->update(['balance' => MineMoney::storageValue(PHP_INT_MAX - 1097)]);
    denied(fn () => MineLedger::adjust('sender', 1, 1, 'Both types require their refund reserve', 'mixed-headroom', null));
    $refundJobs = [];
    foreach ([['refund', $snapshot['id']], ['mine-refund', $mixed['id']]] as [$mode, $id]) {
        $job = proc_open([PHP_BINARY, __FILE__, $mode, $id], [1 => ['pipe', 'w'], 2 => ['pipe', 'w']], $pipes);
        $refundJobs[] = [$job, $pipes];
    }
    foreach ($refundJobs as [$job, $pipes]) {
        $result = trim(stream_get_contents($pipes[1]));
        $error = stream_get_contents($pipes[2]);
        foreach ($pipes as $pipe) fclose($pipe);
        check(proc_close($job) === 0 && $result === 'refunded', 'mixed refund ' . $error);
    }
    check(balance('sender') === MineMoney::format(PHP_INT_MAX), 'concurrent refunds reserve both packet types');
    echo "PASS shared headroom and concurrent refunds across both packet types\n";

    $fallback = send('redis-fallback', 'equal', '0.01', 1);
    $fallbackWorkers = [];
    foreach (['burst-201', 'burst-202'] as $user) {
        $job = proc_open([PHP_BINARY, __FILE__, 'worker-no-redis', $fallback['id'], $user],
            [1 => ['pipe', 'w'], 2 => ['pipe', 'w']], $pipes);
        $fallbackWorkers[] = [$job, $pipes];
    }
    $outcomes = [];
    foreach ($fallbackWorkers as [$job, $pipes]) {
        $outcomes[] = trim(stream_get_contents($pipes[1]));
        $error = stream_get_contents($pipes[2]);
        foreach ($pipes as $pipe) fclose($pipe);
        check(proc_close($job) === 0, 'Redis fallback worker ' . $error);
    }
    sort($outcomes);
    check($outcomes === ['claimed', 'rejected'] && count(Packets::claims($fallback['id'])) === 1, 'Redis outage does not oversell');
    echo "PASS concurrent claims with Redis admission unavailable\n";
    echo "PASS ordinary packet functional suite\n";
}
