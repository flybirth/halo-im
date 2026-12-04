<?php

namespace app\controller\admin;

use app\attribute\RequirePermission;
use app\service\MineLedger;
use app\service\MineMoney;
use app\service\MinePackets;
use app\service\MinePolicy;
use app\service\MinePublication;
use app\service\OrdinaryPackets;
use app\service\OrdinaryPublication;
use app\service\ProjectScope;
use think\facade\Db;
use think\facade\Log;
use think\Request;

final class MineController
{
    #[RequirePermission('mines:view')]
    public function index(Request $request)
    {
        return $this->respond(function () use ($request) {
            $type = (string)$request->get('type', 'rules');
            $ordinaryStatus = "CASE WHEN p.status='open' AND (p.expires_at<=UTC_TIMESTAMP(6) OR d.group_id IS NOT NULL) "
                . "THEN 'refund_pending' ELSE p.status END";
            $query = match ($type) {
                'rules' => Db::table('mine_rules'),
                'groups' => Db::table('groups')->alias('g')->leftJoin('users u', 'u.id=g.owner_id')
                    ->leftJoin('mine_group_settings s', 's.group_id=g.group_id')
                    ->field('g.group_id,g.name,g.member_count,g.status,g.created_at,u.user_id AS owner_user_id,u.nickname AS owner_nickname,u.username AS owner_username,u.email AS owner_email,s.enabled,s.allow_members,s.member_mode,s.fee,s.share_rate'),
                'creators' => Db::table('users')->alias('u')->leftJoin('mine_creator_grants c', 'c.user_id=u.user_id')
                    ->field('u.user_id,u.username,u.nickname,u.email,u.status,u.created_at,IF(c.user_id IS NULL,0,1) AS enabled'),
                'fees' => Db::table('users')->alias('u')->leftJoin('mine_owner_fees f', 'f.user_id=u.user_id')
                    ->field('u.user_id,u.username,u.nickname,u.email,u.status,u.created_at,f.fee'),
                'owners' => Db::table('users')->alias('u')->leftJoin('mine_creator_grants c', 'c.user_id=u.user_id')
                    ->leftJoin('mine_owner_fees f', 'f.user_id=u.user_id')
                    ->field('u.user_id,u.username,u.nickname,u.email,u.status,u.created_at,IF(c.user_id IS NULL,0,1) AS enabled,f.fee'),
                'packets' => Db::table('mine_packets')->alias('p')->leftJoin('groups g', 'g.group_id=p.group_id')
                    ->leftJoin('users u', 'u.user_id=p.sender_id')
                    ->field('p.*,g.name AS group_name,u.username AS sender_username,u.email AS sender_email'),
                'ordinary' => Db::table('ordinary_packets')->alias('p')->leftJoin('groups g', 'g.group_id=p.group_id')
                    ->leftJoin('users u', 'u.user_id=p.sender_id')->leftJoin('users r', 'r.user_id=p.recipient_id')
                    ->leftJoin('ordinary_packet_dismissed_groups d', 'd.group_id=p.group_id')
                    ->field('p.id,p.group_id,p.sender_id,p.sender_name,p.kind,p.original,p.claimed,p.shares,p.created_at,p.refunded,p.refund_reason,g.name AS group_name,u.username AS sender_username,u.email AS sender_email,r.nickname AS recipient_name,r.email AS recipient_email')
                    ->fieldRaw("$ordinaryStatus AS status"),
                'ledger' => Db::table('mine_ledger')->alias('l')->leftJoin('mine_accounts a', 'a.id=l.account_id')
                    ->leftJoin('users u', "a.owner_key=CONCAT('user:',u.user_id)")
                    ->leftJoin('admins op', 'op.id=l.actor_id')
                    ->leftJoin('mine_packets p', 'p.id=l.packet_id')->leftJoin('ordinary_packets o', 'o.id=l.packet_id')
                    ->leftJoin('groups g', 'g.group_id=COALESCE(p.group_id,o.group_id)')
                    ->field('l.*,a.owner_key,u.user_id,u.nickname,u.username,u.email,a.balance AS current_balance,g.name AS group_name,COALESCE(p.group_id,o.group_id) AS group_id,op.username AS actor_name'),
                'accounts' => Db::table('users')->alias('u')->leftJoin('mine_accounts a', "a.owner_key=CONCAT('user:',u.user_id)")
                    ->field('u.id,u.user_id,u.username,u.nickname,u.email,u.status,u.created_at,a.balance'),
                default => null,
            };
            if ($type === 'defaults') return Db::table('mine_settings')->where('id', 1)->find();
            if (!$query) throw new \DomainException('查询类型无效');
            $scope = ProjectScope::fromAdmin($request);
            if (in_array($type, ['accounts', 'creators', 'fees', 'owners', 'packets', 'ordinary', 'ledger'], true)) {
                ProjectScope::restrict($query, $scope, 'u.project_id');
            } elseif ($type === 'groups') {
                ProjectScope::restrict($query, $scope, 'g.project_id');
            }
            foreach (match ($type) {
                'rules' => ['rule_id' => 'id', 'shares' => 'shares', 'mines' => 'mines', 'enabled' => 'enabled'],
                'accounts', 'creators', 'fees', 'owners' => ['user_id' => 'u.user_id', 'status' => 'u.status'],
                'groups' => ['group_id' => 'g.group_id', 'owner_user_id' => 'u.user_id', 'status' => 'g.status', 'member_mode' => 's.member_mode'],
                'packets' => ['packet_id' => 'p.id', 'group_id' => 'p.group_id', 'user_id' => 'p.sender_id', 'status' => 'p.status'],
                'ordinary' => ['packet_id' => 'p.id', 'group_id' => 'p.group_id', 'user_id' => 'p.sender_id', 'kind' => 'p.kind'],
                'ledger' => ['packet_id' => 'l.packet_id', 'account' => 'a.owner_key', 'settlement_id' => 'l.settlement_id', 'kind' => 'l.kind', 'user_id' => 'u.user_id'],
                default => [],
            } as $input => $field) {
                $value = trim((string)$request->get($input, ''));
                if ($value !== '') $query->where($field, $value);
            }
            foreach (match ($type) {
                'groups' => ['name' => 'g.name', 'owner_username' => 'u.username', 'owner_nickname' => 'u.nickname', 'owner_email' => 'u.email'],
                'accounts', 'creators', 'fees', 'owners' => ['username' => 'u.username', 'nickname' => 'u.nickname', 'email' => 'u.email'],
                'packets', 'ordinary' => ['nickname' => 'p.sender_name', 'group_name' => 'g.name', 'username' => 'u.username', 'email' => 'u.email'],
                'ledger' => ['reason' => 'l.reason', 'group_name' => 'g.name', 'nickname' => 'u.nickname', 'username' => 'u.username', 'email' => 'u.email'],
                default => [],
            } as $input => $field) {
                $value = trim((string)$request->get($input, ''));
                if ($value !== '') $query->whereLike($field, '%' . $value . '%');
            }
            $config = (string)$request->get('configured', '');
            $configField = match ($type) {
                'fees', 'owners' => 'f.user_id', 'creators' => 'c.user_id', 'accounts' => 'a.id', default => null,
            };
            if ($configField && in_array($config, ['0', '1'], true)) {
                if ($config === '1') $query->whereNotNull($configField);
                else $query->whereNull($configField);
            }
            $override = (string)$request->get('enabled', '');
            if ($type === 'owners' && in_array($override, ['0', '1'], true)) {
                if ($override === '1') $query->whereNotNull('c.user_id');
                else $query->whereNull('c.user_id');
            }
            if ($type === 'groups') {
                if ($override === 'inherit') $query->whereNull('s.enabled');
                elseif (in_array($override, ['0', '1'], true)) $query->where('s.enabled', $override);
            }
            $field = match ($type) {
                'ledger' => 'l.created_at', 'packets', 'ordinary' => 'p.created_at', 'groups' => 'g.created_at',
                'accounts', 'creators', 'fees', 'owners' => 'u.created_at', default => null,
            };
            if ($field) {
                foreach (['from' => '>=', 'to' => '<='] as $parameter => $operator) {
                    $value = trim((string)$request->get($parameter, ''));
                    if (preg_match('/^\d{4}-\d{2}-\d{2}$/D', $value)) $value .= $parameter === 'from' ? ' 00:00:00' : ' 23:59:59.999999';
                    if ($value !== '') $query->where($field, $operator, $value);
                }
            }
            $unsafeAmount = static fn ($value) => !preg_match('/^\d+(?:\.\d{1,2})?$/D', $value);
            $amountField = match ($type) {
                'accounts' => 'COALESCE(a.balance,0)', 'packets', 'ordinary' => 'p.original', default => null,
            };
            if ($amountField) {
                foreach (['amount_min' => '>=', 'amount_max' => '<='] as $parameter => $operator) {
                    $value = trim((string)$request->get($parameter, ''));
                    if ($value === '') continue;
                    if ($unsafeAmount($value)) throw new \DomainException('请输入有效金额');
                    $query->whereRaw("$amountField $operator CAST(? AS DECIMAL(19,2))", [MineMoney::format(MineMoney::parse($value))]);
                }
            }
            $direction = (string)$request->get('direction', '');
            $status = (string)$request->get('status', '');
            if ($type === 'ordinary' && $status !== '') $query->whereRaw("($ordinaryStatus) = ?", [$status]);
            if ($type === 'ledger' && in_array($direction, ['income', 'expense'], true)) {
                $query->where('l.delta', $direction === 'income' ? '>' : '<', 0);
            }
            $tieBreaker = match ($type) {
                'accounts', 'creators', 'fees', 'owners' => 'u.id', 'ledger' => 'l.id', 'groups' => 'g.id',
                'packets', 'ordinary' => 'p.id', default => 'id',
            };
            $total = (int)(clone $query)->count();
            $page = max(1, (int)$request->get('page', 1));
            $order = $field ? [$field => 'desc', $tieBreaker => 'desc'] : [$tieBreaker => 'desc'];
            $rows = $page > intdiv($total > 0 ? $total - 1 : 0, 30) + 1 ? []
                : $query->order($order)->page($page, 30)->select()->toArray();
            return ['total' => $total, 'rows' => array_map(match ($type) {
                'rules' => MinePolicy::rule(...),
                'packets' => self::packetSummary(...),
                'ledger' => static function ($row) {
                    $row['current_balance'] = (string)($row['current_balance'] ?? '0.00');
                    return MineLedger::publicRow($row);
                },
                'accounts' => static function ($row) { $row['balance'] = (string)($row['balance'] ?? '0.00'); return $row; },
                default => static fn ($row) => $row,
            }, $rows)];
        });
    }

    #[RequirePermission('mines:view')]
    public function detail(Request $request)
    {
        return $this->respond(function () use ($request) {
            $id = (string)$request->get('packet_id', '');
            if ($request->get('type') === 'ordinary') {
                $packet = OrdinaryPackets::packet($id);
                $packet['status'] = OrdinaryPackets::displayStatus($packet);
                unset($packet['portions'], $packet['request_hash'], $packet['request_id']);
                $packet['group_name'] = $packet['group_id'] ? Db::table('groups')->where('group_id', $packet['group_id'])->value('name') : null;
                $packet['sender'] = self::person($packet['sender_id']);
                $packet['recipient'] = self::person($packet['recipient_id']);
                $packet['sender_email'] = $packet['sender']['email'] ?? null;
                return ['packet' => $packet, 'claims' => OrdinaryPackets::claims($id, true, (int)$packet['claimed'])];
            }
            $packet = self::packetSummary(MinePackets::packet($id), true);
            $packet['group_name'] = Db::table('groups')->where('group_id', $packet['group_id'])->value('name');
            $packet['sender'] = self::person($packet['sender_id']);
            $packet['owner'] = self::person($packet['owner_id']);
            $claims = Db::table('mine_claims')->alias('c')->leftJoin('users u', 'u.user_id=c.user_id')
                ->field('c.*,u.username,u.email')->where('c.packet_id', $id)
                ->order(['c.created_at' => 'desc', 'c.id' => 'desc'])->select()->toArray();
            foreach ($claims as &$claim) {
                foreach (['amount', 'payout', 'fee', 'share'] as $key) $claim[$key] = (string)$claim[$key];
            }
            return ['packet' => $packet, 'claims' => $claims];
        });
    }

    #[RequirePermission('mines:view')]
    public function group(Request $request)
    {
        return $this->respond(function () use ($request) {
            $id = (string)$request->get('group_id', '');
            $group = MinePolicy::group($id);
            $effective = MinePolicy::effective($id, $group);
            return ['settings' => Db::table('mine_group_settings')->where('group_id', $id)->find(),
                'effective' => $effective, 'name' => $group['groupName'] ?? $id,
                'creator' => self::person($effective['creator']), 'owner' => self::person($effective['owner'])];
        });
    }

    #[RequirePermission('mines:manage')]
    public function save(Request $request)
    {
        return $this->respond(function () use ($request) {
            $input = $request->post();
            $type = (string)($input['type'] ?? '');
            $id = (string)($input['id'] ?? '');
            $group = $type === 'groups' ? MinePolicy::group($id) : null;
            if (in_array($type, ['creators', 'fees', 'owners'], true) && !Db::table('users')->where('user_id', $id)->find()) {
                throw new \DomainException('用户不存在，请填用户 ID');
            }
            return MinePackets::transaction(function () use ($type, $id, $input, $group, $request) {
                Db::table('mine_settings')->where('id', 1)->lock(true)->find();
                if ($type === 'owners') return $this->saveOwner($id, $input, (int)$request->admin_id);
                [$table, $key] = match ($type) {
                    'rules' => ['mine_rules', 'id'], 'defaults' => ['mine_settings', 'id'],
                    'groups' => ['mine_group_settings', 'group_id'], 'creators' => ['mine_creator_grants', 'user_id'],
                    'fees' => ['mine_owner_fees', 'user_id'], default => throw new \DomainException('配置类型无效'),
                };
                $target = $type === 'defaults' ? '1' : $id;
                $before = $target === '' ? null : Db::table($table)->where($key, $target)->find();
                $data = $this->configuration($type, $input);
                if ($data === null) {
                    Db::table($table)->where($key, $target)->delete();
                } elseif ($before) {
                    Db::table($table)->where($key, $target)->update($data);
                } elseif ($type === 'rules' && $target === '') {
                    $target = (string)Db::table($table)->insertGetId($data);
                } else {
                    if ($target === '' || $type === 'rules') throw new \DomainException('配置记录不存在');
                    Db::table($table)->insert([$key => $target] + $data);
                }
                if ($type === 'defaults' && !$data['allow_members']) {
                    Db::table('mine_group_settings')->whereNull('allow_members')->update(['member_mode' => 'owner']);
                }
                if ($group) {
                    $effective = MinePolicy::effective($id, $group);
                    if ($effective['fee'] + $effective['share_rate'] > 10000) throw new \DomainException('生效手续费和分成合计超过 100%');
                    if (!$effective['allow_members']) Db::table($table)->where($key, $target)->update(['member_mode' => 'owner']);
                }
                $after = Db::table($table)->where($key, $target)->find();
                $this->audit((int)$request->admin_id, $type, $target, $before, $after);
                return $after;
            });
        });
    }

    private function configuration(string $type, array $input): ?array
    {
        if ($type === 'rules') {
            $shares = filter_var($input['shares'] ?? null, FILTER_VALIDATE_INT, ['options' => ['min_range' => 1, 'max_range' => 1000]]);
            $mines = filter_var($input['mines'] ?? null, FILTER_VALIDATE_INT, ['options' => ['min_range' => 1, 'max_range' => 10]]);
            $ttl = filter_var($input['ttl_seconds'] ?? 300, FILTER_VALIDATE_INT, ['options' => ['min_range' => 1, 'max_range' => 86400]]);
            $odds = MineMoney::parse($input['odds'] ?? '', 4);
            $min = MineMoney::parse($input['minimum'] ?? '');
            if (!$shares || !$mines || !$ttl || $odds < 1 || $odds > 10000000 || $min < $shares + 9) {
                throw new \DomainException('份数、雷数、赔率、有效期或最低金额不符合规则');
            }
            return ['shares' => $shares, 'mines' => $mines, 'odds' => $odds, 'minimum' => MineMoney::storageValue($min),
                'ttl_seconds' => $ttl, 'enabled' => $this->flag($input['enabled'] ?? false)];
        }
        if ($type === 'creators') return $this->flag($input['enabled'] ?? false) ? [] : null;
        if ($type === 'fees') return $this->empty($input['fee'] ?? null) ? null : ['fee' => $this->percentage($input['fee'])];
        $fee = $input['fee'] ?? null;
        $share = $input['share_rate'] ?? null;
        if ($type === 'defaults') {
            $fee = $this->percentage($fee);
            $share = $this->percentage($share);
            if ($fee + $share > 10000) throw new \DomainException('手续费和分成合计不能超过 100%');
            return ['fee' => $fee, 'share_rate' => $share, 'allow_members' => $this->flag($input['allow_members'] ?? false)];
        }
        return [
            'enabled' => $this->empty($input['enabled'] ?? null) ? null : $this->flag($input['enabled']),
            'allow_members' => $this->empty($input['allow_members'] ?? null) ? null : $this->flag($input['allow_members']),
            'fee' => $this->empty($fee) ? null : $this->percentage($fee),
            'share_rate' => $this->empty($share) ? null : $this->percentage($share),
        ];
    }

    private function saveOwner(string $id, array $input, int $admin): array
    {
        if (!array_key_exists('enabled', $input) || !array_key_exists('fee', $input)) {
            throw new \DomainException('请提交建群授权和手续费设置');
        }
        $result = [];
        foreach (['creators' => 'mine_creator_grants', 'fees' => 'mine_owner_fees'] as $type => $table) {
            $before = Db::table($table)->where('user_id', $id)->find();
            $data = $this->configuration($type, $input);
            $after = $data === null ? null : ['user_id' => $id] + $data;
            if ($after === null) {
                if ($before) Db::table($table)->where('user_id', $id)->delete();
            } elseif (!$before) {
                Db::table($table)->insert($after);
            } elseif ($type === 'fees') {
                Db::table($table)->where('user_id', $id)->update($data);
            }
            $this->audit($admin, $type, $id, $before, $after);
            $result[$type] = $after;
        }
        return $result;
    }

    private function empty(mixed $value): bool { return $value === null || $value === ''; }

    private function flag(mixed $value): int
    {
        if (!in_array($value, [true, false, 0, 1, '0', '1'], true)) throw new \DomainException('开关参数无效');
        return (int)$value;
    }

    private function percentage(mixed $value): int
    {
        $integer = MineMoney::parse($value);
        if ($integer > 10000) throw new \DomainException('比例不能超过 100%');
        return $integer;
    }

    #[RequirePermission('mines:adjust')]
    public function adjust(Request $request)
    {
        return $this->respond(function () use ($request) {
            $user = trim((string)$request->post('user_id', ''));
            $key = trim((string)$request->post('request_id', ''));
            $reason = trim((string)$request->post('reason', ''));
            $direction = (string)$request->post('direction', '');
            $amount = MineMoney::parse($request->post('amount', ''));
            $row = Db::table('users')->where('user_id', $user)->find();
            if (!$amount || !in_array($direction, ['credit', 'debit'], true) || $reason === '' || mb_strlen($reason) > 250 ||
                !preg_match('/^[A-Za-z0-9_-]{16,48}$/D', $key) || !$row) {
                throw new \DomainException('调账参数无效');
            }
            try {
                ProjectScope::assertUserVisible($row, ProjectScope::fromAdmin($request));
            } catch (\Throwable) {
                throw new \DomainException('调账参数无效');
            }
            return MineLedger::adjust($user, $direction === 'debit' ? -$amount : $amount, (int)$request->admin_id, $reason,
                $key, (int)$request->post('reverses_id', 0) ?: null);
        });
    }

    #[RequirePermission('mines:recover')]
    public function recover(Request $request)
    {
        return $this->respond(function () use ($request) {
            $id = (string)$request->post('packet_id', '');
            if ($request->post('type') === 'ordinary') {
                $old = OrdinaryPackets::packet($id);
                $action = (string)$request->post('action', '');
                match ($action) {
                    'check' => OrdinaryPublication::reconcile($id, false),
                    'refund' => OrdinaryPackets::refund($id),
                    default => throw new \DomainException('操作无效'),
                };
                $after = OrdinaryPackets::packet($id);
                $this->audit((int)$request->admin_id, 'ordinary_' . $action, $id,
                    ['status' => $old['status']], ['status' => $after['status']]);
                return ['status' => $after['status']];
            }
            $old = MinePackets::packet($id);
            $mode = (string)$request->post('action', '');
            if ($mode === 'retry' || $mode === 'check') MinePublication::reconcile($id, $mode === 'retry', $mode === 'retry');
            elseif ($mode === 'cancel') {
                if (!MinePackets::refund($id, true)) throw new \DomainException('尚未确认未发布，不能撤销');
            } else throw new \DomainException('操作无效');
            $after = MinePackets::packet($id);
            $this->audit((int)$request->admin_id, 'publication_' . $mode, $id, ['status' => $old['status']], ['status' => $after['status']]);
            return self::packetSummary($after);
        });
    }

    private function audit(int $admin, string $type, string $target, ?array $before, ?array $after): void
    {
        Db::table('mine_config_audit')->insert([
            'admin_id' => $admin, 'operation' => $type, 'target' => $target,
            'before_value' => $before === null ? null : json_encode($before, JSON_THROW_ON_ERROR),
            'after_value' => $after === null ? null : json_encode($after, JSON_THROW_ON_ERROR),
        ]);
    }

    private static function packetSummary(array $packet, bool $details = false): array
    {
        foreach (['original', 'deduction', 'distributed', 'remaining', 'payout', 'refunded'] as $field) {
            $packet[$field] = (string)$packet[$field];
        }
        foreach (['mines', 'rule_snapshot', 'portions'] as $field) $packet[$field] = json_decode($packet[$field], true);
        $packet['portions'] = array_map(MineMoney::format(...), $packet['portions']);
        if (!$details) unset($packet['portions']);
        unset($packet['request_id'], $packet['request_hash']);
        return $packet;
    }

    private static function person(?string $id): ?array
    {
        if ($id === null || $id === '') return null;
        return Db::table('users')->field('user_id,nickname,username,email')->where('user_id', $id)->find();
    }

    private function respond(callable $action)
    {
        try {
            return json(['code' => 0, 'data' => $action()]);
        } catch (\DomainException|\InvalidArgumentException|\OverflowException $error) {
            return json(['code' => 1001, 'msg' => $error->getMessage()]);
        } catch (\Throwable $error) {
            Log::error('Mine admin request failed', ['exception' => get_class($error), 'code' => $error->getCode()]);
            return json(['code' => 500, 'msg' => '红包管理服务暂不可用']);
        }
    }
}
