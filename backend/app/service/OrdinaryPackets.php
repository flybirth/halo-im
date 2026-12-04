<?php

namespace app\service;

use think\facade\Db;

final class OrdinaryPackets
{
    public const MAX_SHARE = 20000;
    public const MAX_COUNT = 100;
    public const TTL = 86400;

    public static function split(int $total, int $count): array
    {
        if ($count < 1 || $count > self::MAX_COUNT || $total < $count || $total > $count * self::MAX_SHARE) {
            throw new \DomainException('金额与红包份数不匹配');
        }
        $parts = [];
        for ($left = $count - 1; $left >= 0; --$left) {
            $amount = random_int(max(1, $total - $left * self::MAX_SHARE), min(self::MAX_SHARE, $total - $left));
            $parts[] = $amount;
            $total -= $amount;
        }
        for ($i = count($parts) - 1; $i > 0; --$i) {
            $j = random_int(0, $i);
            [$parts[$i], $parts[$j]] = [$parts[$j], $parts[$i]];
        }
        return $parts;
    }

    public static function send(string $user, array $input): array
    {
        $kind = $input['kind'] ?? '';
        $group = $input['group_id'] ?? '';
        $peer = $input['recipient_id'] ?? '';
        $request = $input['request_id'] ?? '';
        $greeting = $input['greeting'] ?? '';
        $count = filter_var($input['shares'] ?? null, FILTER_VALIDATE_INT);
        $amount = MineMoney::parse($input['amount'] ?? '');
        if (!in_array($kind, ['single', 'random', 'equal'], true) || !is_string($group) || !is_string($peer)
            || !is_string($request) || !preg_match('/^[a-zA-Z0-9_-]{16,64}$/D', $request)
            || !is_string($greeting) || !mb_check_encoding($greeting, 'UTF-8') || mb_strlen($greeting) > 30
            || $count === false || $count < 1 || $count > self::MAX_COUNT
            || strlen($group) > 100 || strlen($peer) > 100) {
            throw new \DomainException('红包参数无效');
        }
        if ($kind === 'single' ? ($count !== 1 || $group !== '' || $peer === '' || $peer === $user) : ($group === '' || $peer !== '')) {
            throw new \DomainException('红包会话无效');
        }
        if ($kind !== 'random' && ($amount < 1 || $amount > self::MAX_SHARE)) {
            throw new \DomainException('单份金额须在 0.01 到 200.00 USDT 之间');
        }
        $total = $kind === 'equal' ? $amount * $count : $amount;
        $greeting = trim($greeting) ?: '恭喜发财，大吉大利';
        $hash = hash('sha256', json_encode([$kind, $group, $peer, $amount, $count, $greeting], JSON_THROW_ON_ERROR));
        $existing = self::request($user, $request);
        if ($existing) return self::resumeRequest($existing, $hash, $user);

        if ($group !== '') {
            $info = MinePolicy::group($group);
            $member = OpenImService::getGroupMember($group, $user);
            if (!$member) throw new \DomainException('仅当前群成员可发红包');
            $role = (int)($member['roleLevel'] ?? 0);
            if (((int)($info['status'] ?? 0) === 3 && $role < 60)
                || ($role < 100 && (int)($member['muteEndTime'] ?? 0) > (int)(microtime(true) * 1000))) {
                throw new \DomainException('当前会话无法发送红包');
            }
            if (self::dismissed($group)) throw new \DomainException('群聊已解散');
            if ($count > (int)($info['memberCount'] ?? 0)) throw new \DomainException('红包份数不能超过群成员数');
            self::assertGroupProject($user, $group);
        } else {
            self::assertDirectPeer($user, $peer);
        }
        $portions = $kind === 'random' ? self::split($total, $count) : array_fill(0, $count, $amount);
        $packet = MinePackets::transaction(function () use ($user, $request, $group, $peer, $kind, $count, $total, $portions, $greeting, $hash) {
            $key = MineLedger::user($user);
            $accounts = MineLedger::lock([$key]);
            $existing = self::request($user, $request);
            if ($existing) return $existing;
            if ($group !== '' && self::dismissed($group)) throw new \DomainException('群聊已解散');
            $id = bin2hex(random_bytes(16));
            Db::table('ordinary_packets')->insert([
                'id' => $id, 'sender_id' => $user, 'sender_name' => self::name($user),
                'group_id' => $group ?: null, 'recipient_id' => $peer ?: null, 'kind' => $kind, 'greeting' => $greeting,
                'request_id' => $request, 'request_hash' => $hash, 'shares' => $count,
                'portions' => json_encode($portions, JSON_THROW_ON_ERROR), 'status' => 'publishing',
                'original' => MineMoney::storageValue($total), 'remaining' => MineMoney::storageValue($total),
            ]);
            MineLedger::post($accounts[$key], -$total, 'ordinary_send', "ordinary:send:$id", $id);
            return self::packet($id);
        });
        return self::resumeRequest($packet, $hash, $user);
    }

    private static function request(string $user, string $request): ?array
    {
        return Db::table('ordinary_packets')->where('sender_id', $user)->where('request_id', $request)->find();
    }

    private static function resumeRequest(array $packet, string $hash, string $user): array
    {
        if (!hash_equals($packet['request_hash'], $hash)) throw new \DomainException('请求编号已用于其他红包');
        OrdinaryPublication::publish($packet['id']);
        return self::detail($packet['id'], $user);
    }

    public static function claim(string $id, string $user): array
    {
        $packet = self::packet($id);
        if ($packet['group_id']) {
            MinePolicy::group($packet['group_id'], $user);
            self::assertGroupProject($user, $packet['group_id']);
        } elseif ($packet['recipient_id'] !== $user) {
            throw new \DomainException('仅红包接收方可领取');
        }
        if (self::ownClaim($id, $user)) return self::detail($id, $user);
        MineAdmission::run('ordinary-' . $id, fn () => MinePackets::transaction(function () use ($id, $user) {
            $current = self::packet($id, true);
            if (self::ownClaim($id, $user)) return [];
            if ($current['status'] !== 'open' || $current['expires_at'] <= MinePackets::now()
                || ($current['group_id'] && self::dismissed($current['group_id']))) {
                throw new \DomainException('红包已领完或已过期');
            }
            $index = (int)$current['claimed'];
            $portions = json_decode($current['portions'], true, 512, JSON_THROW_ON_ERROR);
            $amount = $portions[$index];
            $key = MineLedger::user($user);
            $accounts = MineLedger::lock([$key]);
            $claim = Db::table('ordinary_packet_claims')->insertGetId([
                'packet_id' => $id, 'user_id' => $user, 'nickname' => self::name($user), 'portion' => $index,
                'amount' => MineMoney::storageValue($amount),
            ]);
            $left = MineMoney::fromStorage($current['remaining']) - $amount;
            Db::table('ordinary_packets')->where('id', $id)->update([
                'claimed' => $index + 1, 'remaining' => MineMoney::storageValue($left),
                'status' => $index + 1 === (int)$current['shares'] ? 'filled' : 'open',
            ]);
            MineLedger::post($accounts[$key], $amount, 'ordinary_receive', "ordinary:claim:$claim", $id);
            return [];
        }));
        return self::detail($id, $user);
    }

    public static function refund(string $id): bool
    {
        return MinePackets::transaction(function () use ($id) {
            $packet = self::packet($id, true);
            $reason = 'publication';
            if ($packet['status'] === 'open') {
                $reason = $packet['group_id'] && self::dismissed($packet['group_id']) ? 'dismissed' : 'expiry';
                if ($reason === 'expiry' && $packet['expires_at'] > MinePackets::now()) return false;
            } elseif ($packet['status'] !== 'publish_failed') {
                return false;
            }
            $amount = MineMoney::fromStorage($packet['remaining']);
            $key = MineLedger::user($packet['sender_id']);
            $accounts = MineLedger::lock([$key]);
            Db::table('ordinary_packets')->where('id', $id)->update([
                'status' => $reason === 'publication' ? 'cancelled' : 'expired',
                'remaining' => '0.00', 'refunded' => MineMoney::storageValue($amount), 'refund_reason' => $reason,
                'refunded_at' => MinePackets::now(),
            ]);
            if ($amount > 0) {
                $kind = $reason === 'publication' ? 'ordinary_publish_refund' : 'ordinary_refund';
                MineLedger::post($accounts[$key], $amount, $kind, "ordinary:refund:$id", $id, null, $reason);
            }
            return true;
        });
    }

    public static function detail(string $id, string $user, bool $summary = false): array
    {
        $packet = self::packet($id);
        $sender = $user === $packet['sender_id'];
        if (!$sender) {
            if ($packet['group_id']) {
                MinePolicy::group($packet['group_id'], $user);
                self::assertGroupProject($user, $packet['group_id']);
            } elseif ($packet['recipient_id'] !== $user) {
                throw new \DomainException('红包不可查看');
            }
        }
        $claimed = (int)$packet['claimed'];
        $own = self::ownClaim($id, $user, $claimed);
        $status = self::displayStatus($packet);
        $visible = $sender || $own || in_array($status, ['filled', 'expired', 'refund_pending'], true);
        $claims = $visible && (!$summary || $sender || $status === 'filled') ? self::claims($id, false, $claimed) : [];
        $feedback = [];
        foreach ($claims as $claim) {
            if ($sender || $claim['user_id'] === $user || !$packet['group_id']) {
                $feedback[] = [
                    'id' => 'claim:' . $claim['id'],
                    'text' => $claim['user_id'] === $user ? '你领取了红包' : $claim['nickname'] . ' 领取了红包',
                ];
            }
        }
        if ($own && !$sender && !array_filter($feedback, fn ($row) => $row['id'] === 'claim:' . $own['id'])) {
            $feedback[] = ['id' => 'claim:' . $own['id'], 'text' => '你领取了红包'];
        }
        if ($sender && $packet['refunded_at']) {
            $feedback[] = ['id' => 'refund:' . $id, 'text' => '红包已退回 ' . $packet['refunded'] . ' USDT'];
        }
        $best = null;
        if ($status === 'filled' && $packet['kind'] === 'random' && $claims) {
            $best = $claims[0];
            foreach ($claims as $row) {
                if (MineMoney::fromStorage($row['amount']) > MineMoney::fromStorage($best['amount'])) $best = $row;
            }
        }
        return [
            'id' => $id, 'status' => $status, 'kind' => $packet['kind'], 'sender_name' => $packet['sender_name'],
            'greeting' => $packet['greeting'], 'is_sender' => $sender, 'shares' => (int)$packet['shares'],
            'claimed' => $claimed, 'amount' => ($sender || $own) ? (string)$packet['original'] : null,
            'my_amount' => $own ? (string)$own['amount'] : null, 'expires_at' => $packet['expires_at'],
            'can_open' => $status === 'open' && !$own && ($packet['group_id'] || !$sender),
            'claims' => $summary ? [] : $claims, 'best_claim_id' => $best['id'] ?? null, 'feedback' => $feedback,
            'currency' => 'USDT',
        ];
    }

    public static function claims(string $id, bool $admin = false, ?int $claimed = null): array
    {
        $query = Db::table('ordinary_packet_claims')->alias('c')->leftJoin('users u', 'u.user_id=c.user_id')
            ->where('c.packet_id', $id);
        if ($claimed !== null) $query->where('c.portion', '<', $claimed);
        return $query->order($admin ? ['c.created_at' => 'desc', 'c.id' => 'desc'] : ['c.id' => 'asc'])
            ->field('c.id,c.user_id,c.nickname,c.amount,c.created_at,u.avatar'
                . ($admin ? ',u.email' : ''))->select()->toArray();
    }

    public static function displayStatus(array $packet): string
    {
        if ($packet['status'] === 'open' && ($packet['expires_at'] <= MinePackets::now()
            || ($packet['group_id'] && self::dismissed($packet['group_id'])))) return 'refund_pending';
        return $packet['status'];
    }

    public static function packet(string $id, bool $lock = false): array
    {
        if (!preg_match('/^[a-f0-9]{32}$/D', $id)) throw new \DomainException('红包不存在');
        $packet = Db::table('ordinary_packets')->where('id', $id)->lock($lock)->find();
        if (!$packet) throw new \DomainException('红包不存在');
        return $packet;
    }

    public static function dismissed(string $group): bool
    {
        return (bool)Db::table('ordinary_packet_dismissed_groups')->where('group_id', $group)->find();
    }

    private static function ownClaim(string $id, string $user, ?int $claimed = null): ?array
    {
        $query = Db::table('ordinary_packet_claims')->where('packet_id', $id)->where('user_id', $user);
        if ($claimed !== null) $query->where('portion', '<', $claimed);
        return $query->find();
    }

    private static function name(string $user): string
    {
        return (string)(Db::table('users')->where('user_id', $user)->value('nickname') ?: $user);
    }

    private static function assertDirectPeer(string $user, string $peer): void
    {
        $peerUser = Db::table('users')->where('user_id', $peer)->where('status', 1)->find();
        if (!$peerUser) throw new \DomainException('接收方不可用');
        $sender = Db::table('users')->where('user_id', $user)->find();
        if ($sender && (int)($sender['project_id'] ?? 0) > 0 && (int)($peerUser['project_id'] ?? 0) > 0
            && !ProjectScope::sameProject($sender, $peerUser)) {
            throw new \DomainException('仅同项目用户可收发红包');
        }
        if (self::blocked($user, $peer)) throw new \DomainException('当前会话无法发送红包');
        if (!self::friends($user, $peer)) throw new \DomainException('仅好友之间可发红包');
        OpenImService::ensureFriends($user, $peer);
    }

    private static function assertGroupProject(string $user, string $group): void
    {
        $sender = Db::table('users')->where('user_id', $user)->find();
        $row = Db::table('groups')->where('group_id', $group)->find();
        if (!$sender || !$row) return;
        if ((int)($sender['project_id'] ?? 0) > 0 && (int)($row['project_id'] ?? 0) > 0
            && !ProjectScope::sameProject($sender, $row)) {
            throw new \DomainException('仅同项目用户可收发红包');
        }
    }

    private static function friends(string $left, string $right): bool
    {
        if ($left === '' || $right === '' || $left === $right) return false;
        return (bool)Db::table('user_friends')
            ->where('status', 1)
            ->where(function ($query) use ($left, $right) {
                $query->where(function ($inner) use ($left, $right) {
                    $inner->where('owner_im_user_id', $left)->where('friend_im_user_id', $right);
                })->whereOr(function ($inner) use ($left, $right) {
                    $inner->where('owner_im_user_id', $right)->where('friend_im_user_id', $left);
                });
            })
            ->find();
    }

    private static function blocked(string $left, string $right): bool
    {
        if ($left === '' || $right === '') return false;
        return (bool)Db::table('user_blacklist')
            ->where('status', 1)
            ->where(function ($query) use ($left, $right) {
                $query->where(function ($inner) use ($left, $right) {
                    $inner->where('owner_im_user_id', $left)->where('black_im_user_id', $right);
                })->whereOr(function ($inner) use ($left, $right) {
                    $inner->where('owner_im_user_id', $right)->where('black_im_user_id', $left);
                });
            })
            ->find();
    }
}
