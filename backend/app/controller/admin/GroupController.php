<?php

namespace app\controller\admin;

use app\attribute\RequirePermission;
use app\config\Permission;
use app\service\AdminGroupService;
use app\service\ProjectScope;
use think\Request;
use think\facade\Log;

class GroupController
{
    #[RequirePermission(Permission::GROUP_VIEW)]
    public function list(Request $request)
    {
        try {
            $filters = [
                'keyword' => $request->get('keyword'),
                'status' => $request->get('status'),
            ];
            $page = $request->get('page', 1);
            $pageSize = $request->get('page_size', 20);

            $list = AdminGroupService::getList($filters, $page, $pageSize, ProjectScope::fromAdmin($request));
            return json(['code' => 0, 'msg' => 'Success', 'data' => $list]);
        } catch (\Exception $e) {
            Log::error('Admin group list error: ' . $e->getMessage());
            return json(['code' => 500, 'msg' => $e->getMessage()]);
        }
    }

    #[RequirePermission(Permission::GROUP_VIEW)]
    public function detail(Request $request)
    {
        try {
            $groupId = $request->get('group_id');
            if (!$groupId) {
                return json(['code' => 1001, 'msg' => '缺少group_id']);
            }
            $detail = AdminGroupService::getDetail($groupId, ProjectScope::fromAdmin($request));
            return json(['code' => 0, 'msg' => 'Success', 'data' => $detail]);
        } catch (\Exception $e) {
            Log::error('Admin group detail error: ' . $e->getMessage());
            return json(['code' => 500, 'msg' => $e->getMessage()]);
        }
    }

    #[RequirePermission(Permission::GROUP_VIEW)]
    public function members(Request $request)
    {
        try {
            $groupId = $request->get('group_id');
            if (!$groupId) {
                return json(['code' => 1001, 'msg' => '缺少group_id']);
            }
            $page = $request->get('page', 1);
            $pageSize = $request->get('page_size', 20);

            $members = AdminGroupService::getMembers($groupId, $page, $pageSize, ProjectScope::fromAdmin($request));
            return json(['code' => 0, 'msg' => 'Success', 'data' => $members]);
        } catch (\Exception $e) {
            Log::error('Admin group members error: ' . $e->getMessage());
            return json(['code' => 500, 'msg' => $e->getMessage()]);
        }
    }

    #[RequirePermission(Permission::GROUP_REMOVE_MEMBER)]
    public function removeMember(Request $request)
    {
        try {
            $groupId = $request->post('group_id');
            $userId = $request->post('user_id');
            if (!$groupId || !$userId) {
                return json(['code' => 1001, 'msg' => '参数不完整']);
            }
            $reason = trim((string)$request->post('reason', ''));
            if ($reason === '') return json(['code' => 1001, 'msg' => '请填写移除原因']);
            AdminGroupService::removeMember($groupId, $userId, $reason, (int)$request->admin_id, ProjectScope::fromAdmin($request));
            return json(['code' => 0, 'msg' => '移除成功']);
        } catch (\Exception $e) {
            Log::error('Admin group removeMember error: ' . $e->getMessage());
            return json(['code' => 500, 'msg' => $e->getMessage()]);
        }
    }

    #[RequirePermission(Permission::GROUP_DISSOLVE)]
    public function dissolve(Request $request)
    {
        try {
            $groupId = $request->post('group_id');
            if (!$groupId) {
                return json(['code' => 1001, 'msg' => '缺少group_id']);
            }
            $reason = trim((string)$request->post('reason', ''));
            if ($reason === '') return json(['code' => 1001, 'msg' => '请填写解散原因']);
            AdminGroupService::dissolve($groupId, $reason, (int)$request->admin_id, ProjectScope::fromAdmin($request));
            return json(['code' => 0, 'msg' => '解散成功']);
        } catch (\Exception $e) {
            Log::error('Admin group dissolve error: ' . $e->getMessage());
            return json(['code' => 500, 'msg' => $e->getMessage()]);
        }
    }

    #[RequirePermission(Permission::GROUP_MUTE_MEMBER)]
    public function muteMember(Request $request)
    {
        return $this->changeMemberMute($request, true);
    }

    #[RequirePermission(Permission::GROUP_MUTE_MEMBER)]
    public function unmuteMember(Request $request)
    {
        return $this->changeMemberMute($request, false);
    }

    #[RequirePermission(Permission::GROUP_MUTE_ALL)]
    public function muteAll(Request $request)
    {
        return $this->changeAllMute($request, true);
    }

    #[RequirePermission(Permission::GROUP_MUTE_ALL)]
    public function unmuteAll(Request $request)
    {
        return $this->changeAllMute($request, false);
    }

    private function changeMemberMute(Request $request, bool $muted)
    {
        try {
            $groupId = trim((string)$request->post('group_id', ''));
            $userId = (int)$request->post('user_id', 0);
            $reason = trim((string)$request->post('reason', ''));
            $seconds = (int)$request->post('duration_seconds', 86400);
            if ($groupId === '' || $userId < 1 || $reason === '') return json(['code' => 1001, 'msg' => '群、成员和原因必填']);
            AdminGroupService::muteMember($groupId, $userId, $seconds, $muted, $reason, (int)$request->admin_id, ProjectScope::fromAdmin($request));
            return json(['code' => 0, 'msg' => $muted ? '成员已禁言' : '成员已解禁']);
        } catch (\Throwable $e) { return json(['code' => 500, 'msg' => $e->getMessage()]); }
    }

    private function changeAllMute(Request $request, bool $muted)
    {
        try {
            $groupId = trim((string)$request->post('group_id', ''));
            $reason = trim((string)$request->post('reason', ''));
            if ($groupId === '' || $reason === '') return json(['code' => 1001, 'msg' => '群和原因必填']);
            AdminGroupService::muteAll($groupId, $muted, $reason, (int)$request->admin_id, ProjectScope::fromAdmin($request));
            return json(['code' => 0, 'msg' => $muted ? '已开启全员禁言' : '已解除全员禁言']);
        } catch (\Throwable $e) { return json(['code' => 500, 'msg' => $e->getMessage()]); }
    }

    #[RequirePermission(Permission::GROUP_VIEW)]
    public function stats(Request $request)
    {
        try {
            $stats = AdminGroupService::getStats(ProjectScope::fromAdmin($request));
            return json(['code' => 0, 'msg' => 'Success', 'data' => $stats]);
        } catch (\Exception $e) {
            Log::error('Admin group stats error: ' . $e->getMessage());
            return json(['code' => 500, 'msg' => $e->getMessage()]);
        }
    }
}
