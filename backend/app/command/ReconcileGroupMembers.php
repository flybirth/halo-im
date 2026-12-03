<?php

namespace app\command;

use app\service\OpenImService;
use think\console\Command;
use think\console\Input;
use think\console\Output;
use think\facade\Db;

class ReconcileGroupMembers extends Command
{
    protected function configure()
    {
        $this->setName('im:reconcile-group-members')
            ->setDescription('Backfill MySQL group members from authoritative OpenIM membership.');
    }

    protected function execute(Input $input, Output $output)
    {
        $inserted = 0;
        $updated = 0;
        $skipped = 0;
        $failed = 0;
        $groups = Db::table('groups')->where('status', 1)->order('id')->select();

        foreach ($groups as $group) {
            $groupId = (string)$group['group_id'];
            try {
                $remoteMembers = OpenImService::getGroupMembers($groupId);
                foreach ($remoteMembers as $member) {
                    $imUserId = (string)($member['userID'] ?? '');
                    if ($imUserId === '') {
                        $skipped++;
                        continue;
                    }
                    $user = Db::table('users')->where('user_id', $imUserId)->find();
                    if (!$user) {
                        $skipped++;
                        $output->writeln(sprintf('Skipped unknown OpenIM user %s in group %s', $imUserId, $groupId));
                        continue;
                    }
                    $roleLevel = (int)($member['roleLevel'] ?? 20);
                    $role = $roleLevel === 100 ? 1 : ($roleLevel === 60 ? 2 : 3);
                    $local = Db::table('group_members')
                        ->where('group_id', $groupId)
                        ->where('user_id', $user['id'])
                        ->find();
                    if ($local) {
                        if ((int)$local['role'] !== $role) {
                            Db::table('group_members')->where('id', $local['id'])->update(['role' => $role]);
                            $updated++;
                        }
                        continue;
                    }
                    Db::table('group_members')->insert([
                        'group_id' => $groupId,
                        'user_id' => $user['id'],
                        'role' => $role,
                        'join_time' => date('Y-m-d H:i:s'),
                    ]);
                    $inserted++;
                }
                $count = Db::table('group_members')->where('group_id', $groupId)->count();
                Db::table('groups')->where('group_id', $groupId)->update(['member_count' => $count]);
            } catch (\Throwable $error) {
                $failed++;
                $output->writeln(sprintf('Failed group %s: %s', $groupId, $error->getMessage()));
            }
        }

        $output->writeln(sprintf(
            'Group member reconciliation complete. inserted=%d updated=%d skipped=%d failed=%d',
            $inserted,
            $updated,
            $skipped,
            $failed
        ));
        return $failed === 0 ? 0 : 1;
    }
}
