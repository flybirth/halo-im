<?php

namespace app\command;

use app\service\DiscoverNewsSyncService;
use think\console\Command;
use think\console\Input;
use think\console\Output;
use think\facade\Log;
use think\facade\Db;

class SyncDiscoverNews extends Command
{
    protected function configure()
    {
        $this->setName('discover:sync-news')
            ->setDescription('Fetch and store the latest blockchain news feeds.');
    }

    protected function execute(Input $input, Output $output)
    {
        $runId = null;
        try {
            $runId = Db::table('discover_news_sync_runs')->insertGetId([
                'trigger_type' => 'schedule', 'status' => 'running',
                'started_at' => date('Y-m-d H:i:s'),
            ]);
            $stats = (new DiscoverNewsSyncService())->sync(null, true);
            if ($stats['locked']) {
                Db::table('discover_news_sync_runs')->where('id', $runId)->update([
                    'status' => 'skipped', 'finished_at' => date('Y-m-d H:i:s'),
                    'error_summary' => 'Another worker holds the synchronization lock',
                ]);
                $output->writeln('Discover news sync skipped: another worker holds the lock.');
                return 0;
            }
            if (!empty($stats['no_due_sources'])) {
                Db::table('discover_news_sync_runs')->where('id', $runId)->update([
                    'status' => 'skipped', 'finished_at' => date('Y-m-d H:i:s'),
                    'error_summary' => 'No source is due for synchronization',
                ]);
                $output->writeln('Discover news sync skipped: no source is due.');
                return 0;
            }

            Db::table('discover_news_sync_runs')->where('id', $runId)->update([
                'status' => 'success', 'sources_ok' => $stats['sources_ok'],
                'sources_failed' => $stats['sources_failed'], 'inserted_count' => $stats['inserted'],
                'updated_count' => $stats['updated'], 'finished_at' => date('Y-m-d H:i:s'),
            ]);

            $output->writeln(sprintf(
                'Discover news sync complete. sources_ok=%d sources_failed=%d inserted=%d updated=%d',
                $stats['sources_ok'],
                $stats['sources_failed'],
                $stats['inserted'],
                $stats['updated']
            ));
            return $stats['sources_ok'] === 0 ? 1 : 0;
        } catch (\Throwable $error) {
            if ($runId) {
                try {
                    Db::table('discover_news_sync_runs')->where('id', $runId)->update([
                        'status' => 'failed', 'error_summary' => mb_substr($error->getMessage(), 0, 1000),
                        'finished_at' => date('Y-m-d H:i:s'),
                    ]);
                } catch (\Throwable $ignored) {}
            }
            Log::error('Discover news sync failed', ['reason' => $error->getMessage()]);
            $output->writeln('<error>Discover news sync failed: ' . $error->getMessage() . '</error>');
            return 1;
        }
    }
}
