<?php

namespace app\command;

use app\service\LiveExpiryService;
use app\service\TencentLiveService;
use think\console\Command;
use think\console\Input;
use think\console\Output;

class ExpireLives extends Command
{
    protected function configure()
    {
        $this->setName('live:expire')->setDescription('Reclaim heartbeat-expired broadcasts after cloud confirms inactivity.');
    }

    protected function execute(Input $input, Output $output)
    {
        $stage = 'provider_readiness';
        try {
            $provider = new TencentLiveService();
            $readiness = $provider->streamStateReadiness();
            $stage = 'reconcile_streams';
            $counts = (new LiveExpiryService($provider))->run();
            $stage = 'report_result';
            $ok = !empty($readiness['configured']) && $counts['failed'] === 0 && $counts['unknown'] === 0;
            $output->writeln(json_encode(['job' => 'live:expire', 'status' => $ok ? 'PASS' : 'PARTIAL',
                'cloud_configured' => (bool)$readiness['configured'], 'cloud_reason' => $readiness['reason'] ?? '', 'counts' => $counts]));
            return $ok ? 0 : 1;
        } catch (\Throwable $error) {
            // Earlier rows may already have committed before a later storage
            // failure. Do not falsely promise that all records were retained.
            // Emit a failure marker for the worker log, never SQL/secret-bearing messages.
            $output->writeln(json_encode(['job' => 'live:expire', 'status' => 'FAILED',
                'result_complete' => false, 'results_may_be_partial' => true,
                'failure_stage' => $stage, 'error_class' => get_class($error)]));
            return 1;
        }
    }
}
