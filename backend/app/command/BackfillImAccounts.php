<?php

namespace app\command;

use app\model\User;
use app\service\OpenImService;
use app\service\UserAccountService;
use think\console\Command;
use think\console\Input;
use think\console\Output;

class BackfillImAccounts extends Command
{
    protected function configure()
    {
        $this->setName('im:backfill-accounts')
            ->setDescription('Backfill account identities and privacy defaults.');
    }

    protected function execute(Input $input, Output $output)
    {
        $success = 0;
        $failed = 0;
        $customers = [
            'service01' => '客服一',
            'service02' => '客服二',
        ];

        $users = User::order('id')->select();
        foreach ($users as $user) {
            try {
                if (!OpenImService::userExists($user->user_id)) {
                    OpenImService::registerUser(
                        $user->user_id,
                        $user->nickname ?: $user->username,
                        $user->avatar ?: ''
                    );
                }
                if (isset($customers[$user->username])) {
                    if ($user->nickname !== $customers[$user->username]) {
                        $user->nickname = $customers[$user->username];
                        $user->save();
                    }
                    OpenImService::updateUserInfo($user->user_id, ['nickname' => $user->nickname]);
                }
                UserAccountService::ensureIdentity($user);
                $success++;
            } catch (\Throwable $e) {
                $failed++;
                $output->writeln(sprintf('Failed user %s: %s', $user->user_id, $e->getMessage()));
            }
        }

        $output->writeln(sprintf('Backfill complete. success=%d failed=%d', $success, $failed));
        return $failed === 0 ? 0 : 1;
    }

}
