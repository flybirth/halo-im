<?php

namespace app\command;

use app\service\OpenImService;
use app\service\OpenImWebhookService;
use think\console\Command;
use think\console\Input;
use think\console\Output;

final class ImportImGroups extends Command
{
    protected function configure()
    {
        $this->setName('im:import-groups')->setDescription('Import OpenIM groups missing from the local group directory');
    }

    protected function execute(Input $input, Output $output)
    {
        $limit = 100;
        $imported = 0;
        for ($page = 1; ; $page++) {
            $result = OpenImService::listGroupsForAdmin($page, $limit);
            $groups = $result['groups'] ?? [];
            foreach ($groups as $row) {
                $group = $row['groupInfo'] ?? [];
                $group['ownerUserID'] = $row['groupOwnerUserID'] ?? $group['ownerUserID'] ?? '';
                if (OpenImWebhookService::importMissingGroup($group)) $imported++;
            }
            if (!$groups || $page * $limit >= (int)($result['total'] ?? 0)) break;
        }
        $output->writeln('Imported groups: ' . $imported);
        return 0;
    }
}
