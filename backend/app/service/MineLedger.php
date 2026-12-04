<?php

namespace app\service;

use think\facade\Db;

final class MineLedger
{
    public const SYSTEM = 'system:red-packet';

    public static function user(string $id): string
    {
        return 'user:' . $id;
    }

    public static function lock(array $keys): array
    {
        $keys = array_values(array_unique($keys));
        sort($keys, SORT_STRING);
        $accounts = [];
        foreach ($keys as $key) {
            if (!Db::table('mine_accounts')->where('owner_key', $key)->find()) {
                Db::execute('INSERT IGNORE INTO mine_accounts (owner_key) VALUES (?)', [$key]);
            }
        }
        $ids = Db::table('mine_accounts')->whereIn('owner_key', $keys)->order('id')->column('owner_key', 'id');
        foreach ($ids as $id => $key) $accounts[$key] = Db::table('mine_accounts')->where('id', $id)->lock(true)->find();
        return $accounts;
    }

    public static function post(array &$account, int $delta, string $kind, string $settlement, ?string $packet = null, ?int $actor = null, ?string $reason = null, ?int $reverses = null): int
    {
        $before = MineMoney::fromStorage($account['balance']);
        $after = MineMoney::add($before, $delta);
        if ($after < 0) throw new \DomainException('可用USDT不足');
        if ($delta > 0 && $after > 0 && str_starts_with($account['owner_key'], 'user:')) {
            self::assertRefundHeadroom(substr($account['owner_key'], 5), $after);
        }
        $id = Db::table('mine_ledger')->insertGetId([
            'account_id' => $account['id'], 'packet_id' => $packet, 'settlement_id' => $settlement,
            'kind' => $kind, 'delta' => MineMoney::storageValue($delta), 'before_balance' => MineMoney::storageValue($before), 'after_balance' => MineMoney::storageValue($after),
            'actor_id' => $actor, 'reason' => $reason, 'reverses_id' => $reverses,
        ]);
        $account['balance'] = MineMoney::format($after);
        Db::table('mine_accounts')->where('id', $account['id'])->update(['balance' => MineMoney::storageValue($after)]);
        return (int)$id;
    }

    private static function assertRefundHeadroom(string $user, int $balance): void
    {
        // The account lock serializes new debits and credits. Other claims can
        // only reduce the amount this account may need to receive back.
        $rows = Db::query(
            "SELECT (SELECT COALESCE(SUM(CASE WHEN status='open' THEN remaining ELSE original END),0) "
            . "FROM mine_packets WHERE sender_id=? AND status IN ('publishing','publish_failed','publish_unknown','open')) "
            . "+ (SELECT COALESCE(SUM(remaining),0) FROM ordinary_packets WHERE sender_id=? "
            . "AND status IN ('publishing','publish_unknown','publish_failed','open')) > CAST(? AS DECIMAL(65,2)) AS overflowed",
            [$user, $user, MineMoney::format(PHP_INT_MAX - $balance)]
        );
        if ((int)$rows[0]['overflowed'] === 1) throw new \OverflowException('余额与待退红包金额合计超出可记账范围');
    }

    public static function adjust(string $user, int $delta, int $admin, string $reason, string $key, ?int $reverses): array
    {
        return MinePackets::transaction(function () use ($user, $delta, $admin, $reason, $key, $reverses) {
            $accounts = self::lock([self::user($user)]);
            $account = &$accounts[self::user($user)];
            $event = "adjust:{$admin}:{$key}";
            $existing = Db::table('mine_ledger')->where('account_id', $account['id'])->where('settlement_id', $event)->find();
            if ($existing) {
                if (MineMoney::fromStorage($existing['delta']) !== $delta || $existing['reason'] !== $reason ||
                    (int)$existing['reverses_id'] !== (int)$reverses) throw new \DomainException('调账请求编号已使用');
                return self::publicRow($existing);
            }
            if ($reverses) {
                $source = Db::table('mine_ledger')->where('id', $reverses)->where('account_id', $account['id'])->find();
                if (!$source || $source['kind'] !== 'adjust' || MineMoney::fromStorage($source['delta']) !== -$delta) {
                    throw new \DomainException('原调账流水或冲回金额不匹配');
                }
                if (Db::table('mine_ledger')->where('reverses_id', $reverses)->find()) throw new \DomainException('原调账已冲回');
            }
            $id = self::post($account, $delta, $reverses ? 'adjust_reversal' : 'adjust', $event, null, $admin, $reason, $reverses);
            return self::publicRow(Db::table('mine_ledger')->where('id', $id)->find());
        });
    }

    public static function history(string $key, int $page, string $kind = '', string $direction = '', string $from = '', string $to = ''): array
    {
        $account = Db::table('mine_accounts')->where('owner_key', $key)->find();
        $query = Db::table('mine_ledger')->alias('l')->where('l.account_id', $account['id'] ?? 0);
        if ($kind !== '') $query->where('l.kind', $kind);
        if (in_array($direction, ['income', 'expense'], true)) $query->where('l.delta', $direction === 'income' ? '>' : '<', 0);
        if ($from !== '') $query->where('l.created_at', '>=', $from);
        if ($to !== '') $query->where('l.created_at', '<=', $to);
        $total = (int)(clone $query)->count();
        $page = max(1, $page);
        $rows = $page > intdiv($total > 0 ? $total - 1 : 0, 30) + 1 ? [] :
            $query->leftJoin('mine_packets p', 'p.id = l.packet_id')->leftJoin('ordinary_packets o', 'o.id = l.packet_id')
                ->field('l.*,COALESCE(p.group_id,o.group_id) AS group_id')
                ->order('l.id', 'desc')->page($page, 30)->select()->toArray();
        return ['balance' => (string)($account['balance'] ?? '0.00'), 'total' => $total, 'rows' => array_map(self::publicRow(...), $rows)];
    }

    public static function publicRow(array $row): array
    {
        foreach (['delta', 'before_balance', 'after_balance'] as $field) $row[$field] = (string)$row[$field];
        return $row;
    }
}
