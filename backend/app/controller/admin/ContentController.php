<?php

namespace app\controller\admin;

use app\attribute\RequirePermission;
use app\config\Permission;
use app\service\AdminContentService;
use think\facade\Db;
use think\facade\Log;
use think\Request;

class ContentController
{
    #[RequirePermission(Permission::CONTENT_MESSAGE_VIEW)]
    public function messages(Request $request)
    {
        return $this->listResponse(function () use ($request) {
            return AdminContentService::messages($this->filters($request, [
                'session_type', 'content_type', 'status',
            ]), (int)$request->get('page', 1), (int)$request->get('page_size', 20));
        }, 'message list');
    }

    #[RequirePermission(Permission::CONTENT_CALL_VIEW)]
    public function calls(Request $request)
    {
        return $this->listResponse(function () use ($request) {
            return AdminContentService::calls($this->filters($request, [
                'call_type', 'status', 'end_reason',
            ]), (int)$request->get('page', 1), (int)$request->get('page_size', 20));
        }, 'call list');
    }

    #[RequirePermission(Permission::CONTENT_SENSITIVE_VIEW)]
    public function sensitiveWords(Request $request)
    {
        return $this->listResponse(function () use ($request) {
            return AdminContentService::sensitiveWords($this->filters($request, ['status']),
                (int)$request->get('page', 1), (int)$request->get('page_size', 20));
        }, 'sensitive word list');
    }

    #[RequirePermission(Permission::CONTENT_SENSITIVE_EDIT)]
    public function createSensitiveWord(Request $request)
    {
        return $this->saveSensitiveWord($request, null);
    }

    #[RequirePermission(Permission::CONTENT_SENSITIVE_EDIT)]
    public function updateSensitiveWord(Request $request)
    {
        $id = (int)$request->post('id', 0);
        if ($id < 1) {
            return json(['code' => 1001, 'msg' => '缺少敏感词ID']);
        }
        return $this->saveSensitiveWord($request, $id);
    }

    #[RequirePermission(Permission::CONTENT_SENSITIVE_EDIT)]
    public function deleteSensitiveWord(Request $request)
    {
        try {
            $id = (int)$request->post('id', 0);
            if ($id < 1) {
                return json(['code' => 1001, 'msg' => '缺少敏感词ID']);
            }
            Db::table('sensitive_words')->where('id', $id)->delete();
            return json(['code' => 0, 'msg' => '删除成功']);
        } catch (\Throwable $e) {
            Log::error('Admin sensitive word delete error: ' . $e->getMessage());
            return json(['code' => 500, 'msg' => $e->getMessage()]);
        }
    }

    #[RequirePermission(Permission::CONTENT_REPORT_VIEW)]
    public function reports(Request $request)
    {
        return $this->listResponse(function () use ($request) {
            return AdminContentService::reports($this->filters($request, ['target_type', 'status']),
                (int)$request->get('page', 1), (int)$request->get('page_size', 20));
        }, 'report list');
    }

    #[RequirePermission(Permission::CONTENT_REPORT_EDIT)]
    public function handleReport(Request $request)
    {
        try {
            $id = (int)$request->post('id', 0);
            $status = (int)$request->post('status', -1);
            if ($id < 1 || !in_array($status, [0, 1, 2, 3], true)) {
                return json(['code' => 1001, 'msg' => '参数不正确']);
            }
            AdminContentService::handleReport($id, $status, trim((string)$request->post('admin_reply')), (int)$request->admin_id);
            return json(['code' => 0, 'msg' => '处理成功']);
        } catch (\Throwable $e) {
            Log::error('Admin report handle error: ' . $e->getMessage());
            return json(['code' => 500, 'msg' => $e->getMessage()]);
        }
    }

    #[RequirePermission(Permission::CONTENT_REPORT_VIEW)]
    public function feedback(Request $request)
    {
        return $this->listResponse(function () use ($request) {
            return AdminContentService::feedback($this->filters($request, ['status']),
                (int)$request->get('page', 1), (int)$request->get('page_size', 20));
        }, 'feedback list');
    }

    #[RequirePermission(Permission::CONTENT_REPORT_EDIT)]
    public function handleFeedback(Request $request)
    {
        try {
            $id = (int)$request->post('id', 0);
            $status = (int)$request->post('status', -1);
            if ($id < 1 || !in_array($status, [0, 1, 2], true)) {
                return json(['code' => 1001, 'msg' => '参数不正确']);
            }
            AdminContentService::handleFeedback($id, $status, trim((string)$request->post('admin_reply')));
            return json(['code' => 0, 'msg' => '处理成功']);
        } catch (\Throwable $e) {
            Log::error('Admin feedback handle error: ' . $e->getMessage());
            return json(['code' => 500, 'msg' => $e->getMessage()]);
        }
    }

    private function saveSensitiveWord(Request $request, ?int $id)
    {
        try {
            $savedId = AdminContentService::saveSensitiveWord($request->post(), $id, (int)$request->admin_id);
            return json(['code' => 0, 'msg' => '保存成功', 'data' => ['id' => $savedId]]);
        } catch (\Throwable $e) {
            Log::error('Admin sensitive word save error: ' . $e->getMessage());
            return json(['code' => 500, 'msg' => $e->getMessage()]);
        }
    }

    private function filters(Request $request, array $extra): array
    {
        $filters = [
            'keyword' => $request->get('keyword', ''),
            'start_date' => $request->get('start_date', ''),
            'end_date' => $request->get('end_date', ''),
        ];
        foreach ($extra as $key) {
            $filters[$key] = $request->get($key, '');
        }
        return $filters;
    }

    private function listResponse(callable $callback, string $name)
    {
        try {
            return json(['code' => 0, 'msg' => 'Success', 'data' => $callback()]);
        } catch (\Throwable $e) {
            Log::error('Admin content ' . $name . ' error: ' . $e->getMessage());
            return json(['code' => 500, 'msg' => $e->getMessage()]);
        }
    }
}
