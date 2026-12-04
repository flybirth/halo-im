<?php

namespace app\controller;

use app\service\MediaStorageService;
use app\service\ClientReleaseService;
use think\facade\Log;
use think\Request;

class DownloadController
{
    public function android(Request $request)
    {
        try {
            $release = ClientReleaseService::latestPublished('android');
            if ($release && !empty($release['download_url'])) {
                $target = (string)$release['download_url'];
            } elseif ($release && !empty($release['object_key'])) {
                $target = MediaStorageService::presignedAndroidReleaseUrl((string)$release['object_key']);
            } else {
                // Keep the legacy fixed object as a migration fallback until
                // the first Android release is published in the console.
                $target = MediaStorageService::presignedAndroidDownloadUrl();
            }
            return redirect($target, 302)
                ->header([
                    'Cache-Control' => 'no-store',
                    'Referrer-Policy' => 'no-referrer',
                ]);
        } catch (\Throwable $e) {
            Log::error('Android release download redirect failed: ' . get_class($e));
            return response('', 503)->header([
                'Cache-Control' => 'no-store',
                'X-Content-Type-Options' => 'nosniff',
            ]);
        }
    }
}
