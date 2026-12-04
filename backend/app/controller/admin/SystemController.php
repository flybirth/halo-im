<?php

namespace app\controller\admin;

use app\attribute\RequirePermission;
use app\config\Permission;
use app\service\AdminSystemService;
use app\service\ProjectScope;
use think\Request;
use think\facade\Log;

class SystemController
{
    #[RequirePermission(Permission::DASHBOARD_VIEW)]
    public function dashboardStats(Request $request)
    {
        try {
            $stats = AdminSystemService::getDashboardStats(ProjectScope::fromAdmin($request));
            return json(['code' => 0, 'msg' => 'Success', 'data' => $stats]);
        } catch (\Exception $e) {
            Log::error('Dashboard stats error: ' . $e->getMessage());
            return json(['code' => 500, 'msg' => $e->getMessage()]);
        }
    }

    #[RequirePermission(Permission::DASHBOARD_VIEW)]
    public function dashboardCharts(Request $request)
    {
        try {
            $charts = AdminSystemService::getDashboardCharts(ProjectScope::fromAdmin($request));
            return json(['code' => 0, 'msg' => 'Success', 'data' => $charts]);
        } catch (\Exception $e) {
            Log::error('Dashboard charts error: ' . $e->getMessage());
            return json(['code' => 500, 'msg' => $e->getMessage()]);
        }
    }

    #[RequirePermission(Permission::SYSTEM_CONFIG)]
    public function configList(Request $request)
    {
        try {
            $configs = AdminSystemService::getConfigList();
            return json(['code' => 0, 'msg' => 'Success', 'data' => $configs]);
        } catch (\Exception $e) {
            Log::error('Config list error: ' . $e->getMessage());
            return json(['code' => 500, 'msg' => $e->getMessage()]);
        }
    }

    #[RequirePermission(Permission::SYSTEM_CONFIG_EDIT)]
    public function configUpdate(Request $request)
    {
        try {
            $key = $request->post('key');
            $value = $request->post('value');
            if (!$key) {
                return json(['code' => 1001, 'msg' => '缺少配置键']);
            }
            AdminSystemService::updateConfig($key, $value);
            return json(['code' => 0, 'msg' => '配置更新成功']);
        } catch (\Exception $e) {
            Log::error('Config update error: ' . $e->getMessage());
            return json(['code' => 500, 'msg' => $e->getMessage()]);
        }
    }

    #[RequirePermission(Permission::SYSTEM_LOGS)]
    public function logs(Request $request)
    {
        try {
            $filters = [
                'admin_id' => $request->get('admin_id'),
                'module' => $request->get('module'),
                'success' => $request->get('success', ''),
                'keyword' => $request->get('keyword', ''),
                'start_date' => $request->get('start_date'),
                'end_date' => $request->get('end_date'),
            ];
            $page = $request->get('page', 1);
            $pageSize = $request->get('page_size', 20);

            $logs = AdminSystemService::getLogs($filters, $page, $pageSize);
            return json(['code' => 0, 'msg' => 'Success', 'data' => $logs]);
        } catch (\Exception $e) {
            Log::error('System logs error: ' . $e->getMessage());
            return json(['code' => 500, 'msg' => $e->getMessage()]);
        }
    }

    #[RequirePermission(Permission::SYSTEM_LOGS)]
    public function loginLogs(Request $request)
    {
        try {
            return json(['code' => 0, 'msg' => 'Success', 'data' => AdminSystemService::getLoginLogs([
                'username' => $request->get('username', ''), 'ip' => $request->get('ip', ''),
                'success' => $request->get('success', ''), 'start_date' => $request->get('start_date', ''),
                'end_date' => $request->get('end_date', ''),
            ], (int)$request->get('page', 1), (int)$request->get('page_size', 20))]);
        } catch (\Throwable $e) { return json(['code' => 500, 'msg' => $e->getMessage()]); }
    }

    #[RequirePermission(Permission::OPERATIONS_VIEW)]
    public function health(Request $request)
    {
        return json(['code' => 0, 'msg' => 'Success', 'data' => AdminSystemService::health()]);
    }
}
