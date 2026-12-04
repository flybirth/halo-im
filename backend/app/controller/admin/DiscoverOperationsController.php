<?php

namespace app\controller\admin;

use app\attribute\RequirePermission;
use app\config\Permission;
use app\service\AdminDiscoverService;
use think\Request;

class DiscoverOperationsController
{
    #[RequirePermission(Permission::DISCOVER_VIEW)]
    public function settings(Request $request) { return json(['code' => 0, 'msg' => 'Success', 'data' => AdminDiscoverService::settings()]); }

    #[RequirePermission(Permission::DISCOVER_MANAGE)]
    public function saveSettings(Request $request)
    {
        try { return json(['code' => 0, 'msg' => '保存成功', 'data' => AdminDiscoverService::saveSettings($request->post())]); }
        catch (\Throwable $e) { return json(['code' => 500, 'msg' => $e->getMessage()]); }
    }

    #[RequirePermission(Permission::DISCOVER_VIEW)]
    public function sources(Request $request) { return json(['code' => 0, 'msg' => 'Success', 'data' => AdminDiscoverService::sources()]); }

    #[RequirePermission(Permission::DISCOVER_SOURCE_MANAGE)]
    public function createSource(Request $request) { return $this->saveSource($request, null); }

    #[RequirePermission(Permission::DISCOVER_SOURCE_MANAGE)]
    public function updateSource(Request $request) { return $this->saveSource($request, (int)$request->post('id', 0)); }

    #[RequirePermission(Permission::DISCOVER_SOURCE_MANAGE)]
    public function testSource(Request $request)
    {
        try { return json(['code' => 0, 'msg' => '测试成功', 'data' => AdminDiscoverService::testSource((int)$request->post('id', 0))]); }
        catch (\Throwable $e) { return json(['code' => 500, 'msg' => $e->getMessage()]); }
    }

    #[RequirePermission(Permission::DISCOVER_SYNC)]
    public function sync(Request $request)
    {
        try { return json(['code' => 0, 'msg' => '采集完成', 'data' => AdminDiscoverService::sync($request->post('source_id') ? (int)$request->post('source_id') : null, (int)$request->admin_id)]); }
        catch (\Throwable $e) { return json(['code' => 500, 'msg' => $e->getMessage()]); }
    }

    #[RequirePermission(Permission::DISCOVER_VIEW)]
    public function news(Request $request)
    {
        try { return json(['code' => 0, 'msg' => 'Success', 'data' => AdminDiscoverService::news([
            'keyword' => $request->get('keyword', ''), 'source' => $request->get('source', ''), 'status' => $request->get('status', ''),
        ], (int)$request->get('page', 1), (int)$request->get('page_size', 20))]); }
        catch (\Throwable $e) { return json(['code' => 500, 'msg' => $e->getMessage()]); }
    }

    #[RequirePermission(Permission::DISCOVER_MANAGE)]
    public function newsStatus(Request $request)
    {
        try { AdminDiscoverService::setNewsStatus((int)$request->post('id', 0), $request->post()); return json(['code' => 0, 'msg' => '资讯状态已更新']); }
        catch (\Throwable $e) { return json(['code' => 500, 'msg' => $e->getMessage()]); }
    }

    #[RequirePermission(Permission::DISCOVER_VIEW)]
    public function runs(Request $request)
    {
        return json(['code' => 0, 'msg' => 'Success', 'data' => AdminDiscoverService::runs((int)$request->get('page', 1), (int)$request->get('page_size', 20))]);
    }

    private function saveSource(Request $request, ?int $id)
    {
        try { return json(['code' => 0, 'msg' => '保存成功', 'data' => ['id' => AdminDiscoverService::saveSource($request->post(), $id, (int)$request->admin_id)]]); }
        catch (\Throwable $e) { return json(['code' => 500, 'msg' => $e->getMessage()]); }
    }
}
