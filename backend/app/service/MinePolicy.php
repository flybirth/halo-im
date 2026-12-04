<?php

namespace app\service;

use think\facade\Db;

final class MinePolicy
{
    public static function group(string $id, ?string $user = null): array
    {
        if ($id === '' || strlen($id) > 100) throw new \DomainException('群聊不可用');
        $group = OpenImService::getGroupInfo($id);
        if (!$group || ($group['groupID'] ?? '') !== $id || (int)($group['status'] ?? 0) === 2 || empty($group['ownerUserID'])) {
            throw new \DomainException('群聊不可用');
        }
        if ($user !== null && !OpenImService::getGroupMember($id, $user)) throw new \DomainException('仅当前群成员可操作');
        return $group;
    }

    public static function effective(string $id, array $group, string $user = ''): array
    {
        $owner = (string)$group['ownerUserID'];
        $creator = (string)($group['creatorUserID'] ?? '');
        if ($creator === '') $creator = (string)Db::table('mine_group_creators')->where('group_id', $id)->value('user_id');
        $defaults = Db::table('mine_settings')->where('id', 1)->find();
        $settings = Db::table('mine_group_settings')->where('group_id', $id)->find() ?: [];
        $ownerFee = Db::table('mine_owner_fees')->where('user_id', $owner)->find();
        $enabled = $settings['enabled'] ?? ($creator !== '' && Db::table('mine_creator_grants')->where('user_id', $creator)->find());
        $allow = (bool)($settings['allow_members'] ?? $defaults['allow_members']);
        $mode = $allow ? ($settings['member_mode'] ?? 'owner') : 'owner';
        $members = json_decode($settings['member_ids'] ?? '[]', true, 512, JSON_THROW_ON_ERROR);
        $fee = (int)($settings['fee'] ?? $ownerFee['fee'] ?? $defaults['fee']);
        $share = (int)($settings['share_rate'] ?? $defaults['share_rate']);
        return [
            'owner' => $owner, 'creator' => $creator, 'enabled' => (bool)$enabled,
            'allow_members' => $allow, 'mode' => $mode, 'member_ids' => $members,
            'can_send' => (bool)$enabled && ($user === $owner || $mode === 'all' || ($mode === 'selected' && in_array($user, $members, true))),
            'fee' => $fee, 'share_rate' => $share, 'fee_source' => isset($settings['fee']) ? 'group' : (isset($ownerFee['fee']) ? 'owner' : 'system'),
            'share_source' => isset($settings['share_rate']) ? 'group' : 'system',
        ];
    }

    public static function saveMode(string $id, string $user, string $mode, array $members): void
    {
        $group = self::group($id, $user);
        if ($group['ownerUserID'] !== $user) throw new \DomainException('仅当前群主可设置');
        if (!in_array($mode, ['owner', 'selected', 'all'], true)) throw new \DomainException('发包范围无效');
        if (count($members) > 1000) throw new \DomainException('指定成员数量超限');
        $members = $mode === 'selected' ? array_values(array_unique($members)) : [];
        if ($members) {
            $eligible = array_column(OpenImService::getGroupMembers($id), 'userID');
            if (array_diff($members, $eligible)) throw new \DomainException('名单中存在非群成员');
        }
        Db::transaction(function () use ($id, $group, $user, $mode, $members) {
            Db::table('mine_settings')->where('id', 1)->lock(true)->find();
            $effective = self::effective($id, $group, $user);
            if (!$effective['enabled'] || (!$effective['allow_members'] && $mode !== 'owner')) {
                throw new \DomainException('后台已限制该群的发包范围');
            }
            Db::execute('INSERT INTO mine_group_settings (group_id,member_mode,member_ids) VALUES (?,?,?) ' .
                'ON DUPLICATE KEY UPDATE member_mode=VALUES(member_mode), member_ids=VALUES(member_ids)',
                [$id, $mode, json_encode($members, JSON_THROW_ON_ERROR)]);
        });
    }

    public static function rule(array $row): array
    {
        $row['minimum'] = (string)$row['minimum'];
        $row['odds'] = MineMoney::format((int)$row['odds'], 4);
        $row['shares'] = (int)$row['shares'];
        $row['mines'] = (int)$row['mines'];
        $row['ttl_seconds'] = (int)$row['ttl_seconds'];
        $row['enabled'] = (bool)$row['enabled'];
        return $row;
    }
}
