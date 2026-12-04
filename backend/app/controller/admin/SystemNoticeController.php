<?php

namespace app\controller\admin;

use app\attribute\RequirePermission;
use app\config\Permission;
use app\service\ProjectScope;
use app\service\SystemNoticeService;
use think\Request;

class SystemNoticeController
{
    #[RequirePermission(Permission::SYSTEM_NOTICES)]
    public function list(Request $request)
    {
        try {
            return json(['code' => 0, 'msg' => 'Success', 'data' => SystemNoticeService::adminList(
                ProjectScope::fromAdmin($request),
                (int)$request->get('page', 1),
                (int)$request->get('page_size', 20)
            )]);
        } catch (\Throwable $e) {
            return json(['code' => 500, 'msg' => $e->getMessage()]);
        }
    }

    #[RequirePermission(Permission::SYSTEM_NOTICES_SEND)]
    public function create(Request $request)
    {
        try {
            $row = SystemNoticeService::publish(
                (int)$request->admin_id,
                ProjectScope::fromAdmin($request),
                (string)$request->post('title', ''),
                (string)$request->post('body', ''),
                (string)$request->post('audience', ''),
                (int)$request->post('project_id', 0)
            );
            return json(['code' => 0, 'msg' => '已发送', 'data' => $row]);
        } catch (\InvalidArgumentException $e) {
            return json(['code' => 1001, 'msg' => $e->getMessage()]);
        } catch (\Throwable $e) {
            return json(['code' => 500, 'msg' => $e->getMessage()]);
        }
    }

    #[RequirePermission(Permission::SYSTEM_NOTICES_SEND)]
    public function archive(Request $request)
    {
        try {
            SystemNoticeService::archive((int)$request->post('id', 0), ProjectScope::fromAdmin($request));
            return json(['code' => 0, 'msg' => '已撤回']);
        } catch (\InvalidArgumentException $e) {
            return json(['code' => 1001, 'msg' => $e->getMessage()]);
        } catch (\Throwable $e) {
            return json(['code' => 500, 'msg' => $e->getMessage()]);
        }
    }
}
