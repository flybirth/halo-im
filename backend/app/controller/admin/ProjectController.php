<?php

namespace app\controller\admin;

use app\service\ProjectService;
use think\Request;

class ProjectController
{
    public function list(Request $request)
    {
        try {
            $scope = $request->admin_project_id;
            if ((int)$request->admin_role !== 1) {
                $scope = (int)($request->admin_project_id ?? 0);
            } else {
                $scope = null;
            }
            return json(['code' => 0, 'msg' => 'Success', 'data' => ProjectService::list($scope)]);
        } catch (\Throwable $e) {
            return json(['code' => 500, 'msg' => $e->getMessage()]);
        }
    }

    public function create(Request $request)
    {
        if ((int)$request->admin_role !== 1) {
            return json(['code' => 403, 'msg' => '只有超级管理员可以创建项目'], 403);
        }
        try {
            return json(['code' => 0, 'msg' => '创建成功', 'data' => ProjectService::create($request->post())]);
        } catch (\InvalidArgumentException $e) {
            return json(['code' => 1001, 'msg' => $e->getMessage()]);
        } catch (\Throwable $e) {
            return json(['code' => 500, 'msg' => $e->getMessage()]);
        }
    }

    public function update(Request $request)
    {
        if ((int)$request->admin_role !== 1) {
            return json(['code' => 403, 'msg' => '只有超级管理员可以修改项目'], 403);
        }
        try {
            $id = (int)$request->post('id', 0);
            if ($id < 1) {
                return json(['code' => 1001, 'msg' => '缺少项目 ID']);
            }
            return json(['code' => 0, 'msg' => '更新成功', 'data' => ProjectService::update($id, $request->post())]);
        } catch (\InvalidArgumentException $e) {
            return json(['code' => 1001, 'msg' => $e->getMessage()]);
        } catch (\Throwable $e) {
            return json(['code' => 500, 'msg' => $e->getMessage()]);
        }
    }
}
