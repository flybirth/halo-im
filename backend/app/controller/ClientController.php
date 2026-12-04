<?php

namespace app\controller;

use app\service\ClientReleaseService;
use app\service\I18nService;
use think\Request;

class ClientController
{
    public function version(Request $request)
    {
        try {
            return I18nService::ok($request, ClientReleaseService::latest(
                strtolower(trim((string)$request->get('platform', ''))),
                max(0, (int)$request->get('build_number', 0)),
                trim((string)$request->get('version_name', ''))
            ));
        } catch (\Throwable $e) { return I18nService::fail($request, 1001, $e->getMessage()); }
    }
}
