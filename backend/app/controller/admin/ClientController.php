<?php

namespace app\controller\admin;

use app\attribute\RequirePermission;
use app\config\Permission;
use app\service\ClientReleaseService;
use think\Request;

class ClientController
{
    #[RequirePermission(Permission::CLIENT_VIEW)]
    public function policy(Request $request)
    {
        try { return json(['code' => 0, 'msg' => 'Success', 'data' => ClientReleaseService::policy()]); }
        catch (\Throwable $e) { return json(['code' => 500, 'msg' => $e->getMessage()]); }
    }

    #[RequirePermission(Permission::CLIENT_PUBLISH)]
    public function savePolicy(Request $request)
    {
        try { return json(['code' => 0, 'msg' => '更新策略已保存', 'data' => ClientReleaseService::savePolicy($request->post())]); }
        catch (\Throwable $e) { return json(['code' => 500, 'msg' => $e->getMessage()]); }
    }

    #[RequirePermission(Permission::CLIENT_VIEW)]
    public function releases(Request $request)
    {
        try { return json(['code' => 0, 'msg' => 'Success', 'data' => ClientReleaseService::list([
            'platform' => $request->get('platform', ''), 'status' => $request->get('status', ''),
        ], (int)$request->get('page', 1), (int)$request->get('page_size', 20))]); }
        catch (\Throwable $e) { return json(['code' => 500, 'msg' => $e->getMessage()]); }
    }

    #[RequirePermission(Permission::CLIENT_PUBLISH)]
    public function create(Request $request) { return $this->save($request, null); }

    #[RequirePermission(Permission::CLIENT_PUBLISH)]
    public function update(Request $request) { return $this->save($request, (int)$request->post('id', 0)); }

    #[RequirePermission(Permission::CLIENT_PUBLISH)]
    public function publish(Request $request)
    {
        try { ClientReleaseService::publish((int)$request->post('id', 0), (int)$request->admin_id); return json(['code' => 0, 'msg' => '版本已发布']); }
        catch (\Throwable $e) { return json(['code' => 500, 'msg' => $e->getMessage()]); }
    }

    #[RequirePermission(Permission::CLIENT_PUBLISH)]
    public function offline(Request $request)
    {
        try { ClientReleaseService::offline((int)$request->post('id', 0)); return json(['code' => 0, 'msg' => '版本已下架']); }
        catch (\Throwable $e) { return json(['code' => 500, 'msg' => $e->getMessage()]); }
    }

    private function save(Request $request, ?int $id)
    {
        try { return json(['code' => 0, 'msg' => '保存成功', 'data' => ['id' => ClientReleaseService::save($request->post(), $id)]]); }
        catch (\Throwable $e) { return json(['code' => 500, 'msg' => $e->getMessage()]); }
    }
}
