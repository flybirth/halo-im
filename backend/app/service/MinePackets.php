<?php

namespace app\service;

use think\facade\Db;

final class MinePackets
{
    public static function create(string $groupId, string $user, array $input): array
    {
        $group = MinePolicy::group($groupId, $user);
        $amount = MineMoney::parse($input['amount'] ?? '');
        $request = (string)($input['request_id'] ?? '');
        if (!preg_match('/^[a-zA-Z0-9_-]{16,64}$/D', $request)) throw new \DomainException('请求编号无效');
        $mines = $input['mines'] ?? [];
        if (!is_array($mines) || !array_is_list($mines) || count($mines) > 10
            || array_filter($mines, static fn ($n) => !is_int($n) || $n < 0 || $n > 9)) {
            throw new \DomainException('雷号必须是 0 至 9');
        }
        sort($mines, SORT_NUMERIC);
        $ruleId = (int)($input['rule_id'] ?? 0);
        $hash = hash('sha256', json_encode([$groupId, $ruleId, $amount, $mines], JSON_THROW_ON_ERROR));
        $id = self::transaction(function () use ($groupId, $group, $user, $amount, $request, $mines, $ruleId, $hash) {
            $existing = Db::table('mine_packets')->where('sender_id', $user)->where('request_id', $request)->find();
            if ($existing) return self::sameRequest($existing, $hash);
            Db::table('mine_settings')->where('id', 1)->lock(true)->find();
            $existing = Db::table('mine_packets')->where('sender_id', $user)->where('request_id', $request)->lock(true)->find();
            if ($existing) return self::sameRequest($existing, $hash);
            $policy = MinePolicy::effective($groupId, $group, $user);
            if (!$policy['can_send']) throw new \DomainException('本群未开放你的发包权限');
            if ($policy['fee'] + $policy['share_rate'] > 10000) throw new \DomainException('当前手续费和分成合计超过 100%');
            $rule = Db::table('mine_rules')->where('id', $ruleId)->where('enabled', 1)->find();
            if (!$rule) throw new \DomainException('玩法已停用');
            if (count($mines) !== (int)$rule['mines'] || count(array_unique($mines)) !== count($mines)) {
                throw new \DomainException('请按玩法选择不同雷号');
            }
            if ($amount < MineMoney::fromStorage($rule['minimum'])) throw new \DomainException('低于玩法最低发包金额');
            $deduction = random_int(1, 9);
            $parts = MineMoney::split($amount, (int)$rule['shares'], $deduction);
            $payout = MineMoney::rate($amount, (int)$rule['odds'], true);
            $nickname = Db::table('users')->where('user_id', $user)->value('nickname') ?: $user;
            $id = bin2hex(random_bytes(16));
            Db::table('mine_packets')->insert([
                'id' => $id, 'group_id' => $groupId, 'sender_id' => $user, 'sender_name' => $nickname, 'owner_id' => $policy['owner'],
                'request_id' => $request, 'request_hash' => $hash, 'rule_id' => $ruleId,
                'rule_snapshot' => json_encode(MinePolicy::rule($rule), JSON_THROW_ON_ERROR),
                'mines' => json_encode($mines, JSON_THROW_ON_ERROR), 'portions' => json_encode($parts, JSON_THROW_ON_ERROR),
                'original' => MineMoney::storageValue($amount), 'deduction' => MineMoney::storageValue($deduction), 'distributed' => MineMoney::storageValue($amount - $deduction),
                'remaining' => MineMoney::storageValue($amount - $deduction), 'payout' => MineMoney::storageValue($payout), 'fee_rate' => $policy['fee'],
                'share_rate' => $policy['share_rate'], 'fee_source' => $policy['fee_source'],
                'share_source' => $policy['share_source'], 'status' => 'publishing',
            ]);
            $sender = MineLedger::user($user);
            $accounts = MineLedger::lock([$sender, MineLedger::SYSTEM]);
            MineLedger::post($accounts[$sender], -$amount, 'send', "send:$id", $id);
            MineLedger::post($accounts[MineLedger::SYSTEM], $deduction, 'deduction', "send:$id", $id);
            return $id;
        });
        MinePublication::publish($id);
        return self::detail($id, $user, false);
    }

    private static function sameRequest(array $packet, string $hash): string
    {
        if (!hash_equals($packet['request_hash'], $hash)) throw new \DomainException('发包请求编号已用于其他参数');
        return $packet['id'];
    }

    public static function claim(string $id, string $user): array
    {
        self::validateId($id);
        $filledGroup = MineAdmission::filledGroup($id);
        if ($filledGroup !== null) return self::filledResponse($id, $filledGroup, $user);
        $packet = self::packet($id);
        if ($packet['status'] === 'filled') {
            MineAdmission::rememberFilled($id, $packet['group_id']);
            return self::filledResponse($id, $packet['group_id'], $user);
        }
        $existing = self::claimed($id, $user);
        if ($existing) {
            MinePolicy::group($packet['group_id'], $user);
            return self::detail($id, $user, false);
        }
        try {
            MineAdmission::run($id, function () use ($packet, $id, $user) {
                MinePolicy::group($packet['group_id'], $user);
                $result = self::settleClaim($id, $user);
                if ($result['filled']) MineAdmission::rememberFilled($id, $packet['group_id']);
                return $result;
            });
        } catch (\DomainException $error) {
            if ($error->getCode() === 429 && (MineAdmission::filledGroup($id) !== null
                || Db::table('mine_packets')->where('id', $id)->value('status') === 'filled')) {
                MineAdmission::rememberFilled($id, $packet['group_id']);
                return self::filledResponse($id, $packet['group_id'], $user);
            }
            throw $error;
        }
        return self::detail($id, $user, false);
    }

    private static function filledResponse(string $id, string $group, string $user): array
    {
        MinePolicy::group($group, $user);
        if (self::claimed($id, $user)) return self::detail($id, $user, false);
        throw new \DomainException('红包已领完');
    }

    private static function settleClaim(string $id, string $user): array
    {
        return self::transaction(function () use ($id, $user) {
            $packet = self::packet($id, true);
            if (self::claimed($id, $user)) return ['filled' => $packet['status'] === 'filled'];
            if ($packet['sender_id'] === $user) throw new \DomainException('发包人不能抢自己的红包');
            if ($packet['status'] === 'filled') throw new \DomainException('红包已领完');
            if ($packet['status'] !== 'open' || $packet['expires_at'] <= self::now()) throw new \DomainException('红包当前不可领取');
            $index = (int)$packet['claimed'];
            $portions = json_decode($packet['portions'], true, 512, JSON_THROW_ON_ERROR);
            $amount = (int)$portions[$index];
            $hit = in_array($amount % 10, json_decode($packet['mines'], true, 512, JSON_THROW_ON_ERROR), true);
            $potentialPayout = MineMoney::fromStorage($packet['payout']);
            $payout = $hit ? $potentialPayout : 0;
            $fee = MineMoney::rate($payout, (int)$packet['fee_rate']);
            $share = MineMoney::rate($payout, (int)$packet['share_rate']);
            $receiver = MineLedger::user($user);
            $sender = MineLedger::user($packet['sender_id']);
            $owner = MineLedger::user($packet['owner_id']);
            $keys = [$receiver];
            if ($payout > 0) $keys[] = $sender;
            if ($fee > 0) $keys[] = MineLedger::SYSTEM;
            if ($share > 0) $keys[] = $owner;
            $accounts = MineLedger::lock($keys);
            if (MineMoney::fromStorage($accounts[$receiver]['balance']) < $potentialPayout) throw new \DomainException('可用积分不足');
            $name = Db::table('users')->where('user_id', $user)->value('nickname') ?: $user;
            $claim = Db::table('mine_claims')->insertGetId([
                'packet_id' => $id, 'user_id' => $user, 'nickname' => $name, 'portion' => $index,
                'amount' => MineMoney::storageValue($amount), 'hit' => (int)$hit, 'payout' => MineMoney::storageValue($payout),
                'fee' => MineMoney::storageValue($fee), 'share' => MineMoney::storageValue($share),
            ]);
            $event = "claim:$claim";
            $filled = $index + 1 === count($portions);
            Db::table('mine_packets')->where('id', $id)->update([
                'claimed' => $index + 1, 'remaining' => MineMoney::storageValue(MineMoney::fromStorage($packet['remaining']) - $amount),
                'status' => $filled ? 'filled' : 'open',
            ]);
            if ($payout > 0) MineLedger::post($accounts[$receiver], -$payout, 'payout', $event, $id);
            MineLedger::post($accounts[$receiver], $amount, 'receive', $event, $id);
            if ($payout > 0) {
                MineLedger::post($accounts[$sender], $payout - $fee - $share, 'payout_income', $event, $id);
                if ($fee > 0) MineLedger::post($accounts[MineLedger::SYSTEM], $fee, 'fee', $event, $id);
                if ($share > 0) MineLedger::post($accounts[$owner], $share, 'owner_share', $event, $id);
            }
            return ['filled' => $filled];
        });
    }

    public static function refund(string $id, bool $cancel = false): bool
    {
        return self::transaction(function () use ($id, $cancel) {
            $packet = self::packet($id, true);
            if ($cancel) {
                if (!in_array($packet['status'], ['publishing', 'publish_failed'], true) || (int)$packet['publish_attempted'] === 1) {
                    return false;
                }
            } elseif ($packet['status'] !== 'open' || $packet['expires_at'] > self::now()) {
                return false;
            }
            $sender = MineLedger::user($packet['sender_id']);
            $accounts = MineLedger::lock($cancel ? [$sender, MineLedger::SYSTEM] : [$sender]);
            $refund = MineMoney::fromStorage($packet[$cancel ? 'original' : 'remaining']);
            $event = "refund:$id";
            Db::table('mine_packets')->where('id', $id)->update([
                'status' => $cancel ? 'cancelled' : 'expired', 'remaining' => '0.00', 'refunded' => MineMoney::storageValue($refund),
            ]);
            if ($refund > 0) MineLedger::post($accounts[$sender], $refund, $cancel ? 'publish_refund' : 'expiry_refund', $event, $id);
            if ($cancel) MineLedger::post($accounts[MineLedger::SYSTEM], -MineMoney::fromStorage($packet['deduction']), 'deduction_reversal', $event, $id);
            return true;
        });
    }

    public static function detail(string $id, string $user, bool $verify = true): array
    {
        $packet = self::packet($id);
        if ($verify) MinePolicy::group($packet['group_id'], $user);
        $claimed = (int)$packet['claimed'];
        $mine = self::claimed($id, $user, $claimed);
        $rule = json_decode($packet['rule_snapshot'], true, 512, JSON_THROW_ON_ERROR);
        $status = $packet['status'];
        if ($status === 'open' && $packet['expires_at'] <= self::now()) $status = 'refund_pending';
        $ended = in_array($status, ['filled', 'expired', 'refund_pending', 'cancelled'], true);
        $view = [
            'id' => $id, 'group_id' => $packet['group_id'], 'sender_id' => $packet['sender_id'], 'sender_name' => $packet['sender_name'],
            'is_sender' => $packet['sender_id'] === $user, 'status' => $status, 'original' => (string)$packet['original'],
            'rule' => $rule, 'mines' => json_decode($packet['mines'], true), 'claimed' => $claimed,
            'expires_at' => $packet['expires_at'] ? str_replace(' ', 'T', $packet['expires_at']) . 'Z' : null,
            'server_now' => str_replace(' ', 'T', self::now()) . 'Z',
            'mine' => $mine ? self::publicClaim($mine, true) : null,
        ];
        if ($ended) {
            foreach (['deduction', 'distributed'] as $key) $view[$key] = (string)$packet[$key];
            if ($view['is_sender'] && in_array($status, ['expired', 'cancelled'], true)) {
                $view['refunded'] = (string)$packet['refunded'];
                $view['refund_ledger_id'] = Db::table('mine_ledger')->where('packet_id', $id)
                    ->whereIn('kind', ['expiry_refund', 'publish_refund'])->value('id');
            }
        }
        if ($ended || $mine || $view['is_sender']) {
            $rows = Db::table('mine_claims')->where('packet_id', $id)->where('portion', '<', $claimed)
                ->order('portion')->select()->toArray();
            $view['claims'] = array_map(fn ($row) => self::publicClaim($row, $row['user_id'] === $user), $rows);
        }
        return $view;
    }

    private static function publicClaim(array $row, bool $own): array
    {
        $result = ['user_id' => $row['user_id'], 'nickname' => $row['nickname'], 'hit' => (bool)$row['hit'],
            'amount' => (string)$row['amount'], 'created_at' => $row['created_at']];
        if ($own) {
            $result['payout'] = (string)$row['payout'];
            $result['net'] = MineMoney::format(MineMoney::fromStorage($row['amount']) - MineMoney::fromStorage($row['payout']));
        }
        return $result;
    }

    private static function claimed(string $id, string $user, ?int $snapshot = null): ?array
    {
        $query = Db::table('mine_claims')->where('packet_id', $id)->where('user_id', $user);
        if ($snapshot !== null) $query->where('portion', '<', $snapshot);
        return $query->find();
    }

    public static function packet(string $id, bool $lock = false): array
    {
        self::validateId($id);
        $query = Db::table('mine_packets')->where('id', $id);
        if ($lock) $query->lock(true);
        $packet = $query->find();
        if (!$packet) throw new \DomainException('红包不存在');
        return $packet;
    }

    private static function validateId(string $id): void
    {
        if (!preg_match('/^[a-f0-9]{32}$/D', $id)) throw new \DomainException('红包不存在');
    }

    public static function now(): string
    {
        return Db::query('SELECT UTC_TIMESTAMP(6) AS utc_now')[0]['utc_now'];
    }

    public static function transaction(callable $work): mixed
    {
        for ($attempt = 0; ; $attempt++) {
            try {
                Db::execute('SET TRANSACTION ISOLATION LEVEL READ COMMITTED');
                return Db::transaction($work);
            } catch (\Throwable $error) {
                if ($attempt >= 2 || !preg_match('/\b(1205|1213|40001)\b/', $error->getMessage())) throw $error;
                usleep(random_int(10000, 35000));
            }
        }
    }
}
