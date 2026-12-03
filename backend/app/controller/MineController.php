<?php

namespace app\controller;

use app\service\MineLedger;
use app\service\MinePackets;
use app\service\MinePolicy;
use think\facade\Db;
use think\facade\Log;
use think\Request;

final class MineController
{
    public function options(Request $request)
    {
        return $this->respond(function () use ($request) {
            $groupId = (string)$request->get('group_id', '');
            $user = (string)$request->userId;
            $group = MinePolicy::group($groupId, $user);
            $policy = MinePolicy::effective($groupId, $group, $user);
            $rules = Db::table('mine_rules')->where('enabled', 1)->order('id')->select()->toArray();
            $data = [
                'can_send' => $policy['can_send'], 'is_owner' => $policy['owner'] === $user,
                'enabled' => $policy['enabled'], 'allow_members' => $policy['allow_members'], 'mode' => $policy['mode'],
                'rules' => array_map(MinePolicy::rule(...), $rules),
                'balance' => (string)(Db::table('mine_accounts')->where('owner_key', MineLedger::user($user))->value('balance') ?? '0.00'),
            ];
            if ($data['is_owner']) $data['member_ids'] = $policy['member_ids'];
            return $data;
        });
    }

    public function members(Request $request)
    {
        return $this->respond(function () use ($request) {
            $groupId = (string)$request->get('group_id', '');
            $group = MinePolicy::group($groupId, (string)$request->userId);
            if ($group['ownerUserID'] !== $request->userId) throw new \DomainException('仅当前群主可查看成员名单');
            return array_map(static fn ($member) => ['id' => $member['userID'], 'name' => $member['nickname'] ?? $member['userID']],
                \app\service\OpenImService::getGroupMembers($groupId));
        });
    }

    public function saveMode(Request $request)
    {
        return $this->respond(function () use ($request) {
            $group = (string)$request->post('group_id', '');
            $members = $request->post('member_ids', []);
            if (!is_array($members) || !array_is_list($members) || count($members) > 1000
                || array_filter($members, static fn ($id) => !is_string($id) || $id === '' || strlen($id) > 100)) {
                throw new \DomainException('成员名单无效');
            }
            MinePolicy::saveMode($group, (string)$request->userId, (string)$request->post('mode', ''), $members);
            return null;
        });
    }

    public function send(Request $request)
    {
        return $this->respond(fn () => MinePackets::create((string)$request->post('group_id', ''), (string)$request->userId, $request->post()));
    }

    public function claim(Request $request)
    {
        return $this->respond(fn () => MinePackets::claim((string)$request->post('packet_id', ''), (string)$request->userId));
    }

    public function detail(Request $request)
    {
        return $this->respond(fn () => MinePackets::detail((string)$request->get('packet_id', ''), (string)$request->userId));
    }

    public function history(Request $request)
    {
        return $this->respond(function () use ($request) {
            $data = MineLedger::history(MineLedger::user((string)$request->userId), (int)$request->get('page', 1),
                (string)$request->get('kind', ''), (string)$request->get('direction', ''), (string)$request->get('from', ''), (string)$request->get('to', ''));
            foreach ($data['rows'] as &$row) unset($row['actor_id'], $row['account_id']);
            return $data;
        });
    }

    private function respond(callable $action)
    {
        try {
            return json(['code' => 0, 'data' => $action()]);
        } catch (\DomainException|\InvalidArgumentException|\OverflowException $error) {
            return json(['code' => $error->getCode() === 429 ? 429 : 1001, 'msg' => $error->getMessage()]);
        } catch (\Throwable $error) {
            Log::error('Mine request failed', ['exception' => get_class($error), 'code' => $error->getCode()]);
            return json(['code' => 500, 'msg' => '红包服务暂不可用']);
        }
    }
}
