<?php

namespace app\command;

use app\service\MinePackets;
use app\service\MinePublication;
use app\service\OrdinaryPackets;
use app\service\OrdinaryPublication;
use think\console\Command;
use think\console\Input;
use think\console\input\Argument;
use think\console\Output;
use think\facade\Db;

final class ReconcileMinePackets extends Command
{
    protected function configure()
    {
        $this->setName('mines:reconcile')->setDescription('Reconcile mine packet publication and refund expired packets')
            ->addArgument('task', Argument::OPTIONAL, 'all, refunds or publication', 'all');
    }

    protected function execute(Input $input, Output $output)
    {
        $task = $input->getArgument('task');
        if (!in_array($task, ['all', 'refunds', 'publication'], true)) {
            $output->writeln('Unknown reconciliation task');
            return 1;
        }
        $failed = $task !== 'publication' ? $this->refunds($output) : 0;
        if ($task !== 'refunds') $failed += $this->publication($output);
        if ($task !== 'publication') $failed += $this->ordinaryRefunds($output);
        if ($task !== 'refunds') $failed += $this->ordinaryPublication($output);
        return $failed ? 1 : 0;
    }

    private function ordinaryRefunds(Output $output): int
    {
        $expired = Db::table('ordinary_packets')->where('status', 'open')->where('expires_at', '<=', MinePackets::now())
            ->order('expires_at')->limit(100)->column('id');
        $dismissed = Db::table('ordinary_packets')->alias('p')
            ->join('ordinary_packet_dismissed_groups g', 'g.group_id=p.group_id')
            ->where('p.status', 'open')->limit(100)->column('p.id');
        $unpublished = Db::table('ordinary_packets')->where('status', 'publish_failed')->limit(100)->column('id');
        return $this->processOrdinary(array_unique(array_merge($expired, $dismissed, $unpublished)),
            OrdinaryPackets::refund(...), $output);
    }

    private function ordinaryPublication(Output $output): int
    {
        $ids = Db::table('ordinary_packets')->whereIn('status', ['publishing', 'publish_unknown'])
            ->where(function ($query) {
                $query->whereNull('last_checked_at')->whereOr('last_checked_at', '<', gmdate('Y-m-d H:i:s', time() - 30));
            })->order('last_checked_at')->order('created_at')->limit(20)->column('id');
        return $this->processOrdinary($ids, OrdinaryPublication::reconcile(...), $output);
    }

    private function processOrdinary(array $ids, callable $work, Output $output): int
    {
        $failed = 0;
        foreach ($ids as $id) {
            try {
                $work($id);
            } catch (\Throwable $error) {
                $output->writeln('Ordinary packet reconciliation failed for ' . $id . ' (' . get_class($error) . ')');
                ++$failed;
            }
        }
        return $failed;
    }

    private function refunds(Output $output): int
    {
        $failed = 0;
        $expired = Db::table('mine_packets')->where('status', 'open')->where('expires_at', '<=', MinePackets::now())
            ->order('expires_at')->limit(100)->column('id');
        foreach ($expired as $id) {
            try {
                MinePackets::refund($id);
            } catch (\Throwable $error) {
                $output->writeln('Refund failed for ' . $id . ' (' . get_class($error) . ')');
                $failed++;
            }
        }
        return $failed;
    }

    private function publication(Output $output): int
    {
        $failed = 0;
        $pending = Db::table('mine_packets')->where(function ($query) {
            $query->where('status', 'publishing')->whereOr(function ($failed) {
                $failed->where('status', 'publish_failed')
                    ->where('created_at', '>', gmdate('Y-m-d H:i:s', time() - MinePublication::RETRY_SECONDS));
            });
        })->order('created_at')->limit(20)->column('id');
        foreach ($pending as $id) {
            try {
                MinePublication::reconcile($id);
            } catch (\Throwable $error) {
                $output->writeln('Publication check failed for ' . $id . ' (' . get_class($error) . ')');
                $failed++;
            }
        }
        return $failed;
    }
}
