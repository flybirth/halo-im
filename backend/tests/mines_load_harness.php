<?php

namespace app\service {
    // Replace only the external membership lookup in the isolated benchmark.
    final class OpenImService
    {
        public static function getGroupInfo(string $id): array
        {
            if (getenv('MINE_LOAD_SLOW_IM') === '1') usleep(150000);
            return ['groupID' => $id, 'ownerUserID' => 'perf-sender', 'status' => 0];
        }

        public static function getGroupMember(string $id, string $user): ?array
        {
            if (getenv('MINE_LOAD_SLOW_IM') === '1') usleep(150000);
            return str_starts_with($user, 'perf-') ? ['userID' => $user] : null;
        }
    }
}

namespace {
    use app\service\MineLedger;
    use app\service\MineMoney;
    use app\service\MinePackets;
    use think\facade\Db;

    function check(bool $condition, string $message): void
    {
        if (!$condition) throw new \RuntimeException($message);
    }

    check(getenv('DATABASE_HOSTNAME') === 'imhb-mines-db' && getenv('REDIS_HOST') === 'imhb-mines-redis', 'Isolated data services required');
    $secret = getenv('MINE_LOAD_KEY');
    check(is_string($secret) && $secret !== '', 'Test key required');
    require '/var/www/html/vendor/autoload.php';
    (new think\App())->initialize();

    function setupPack(string $run, string $sender, int $count, bool $forcedHit): string
    {
        $id = bin2hex(random_bytes(16));
        $parts = $forcedHit ? [5012,4983] : MineMoney::split(10000, $count, 5);
        MinePackets::transaction(function () use ($id, $run, $sender, $parts, $count) {
            Db::table('mine_packets')->insert([
                'id'=>$id, 'group_id'=>'perf-'.$run, 'sender_id'=>$sender, 'sender_name'=>'Load fixture', 'owner_id'=>$sender,
                'request_id'=>$id, 'request_hash'=>str_repeat('a',64), 'rule_id'=>0,
                'rule_snapshot'=>json_encode(['shares'=>$count,'mines'=>1,'odds'=>'1.2000','ttl_seconds'=>300]),
                'mines'=>'[2]', 'portions'=>json_encode($parts), 'original'=>'100.00', 'deduction'=>'0.05',
                'distributed'=>'99.95', 'remaining'=>'99.95', 'payout'=>'120.00', 'fee_rate'=>500, 'share_rate'=>200,
                'fee_source'=>'system', 'share_source'=>'system', 'status'=>'open', 'publish_attempted'=>1,
                'published_at'=>MinePackets::now(), 'expires_at'=>gmdate('Y-m-d H:i:s',time()+300),
            ]);
            $key = MineLedger::user($sender);
            $accounts = MineLedger::lock([$key, MineLedger::SYSTEM]);
            MineLedger::post($accounts[$key], -10000, 'send', 'send:'.$id, $id);
            MineLedger::post($accounts[MineLedger::SYSTEM], 5, 'deduction', 'send:'.$id, $id);
        });
        return $id;
    }

    function setupRun(string $mode, int $clients): array
    {
        check(in_array($mode,['burst','duplicate','cross','expiry'],true) && $clients>=1 && $clients<=200, 'Invalid fixture');
        $id=bin2hex(random_bytes(6));
        $sender='perf-'.$id.'-sender';
        MineLedger::adjust($sender,1000000,1,'Isolated concurrency',bin2hex(random_bytes(12)),null);
        $users=[];
        for ($i=0; $i<($mode==='burst' || $mode==='expiry' ? $clients : 1); $i++) {
            $user='perf-'.$id.'-'.$i;
            MineLedger::adjust($user,$mode==='cross' ? 12000 : 100000,1,'Isolated concurrency',bin2hex(random_bytes(12)),null);
            $users[]=$user;
        }
        $packets=[];
        for ($i=0; $i<($mode==='cross' ? 5 : 1); $i++) {
            $packets[]=setupPack($id,$sender,$mode==='cross' ? 2 : 7,$mode==='cross');
        }
        if ($mode==='expiry') {
            Db::execute('UPDATE mine_packets SET expires_at=UTC_TIMESTAMP(6)+INTERVAL 1 SECOND WHERE id=?', [$packets[0]]);
        }
        return ['id'=>$id,'sender'=>$sender,'users'=>$users,'packets'=>$packets];
    }

    function auditRun(array $fixture): array
    {
        $claimed=0;
        $refunds=0;
        foreach ($fixture['packets'] as $id) {
            Db::table('mine_packets')->where('id',$id)->where('status','open')->update(['expires_at'=>gmdate('Y-m-d H:i:s',time()-1)]);
            MinePackets::refund($id);
            check(!MinePackets::refund($id),'Duplicate refund');
            $packet=MinePackets::packet($id);
            $rows=Db::table('mine_claims')->where('packet_id',$id)->select()->toArray();
            $claimed+=count($rows);
            $received=array_sum(array_map(fn($row)=>MineMoney::fromStorage($row['amount']),$rows));
            check(count($rows)===(int)$packet['claimed'],'Claim count mismatch');
            check(MineMoney::fromStorage($packet['original'])===MineMoney::fromStorage($packet['deduction'])+MineMoney::fromStorage($packet['distributed']),'Original amount mismatch');
            check($received+MineMoney::fromStorage($packet['refunded'])===MineMoney::fromStorage($packet['distributed']),'Share plus refund mismatch');
            check(Db::table('mine_ledger')->where('packet_id',$id)->where('kind','receive')->count()===count($rows),'Wrong receive ledger count');
            $pay=(int)Db::table('mine_ledger')->where('packet_id',$id)->where('kind','payout')->count();
            check($pay===count(array_filter($rows,fn($r)=>MineMoney::fromStorage($r['payout'])>0)),'Wrong payout ledger count');
            $refunds+= (int)Db::table('mine_ledger')->where('packet_id',$id)->where('kind','expiry_refund')->count();
        }
        foreach ([$fixture['sender'],...$fixture['users']] as $user) {
            $account=Db::table('mine_accounts')->where('owner_key',MineLedger::user($user))->find();
            $after=0;
            foreach (Db::table('mine_ledger')->where('account_id',$account['id'])->order('id')->select() as $row) {
                check(MineMoney::fromStorage($row['before_balance'])===$after,'Broken wallet chain');
                $after+=MineMoney::fromStorage($row['delta']);
                check($after>=0 && $after===MineMoney::fromStorage($row['after_balance']),'Wrong balance');
            }
            check(MineMoney::fromStorage($account['balance'])===$after,'Wallet balance mismatch');
        }
        return ['claims'=>$claimed,'refunds'=>$refunds,'mismatches'=>0];
    }

    if (PHP_SAPI==='cli') {
        try {
            $data=match($argv[1] ?? '') {
                'setup'=>setupRun($argv[2],(int)$argv[3]),
                'audit'=>auditRun(json_decode($argv[2],true,512,JSON_THROW_ON_ERROR)),
                default=>throw new \RuntimeException('Unknown benchmark command'),
            };
            echo json_encode($data,JSON_THROW_ON_ERROR),PHP_EOL;
        } catch (\Throwable $error) {
            fwrite(STDERR,$error->getMessage().PHP_EOL);
            exit(1);
        }
        exit;
    }

    header('Content-Type: application/json');
    if (!hash_equals($secret,(string)($_SERVER['HTTP_X_MINE_LOAD_KEY'] ?? ''))) {
        http_response_code(403);
        echo '{}';
        exit;
    }
    $input=json_decode(file_get_contents('php://input'),true,512,JSON_THROW_ON_ERROR);
    if (($input['fault'] ?? '')==='redis') putenv('REDIS_PORT=1');
    if (($input['fault'] ?? '')==='openim') putenv('MINE_LOAD_SLOW_IM=1');
    try {
        if (($input['fault'] ?? '')==='expiry') usleep(1100000);
        $result=MinePackets::claim($input['packet'],$input['user']);
        echo json_encode(['code'=>0,'claimed'=>$result['claimed'],'received'=>isset($result['mine'])]);
    } catch (\DomainException $error) {
        echo json_encode(['code'=>$error->getCode() ?: 1001,'message'=>$error->getMessage()]);
    } catch (\Throwable $error) {
        http_response_code(500);
        echo json_encode(['code'=>500,'message'=>get_class($error)]);
    }
}
