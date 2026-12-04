<?php

namespace app\controller;

use app\service\GroupService;
use app\service\I18nService;
use app\service\MediaStorageService;
use think\Request;
use think\facade\Log;

class GroupController
{
    public function create(Request $request)
    {
        try {
            $ownerId = $request->uid;
            $name = $request->post('name');
            $avatar = $request->post('avatar');
            $memberIds = $request->post('member_ids', []); // 可选，初始成员ID列表

            if (!$name) {
                return I18nService::fail($request, 1001, 'group.missing_group_name');
            }

            $result = GroupService::create($ownerId, $name, $avatar, $memberIds);
            return I18nService::ok($request, $result, 'group.created');
        } catch (\Exception $e) {
            Log::error('Create group error: ' . $e->getMessage());
            return I18nService::fail($request, 500, $e->getMessage());
        }
    }

    public function detail(Request $request)
    {
        try {
            $groupId = $request->get('group_id');
            if (!$groupId) {
                return I18nService::fail($request, 1001, 'group.missing_group_id');
            }

            $group = GroupService::getDetail($groupId, $request->uid);
            return I18nService::ok($request, $group);
        } catch (\Exception $e) {
            $message = $e->getMessage();
            if ($message === 'Group not found') {
                return I18nService::fail($request, 404, 'group.not_found');
            }
            if ($message === '你不是该群成员') {
                return I18nService::fail($request, 403, 'group.not_member');
            }
            Log::error('Get group detail error: ' . $message);
            return I18nService::fail($request, 500, $message);
        }
    }

    public function inviteCode(Request $request)
    {
        try {
            $groupId = $request->get('group_id');
            if (!$groupId) {
                return I18nService::fail($request, 1001, 'group.missing_group_id');
            }

            $code = GroupService::getInviteCode($groupId, $request->uid);
            return I18nService::ok($request, [
                'group_id' => $groupId,
                'invite_code' => $code,
            ]);
        } catch (\Exception $e) {
            Log::error('Get group invite code error: ' . $e->getMessage());
            return I18nService::fail($request, 500, $e->getMessage());
        }
    }

    public function resolveInviteCode(Request $request)
    {
        try {
            $inviteCode = $request->post('invite_code');
            if (!$inviteCode) {
                return I18nService::fail($request, 1001, 'group.invalid_invite_code');
            }

            $group = GroupService::resolveInviteCode($inviteCode);
            return I18nService::ok($request, $group);
        } catch (\Exception $e) {
            Log::error('Resolve group invite code error: ' . $e->getMessage());
            return I18nService::fail($request, 500, $e->getMessage());
        }
    }

    public function members(Request $request)
    {
        try {
            $groupId = $request->get('group_id');
            $page = $request->get('page', 1);
            $pageSize = $request->get('page_size', 20);

            if (!$groupId) {
                return I18nService::fail($request, 1001, 'group.missing_group_id');
            }

            $members = GroupService::getMembers($groupId, $request->uid, $page, $pageSize);
            return I18nService::ok($request, $members);
        } catch (\Exception $e) {
            Log::error('Get members error: ' . $e->getMessage());
            return I18nService::fail($request, 500, $e->getMessage());
        }
    }

    public function addMember(Request $request)
    {
        try {
            $groupId = $request->post('group_id');
            $userId = $request->post('user_id');

            if (!$groupId || !$userId) {
                return I18nService::fail($request, 1001, 'common.missing_params');
            }

            GroupService::addMember($groupId, $userId, $request->uid);
            return I18nService::ok($request, null, 'group.member_added');
        } catch (\Exception $e) {
            Log::error('Add member error: ' . $e->getMessage());
            return I18nService::fail($request, 500, $e->getMessage());
        }
    }

    public function removeMember(Request $request)
    {
        try {
            $groupId = $request->post('group_id');
            $userId = $request->post('user_id');

            if (!$groupId || !$userId) {
                return I18nService::fail($request, 1001, 'common.missing_params');
            }

            GroupService::removeMember($groupId, $userId, $request->uid);
            return I18nService::ok($request, null, 'group.member_removed');
        } catch (\Exception $e) {
            Log::error('Remove member error: ' . $e->getMessage());
            return I18nService::fail($request, 500, $e->getMessage());
        }
    }

    public function reconcileApprovedMember(Request $request)
    {
        try {
            $groupId = $request->post('group_id');
            $userId = $request->post('user_id');
            if (!$groupId || !$userId) {
                return I18nService::fail($request, 1001, 'common.missing_params');
            }
            $result = GroupService::reconcileApprovedMember($groupId, $userId, $request->uid);
            return I18nService::ok($request, $result);
        } catch (\Throwable $e) {
            Log::error('Reconcile approved group member error: ' . $e->getMessage());
            return I18nService::fail($request, 500, $e->getMessage());
        }
    }

    public function setAnnouncement(Request $request)
    {
        try {
            $groupId = $request->post('group_id');
            $announcement = $request->post('announcement');

            if (!$groupId) {
                return I18nService::fail($request, 1001, 'group.missing_group_id');
            }

            GroupService::setAnnouncement($groupId, $announcement, $request->uid);
            return I18nService::ok($request, null, 'group.announcement_updated');
        } catch (\Exception $e) {
            Log::error('Set announcement error: ' . $e->getMessage());
            return I18nService::fail($request, 500, $e->getMessage());
        }
    }

    public function updateName(Request $request)
    {
        try {
            $groupId = $request->post('group_id');
            $name = $request->post('name');

            if (!$groupId || !$name) {
                return I18nService::fail($request, 1001, 'common.missing_params');
            }

            GroupService::updateName($groupId, $name, $request->uid);
            return I18nService::ok($request, null, 'group.name_updated');
        } catch (\Exception $e) {
            Log::error('Update name error: ' . $e->getMessage());
            return I18nService::fail($request, 500, $e->getMessage());
        }
    }

    public function uploadAvatar(Request $request)
    {
        $storedAsset = null;
        try {
            $groupId = trim((string)$request->post('group_id'));
            $file = $request->file('file');
            if ($groupId === '' || !$file) {
                return I18nService::fail($request, 1001, '请选择群头像文件');
            }
            $storedAsset = MediaStorageService::storeAvatar($file, 'group-avatars', $groupId);
            $avatarUrl = $storedAsset['url'];

            GroupService::updateAvatar($groupId, $avatarUrl, $request->uid);
            $storedAsset = null;
            return I18nService::ok($request, [
                'group_id' => $groupId,
                'avatar' => $avatarUrl,
            ]);
        } catch (\Throwable $e) {
            if ($storedAsset !== null) {
                MediaStorageService::delete($storedAsset);
            }
            Log::error('Upload group avatar error: ' . $e->getMessage());
            return I18nService::fail($request, 1001, $e->getMessage());
        }
    }

    public function dissolve(Request $request)
    {
        try {
            $groupId = $request->post('group_id');
            if (!$groupId) {
                return I18nService::fail($request, 1001, 'group.missing_group_id');
            }

            GroupService::dissolve($groupId, $request->uid);
            return I18nService::ok($request, null, 'group.dissolved');
        } catch (\Exception $e) {
            Log::error('Dissolve group error: ' . $e->getMessage());
            return I18nService::fail($request, 500, $e->getMessage());
        }
    }

    public function setNickname(Request $request)
    {
        try {
            $groupId = $request->post('group_id');
            $nickname = $request->post('nickname');

            if (!$groupId || $nickname === null) {
                return I18nService::fail($request, 1001, 'common.missing_params');
            }

            GroupService::setNickname($groupId, $request->uid, $nickname);
            return I18nService::ok($request, null, 'group.nickname_updated');
        } catch (\Exception $e) {
            Log::error('Set nickname error: ' . $e->getMessage());
            return I18nService::fail($request, 500, $e->getMessage());
        }
    }

    public function setJoinApproval(Request $request)
    {
        try {
            $groupId = $request->post('group_id');
            $joinMode = $request->post('join_mode');
            if ($joinMode === null && $request->post('need_approval') !== null) {
                $joinMode = filter_var($request->post('need_approval'), FILTER_VALIDATE_BOOLEAN) ? 1 : 0;
            }
            $joinModeValue = filter_var($joinMode, FILTER_VALIDATE_INT);

            if (!$groupId || $joinModeValue === false || !in_array($joinModeValue, [0, 1, 2], true)) {
                return I18nService::fail($request, 1001, 'common.missing_params');
            }

            GroupService::setJoinApproval($groupId, $joinModeValue, $request->uid);
            return I18nService::ok($request, null, 'group.join_approval_updated');
        } catch (\Exception $e) {
            Log::error('Set join approval error: ' . $e->getMessage());
            return I18nService::fail($request, 500, $e->getMessage());
        }
    }

    public function setAdmin(Request $request)
    {
        try {
            $groupId = $request->post('group_id');
            $userId = $request->post('user_id');
            $isAdmin = $request->post('is_admin');

            $isAdminValue = filter_var($isAdmin, FILTER_VALIDATE_BOOLEAN, FILTER_NULL_ON_FAILURE);
            if (!$groupId || !$userId || $isAdminValue === null) {
                return I18nService::fail($request, 1001, 'common.missing_params');
            }

            GroupService::setAdmin($groupId, $userId, $isAdminValue, $request->uid);
            return I18nService::ok($request, null, 'group.admin_updated');
        } catch (\Exception $e) {
            Log::error('Set admin error: ' . $e->getMessage());
            return I18nService::fail($request, 500, $e->getMessage());
        }
    }

    public function transferOwner(Request $request)
    {
        try {
            $groupId = trim((string)$request->post('group_id'));
            $userId = trim((string)$request->post('user_id'));
            if ($groupId === '' || $userId === '') {
                return I18nService::fail($request, 1001, 'common.missing_params');
            }

            GroupService::transferOwner($groupId, $userId, $request->uid);
            return I18nService::ok($request, null, 'common.success');
        } catch (\Exception $e) {
            Log::error('Transfer group owner error: ' . $e->getMessage());
            return I18nService::fail($request, 500, $e->getMessage());
        }
    }

    public function setMemberFriendAdd(Request $request)
    {
        try {
            $groupId = trim((string)$request->post('group_id'));
            $allow = $request->post('allow');
            $allowValue = filter_var($allow, FILTER_VALIDATE_BOOLEAN, FILTER_NULL_ON_FAILURE);
            if ($groupId === '' || $allowValue === null) {
                return I18nService::fail($request, 1001, 'common.missing_params');
            }

            GroupService::setMemberFriendAdd(
                $groupId,
                $allowValue,
                $request->uid
            );
            return I18nService::ok($request);
        } catch (\Exception $e) {
            Log::error('Set group member friend add error: ' . $e->getMessage());
            return I18nService::fail($request, 500, $e->getMessage());
        }
    }

    public function onlineStats(Request $request)
    {
        try {
            $groupId = $request->get('group_id');
            if (!$groupId) {
                return I18nService::fail($request, 1001, 'group.missing_group_id');
            }

            $stats = GroupService::getOnlineStats($groupId, $request->uid);
            return I18nService::ok($request, $stats);
        } catch (\Exception $e) {
            Log::error('Get group online stats error: ' . $e->getMessage());
            return I18nService::fail($request, 500, $e->getMessage());
        }
    }

    public function setMemberMute(Request $request)
    {
        try {
            $groupId = trim((string)$request->post('group_id'));
            $userId = $request->post('user_id');
            $isMuted = $request->post('is_muted');
            $mutedSeconds = (int)$request->post('muted_seconds', 0);
            $isMutedValue = filter_var($isMuted, FILTER_VALIDATE_BOOLEAN, FILTER_NULL_ON_FAILURE);

            if ($groupId === '' || !$userId || $isMutedValue === null) {
                return I18nService::fail($request, 1001, 'common.missing_params');
            }

            GroupService::setMemberMute(
                $groupId,
                $userId,
                $isMutedValue,
                $mutedSeconds,
                $request->uid
            );
            return I18nService::ok($request);
        } catch (\Exception $e) {
            Log::error('Set group member mute error: ' . $e->getMessage());
            return I18nService::fail($request, 500, $e->getMessage());
        }
    }

    public function setAllMute(Request $request)
    {
        try {
            $groupId = trim((string)$request->post('group_id'));
            $isMuted = $request->post('is_muted');
            $isMutedValue = filter_var($isMuted, FILTER_VALIDATE_BOOLEAN, FILTER_NULL_ON_FAILURE);
            if ($groupId === '' || $isMutedValue === null) {
                return I18nService::fail($request, 1001, 'common.missing_params');
            }

            GroupService::setAllMute(
                $groupId,
                $isMutedValue,
                $request->uid
            );
            return I18nService::ok($request);
        } catch (\Exception $e) {
            Log::error('Set group all mute error: ' . $e->getMessage());
            return I18nService::fail($request, 500, $e->getMessage());
        }
    }
}
