<?php

use think\facade\Route;

// 测试路由
Route::get('test', function() {
    return json(['code' => 0, 'msg' => 'ok']);
});

Route::get('/', function() {
    return json(['code' => 0, 'msg' => 'OpenIM PHP Backend is running']);
});

// 用户相关路由（无需认证）
Route::post('front/api/register/email', 'app\controller\UserController@register');
Route::post('front/api/register/send_code', 'app\controller\UserController@sendRegistrationCode');
Route::post('front/api/login', 'app\controller\UserController@login');
Route::post('front/api/auth/refresh', 'app\controller\UserController@refreshSession');
Route::post('front/api/password/send_code', 'app\controller\UserController@sendResetCode');
Route::post('front/api/password/reset', 'app\controller\UserController@resetPassword');
Route::get('front/api/app_config', 'app\controller\ConfigController@appConfig');
Route::get('front/api/discover/apps', 'app\controller\DiscoverController@apps');
Route::get('front/api/discover/ads', 'app\controller\DiscoverController@ads');
Route::get('front/api/discover/news', 'app\controller\DiscoverController@news');
Route::get('front/api/media/avatar', 'app\controller\MediaController@avatar');
Route::get('front/api/media/discover', 'app\controller\MediaController@discover');
Route::get('front/api/download/android', 'app\controller\DownloadController@android');
Route::get('front/api/client/version', 'app\controller\ClientController@version');
Route::get('front/api/internal/farm-live-entry', 'app\controller\FarmLiveController@current');
Route::get('front/api/internal/farm-live-rooms', 'app\controller\FarmLiveController@rooms');
Route::post('front/api/internal/farm-live-watch', 'app\controller\FarmLiveController@watch');
Route::post('front/api/internal/farm-live-leave', 'app\controller\FarmLiveController@leave');

// Chat object routes stay outside the business JWT. The upload calls check the OpenIM token.
Route::post('object/part_limit', 'app\controller\MediaObjectController@partLimit');
Route::post('object/part_size', 'app\controller\MediaObjectController@partSize');
Route::post('object/initiate_multipart_upload', 'app\controller\MediaObjectController@initiate');
Route::post('object/auth_sign', 'app\controller\MediaObjectController@authSign');
Route::post('object/complete_multipart_upload', 'app\controller\MediaObjectController@complete');
Route::options('object/<action>', 'app\controller\MediaObjectController@preflight')
    ->pattern(['action' => 'part_limit|part_size|initiate_multipart_upload|auth_sign|complete_multipart_upload']);
Route::get('object/<name>', 'app\controller\MediaObjectController@read')->pattern(['name' => '.+']);

// 以下路由需要 JWT 认证
Route::group(function () {
    Route::get('front/api/mines/options', 'app\controller\MineController@options');
    Route::get('front/api/mines/members', 'app\controller\MineController@members');
    Route::post('front/api/mines/group_mode', 'app\controller\MineController@saveMode');
    Route::post('front/api/mines/send', 'app\controller\MineController@send');
    Route::post('front/api/mines/claim', 'app\controller\MineController@claim');
    Route::get('front/api/mines/detail', 'app\controller\MineController@detail');
    Route::get('front/api/mines/history', 'app\controller\MineController@history');
    Route::get('front/api/ordinary-packets/balance', 'app\controller\OrdinaryPacketController@balance');
    Route::get('front/api/ordinary-packets/detail', 'app\controller\OrdinaryPacketController@detail');
    Route::get('front/api/ordinary-packets/notices', 'app\controller\OrdinaryPacketController@notices');
    Route::post('front/api/ordinary-packets/send', 'app\controller\OrdinaryPacketController@send');
    Route::post('front/api/ordinary-packets/claim', 'app\controller\OrdinaryPacketController@claim');
    // 用户相关路由
    Route::get('front/api/user/profile', 'app\controller\UserController@profile');
    Route::get('front/api/user/info', 'app\controller\UserController@info');
    Route::get('front/api/user/search', 'app\controller\UserController@search');
    Route::get('front/api/user/searchByGroup', 'app\controller\UserController@searchByGroup');
    Route::post('front/api/user/update_profile', 'app\controller\UserController@updateProfile');
    Route::post('front/api/user/friend_remark', 'app\controller\UserController@updateFriendRemark');
    Route::post('front/api/user/upload_avatar', 'app\controller\UserController@uploadAvatar');
    Route::post('front/api/user/change_password', 'app\controller\UserController@changePassword');
    Route::post('front/api/logout', 'app\controller\UserController@logout');
    Route::post('front/api/push/bind', 'app\controller\PushController@bind');
    Route::post('front/api/push/unbind', 'app\controller\PushController@unbind');
    Route::post('front/api/push/presence', 'app\controller\PushController@presence');
    Route::get('front/api/user/privacy', 'app\controller\UserController@privacy');
    Route::post('front/api/user/privacy', 'app\controller\UserController@updatePrivacy');
    Route::get('front/api/user/invite_info', 'app\controller\UserController@inviteInfo');
    Route::post('front/api/user/feedback', 'app\controller\UserController@submitFeedback');
    Route::post('front/api/report/submit', 'app\controller\UserController@submitReport');

    // 独立直播中心：与会议房间完全分离
    Route::get('front/api/live/list', 'app\controller\LiveController@list');
    Route::get('front/api/system/notices', 'app\controller\LiveController@systemNotice');
    Route::post('front/api/system/notices/read', 'app\controller\LiveController@markSystemNotices');
    Route::get('front/api/live/reservations', 'app\controller\LiveController@reservations');
    Route::post('front/api/live/reservations', 'app\controller\LiveController@reservationCreate')->completeMatch(true);
    Route::post('front/api/live/reservations/cancel', 'app\controller\LiveController@reservationCancel')->completeMatch(true);
    Route::post('front/api/live/reservations/subscribe', 'app\controller\LiveController@reservationSubscribe')->completeMatch(true);
    Route::post('front/api/live/reservations/unsubscribe', 'app\controller\LiveController@reservationUnsubscribe')->completeMatch(true);
    Route::post('front/api/live/reservations/push-farm', 'app\controller\LiveController@reservationPushFarm')->completeMatch(true);
    Route::get('front/api/live/access', 'app\controller\LiveController@access');
    Route::get('front/api/live/virtual-viewers', 'app\controller\LiveController@virtualViewers')->completeMatch(true);
    Route::post('front/api/live/virtual-viewers', 'app\controller\LiveController@saveVirtualViewers')->completeMatch(true);
    Route::post('front/api/live/permission/apply', 'app\controller\LiveController@apply');
    Route::get('front/api/live/permission/applications', 'app\controller\LiveController@applications');
    Route::post('front/api/live/start', 'app\controller\LiveController@start');
    Route::post('front/api/live/ready', 'app\controller\LiveController@ready');
    Route::post('front/api/live/stop', 'app\controller\LiveController@stop');
    Route::post('front/api/live/heartbeat', 'app\controller\LiveController@heartbeat');
    Route::get('front/api/live/status', 'app\controller\LiveController@status');
    Route::post('front/api/live/join', 'app\controller\LiveController@join');
    Route::get('front/api/live/interaction', 'app\controller\LiveController@interactionState');
    Route::post('front/api/live/interaction', 'app\controller\LiveController@interaction');
    Route::post('front/api/live/cohost/heartbeat', 'app\controller\LiveController@cohostHeartbeat');
    Route::post('front/api/live/cohost/leave', 'app\controller\LiveController@cohostLeave');

    // 群组相关路由
    Route::get('front/api/live/chat', 'app\controller\LiveController@chat');
    Route::post('front/api/live/chat/send', 'app\controller\LiveController@chatSend');
    Route::post('front/api/live/realtime/authorize', 'app\controller\LiveController@realtimeAuthorize');
    Route::post('front/api/group/create', 'app\controller\GroupController@create');
    Route::get('front/api/group/detail', 'app\controller\GroupController@detail');
    Route::get('front/api/group/invite_code', 'app\controller\GroupController@inviteCode');
    Route::post('front/api/group/resolve_invite_code', 'app\controller\GroupController@resolveInviteCode');
    Route::get('front/api/group/members', 'app\controller\GroupController@members');
    Route::get('front/api/group/online_stats', 'app\controller\GroupController@onlineStats');
    Route::post('front/api/group/add_member', 'app\controller\GroupController@addMember');
    Route::post('front/api/group/remove_member', 'app\controller\GroupController@removeMember');
    Route::post('front/api/group/reconcile_approved_member', 'app\controller\GroupController@reconcileApprovedMember');
    Route::post('front/api/group/announcement', 'app\controller\GroupController@setAnnouncement');
    Route::post('front/api/group/update_name', 'app\controller\GroupController@updateName');
    Route::post('front/api/group/upload_avatar', 'app\controller\GroupController@uploadAvatar');
    Route::post('front/api/group/dissolve', 'app\controller\GroupController@dissolve');
    Route::post('front/api/group/set_nickname', 'app\controller\GroupController@setNickname');
    Route::post('front/api/group/set_join_approval', 'app\controller\GroupController@setJoinApproval');
    Route::post('front/api/group/set_member_friend_add', 'app\controller\GroupController@setMemberFriendAdd');
    Route::post('front/api/group/set_admin', 'app\controller\GroupController@setAdmin');
    Route::post('front/api/group/transfer_owner', 'app\controller\GroupController@transferOwner');
    Route::post('front/api/group/set_member_mute', 'app\controller\GroupController@setMemberMute');
    Route::post('front/api/group/set_all_mute', 'app\controller\GroupController@setAllMute');

    // 聊天设置相关路由
    Route::post('front/api/chat/set_mute', 'app\controller\ChatSettingController@setMute');
    Route::post('front/api/chat/set_pinned', 'app\controller\ChatSettingController@setPinned');
    Route::post('front/api/chat/set_background', 'app\controller\ChatSettingController@setBackground');
    Route::post('front/api/chat/clear_history', 'app\controller\ChatSettingController@clearHistory');
    Route::post('front/api/chat/delete_conversation', 'app\controller\ChatSettingController@deleteConversation');

    // 收藏相关路由
    Route::post('front/api/favorite/add', 'app\controller\FavoriteController@add');
    Route::get('front/api/favorite/list', 'app\controller\FavoriteController@list');
    Route::post('front/api/favorite/delete', 'app\controller\FavoriteController@delete');

    // 通话记录路由
    Route::get('api/call/records', 'app\controller\CallController@records');
    Route::get('front/api/call/records', 'app\controller\CallController@records');
    Route::get('api/call/history', 'app\controller\CallController@records');
    // 通话核心接口
    Route::post('front/api/call/initiate', 'app\controller\CallController@initiate');
    Route::post('front/api/call/respond', 'app\controller\CallController@respond');
    Route::post('front/api/call/getToken', 'app\controller\CallController@getToken');
    Route::post('front/api/call/fallback', 'app\controller\CallController@fallback');
    Route::post('front/api/call/end', 'app\controller\CallController@end');
    Route::get('front/api/call/status', 'app\controller\CallController@status');
    Route::post('front/api/call/signal', 'app\controller\CallController@signal');
})->middleware(\app\middleware\JwtAuth::class);

// LiveKit Webhook 回调（无需认证，由 LiveKit 服务器调用）
Route::post('callback/livekit/webhook', 'app\controller\CallController@webhook');
Route::post('callback/openim/:command', 'app\controller\OpenImWebhookController@handle');

// ========== 管理后台路由 ==========

// 管理员登录（无需认证）
Route::post('admin/api/login', 'app\controller\admin\AuthController@login');

// 管理后台（需要管理员 JWT 认证 + 操作日志）
Route::group(function () {
    // 管理员鉴权
    Route::get('admin/api/auth/profile', 'app\controller\admin\AuthController@profile');
    Route::post('admin/api/auth/logout', 'app\controller\admin\AuthController@logout');
    Route::post('admin/api/auth/change_password', 'app\controller\admin\AuthController@changePassword');

    // 仪表盘
    Route::get('admin/api/dashboard/stats', 'app\controller\admin\SystemController@dashboardStats');
    Route::get('admin/api/dashboard/charts', 'app\controller\admin\SystemController@dashboardCharts');
    Route::get('admin/api/operations/health', 'app\controller\admin\SystemController@health');
    Route::get('admin/api/mines/index', 'app\controller\admin\MineController@index');
    Route::get('admin/api/mines/detail', 'app\controller\admin\MineController@detail');
    Route::get('admin/api/mines/group', 'app\controller\admin\MineController@group');
    Route::post('admin/api/mines/save', 'app\controller\admin\MineController@save');
    Route::post('admin/api/mines/adjust', 'app\controller\admin\MineController@adjust');
    Route::post('admin/api/mines/recover', 'app\controller\admin\MineController@recover');
    Route::get('admin/api/meeting/config', 'app\controller\admin\MeetingController@config');
    Route::post('admin/api/meeting/config', 'app\controller\admin\MeetingController@saveConfig');
    Route::get('admin/api/meeting/user-permissions', 'app\controller\admin\MeetingController@userPermissions');
    Route::post('admin/api/meeting/user-permissions', 'app\controller\admin\MeetingController@saveUserPermission');
    Route::get('admin/api/meeting/list', 'app\controller\admin\MeetingController@list');
    Route::get('admin/api/meeting/detail', 'app\controller\admin\MeetingController@detail');
    Route::post('admin/api/meeting/end', 'app\controller\admin\MeetingController@end');
    Route::get('admin/api/meeting/applications', 'app\controller\admin\MeetingController@applications');
    Route::post('admin/api/meeting/applications/review', 'app\controller\admin\MeetingController@reviewApplication');
    Route::get('admin/api/live/active', 'app\controller\admin\LiveController@active');
    Route::get('admin/api/live/sessions', 'app\controller\admin\LiveController@sessions');
    Route::get('admin/api/live/applications', 'app\controller\admin\LiveController@applications');
    Route::post('admin/api/live/applications/review', 'app\controller\admin\LiveController@review');
    Route::get('admin/api/live/virtual-viewers', 'app\controller\admin\LiveController@virtualViewers');
    Route::post('admin/api/live/virtual-viewers', 'app\controller\admin\LiveController@saveVirtualViewers');
    Route::get('admin/api/system/notices', 'app\controller\admin\SystemNoticeController@list');
    Route::post('admin/api/system/notices/create', 'app\controller\admin\SystemNoticeController@create');
    Route::post('admin/api/system/notices/archive', 'app\controller\admin\SystemNoticeController@archive');

    // 用户管理
    Route::get('admin/api/user/list', 'app\controller\admin\UserController@list');
    Route::get('admin/api/user/detail', 'app\controller\admin\UserController@detail');
    Route::get('admin/api/user/friends', 'app\controller\admin\UserController@friends');
    Route::get('admin/api/user/blacklist', 'app\controller\admin\UserController@blacklist');
    Route::post('admin/api/user/update', 'app\controller\admin\UserController@update');
    Route::post('admin/api/user/ban', 'app\controller\admin\UserController@ban');
    Route::post('admin/api/user/unban', 'app\controller\admin\UserController@unban');
    Route::post('admin/api/user/force_logout', 'app\controller\admin\UserController@forceLogout');
    Route::post('admin/api/user/change_password', 'app\controller\admin\UserController@changePassword');
    Route::get('admin/api/user/stats', 'app\controller\admin\UserController@stats');

    // 群组管理
    Route::get('admin/api/group/list', 'app\controller\admin\GroupController@list');
    Route::get('admin/api/group/detail', 'app\controller\admin\GroupController@detail');
    Route::get('admin/api/group/members', 'app\controller\admin\GroupController@members');
    Route::post('admin/api/group/remove_member', 'app\controller\admin\GroupController@removeMember');
    Route::post('admin/api/group/dissolve', 'app\controller\admin\GroupController@dissolve');
    Route::post('admin/api/group/mute_member', 'app\controller\admin\GroupController@muteMember');
    Route::post('admin/api/group/unmute_member', 'app\controller\admin\GroupController@unmuteMember');
    Route::post('admin/api/group/mute_all', 'app\controller\admin\GroupController@muteAll');
    Route::post('admin/api/group/unmute_all', 'app\controller\admin\GroupController@unmuteAll');
    Route::get('admin/api/group/stats', 'app\controller\admin\GroupController@stats');

    Route::get('admin/api/invite/list', 'app\controller\admin\InviteController@list');
    Route::get('admin/api/invite/relations', 'app\controller\admin\InviteController@relations');
    Route::get('admin/api/invite/stats', 'app\controller\admin\InviteController@stats');
    Route::post('admin/api/invite/enable', 'app\controller\admin\InviteController@enable');
    Route::post('admin/api/invite/disable', 'app\controller\admin\InviteController@disable');

    Route::get('admin/api/client/update_policy', 'app\controller\admin\ClientController@policy');
    Route::post('admin/api/client/update_policy', 'app\controller\admin\ClientController@savePolicy');
    Route::get('admin/api/client/releases', 'app\controller\admin\ClientController@releases');
    Route::post('admin/api/client/release_create', 'app\controller\admin\ClientController@create');
    Route::post('admin/api/client/release_update', 'app\controller\admin\ClientController@update');
    Route::post('admin/api/client/release_publish', 'app\controller\admin\ClientController@publish');
    Route::post('admin/api/client/release_offline', 'app\controller\admin\ClientController@offline');

    // 内容安全
    Route::get('admin/api/content/messages', 'app\controller\admin\ContentController@messages');
    Route::get('admin/api/content/calls', 'app\controller\admin\ContentController@calls');
    Route::get('admin/api/content/sensitive_words', 'app\controller\admin\ContentController@sensitiveWords');
    Route::post('admin/api/content/sensitive_word/create', 'app\controller\admin\ContentController@createSensitiveWord');
    Route::post('admin/api/content/sensitive_word/update', 'app\controller\admin\ContentController@updateSensitiveWord');
    Route::post('admin/api/content/sensitive_word/delete', 'app\controller\admin\ContentController@deleteSensitiveWord');
    Route::get('admin/api/content/reports', 'app\controller\admin\ContentController@reports');
    Route::post('admin/api/content/report/handle', 'app\controller\admin\ContentController@handleReport');
    Route::get('admin/api/content/feedback', 'app\controller\admin\ContentController@feedback');
    Route::post('admin/api/content/feedback/handle', 'app\controller\admin\ContentController@handleFeedback');

    // 发现应用管理
    Route::get('admin/api/discover/apps', 'app\controller\admin\DiscoverController@apps');
    Route::post('admin/api/discover/app/create', 'app\controller\admin\DiscoverController@create');
    Route::post('admin/api/discover/app/update', 'app\controller\admin\DiscoverController@update');
    Route::post('admin/api/discover/app/delete', 'app\controller\admin\DiscoverController@delete');
    Route::post('admin/api/discover/app/upload_icon', 'app\controller\admin\DiscoverController@uploadIcon');
    Route::get('admin/api/discover/ads', 'app\controller\admin\DiscoverController@ads');
    Route::post('admin/api/discover/ad/create', 'app\controller\admin\DiscoverController@createAd');
    Route::post('admin/api/discover/ad/update', 'app\controller\admin\DiscoverController@updateAd');
    Route::post('admin/api/discover/ad/delete', 'app\controller\admin\DiscoverController@deleteAd');
    Route::post('admin/api/discover/ad/upload_image', 'app\controller\admin\DiscoverController@uploadAdImage');
    Route::get('admin/api/discover/settings', 'app\controller\admin\DiscoverOperationsController@settings');
    Route::post('admin/api/discover/settings_update', 'app\controller\admin\DiscoverOperationsController@saveSettings');
    Route::get('admin/api/discover/news_sources', 'app\controller\admin\DiscoverOperationsController@sources');
    Route::post('admin/api/discover/news_source_create', 'app\controller\admin\DiscoverOperationsController@createSource');
    Route::post('admin/api/discover/news_source_update', 'app\controller\admin\DiscoverOperationsController@updateSource');
    Route::post('admin/api/discover/news_source_test', 'app\controller\admin\DiscoverOperationsController@testSource');
    Route::post('admin/api/discover/news_sync', 'app\controller\admin\DiscoverOperationsController@sync');
    Route::get('admin/api/discover/news', 'app\controller\admin\DiscoverOperationsController@news');
    Route::post('admin/api/discover/news_status', 'app\controller\admin\DiscoverOperationsController@newsStatus');
    Route::get('admin/api/discover/sync_runs', 'app\controller\admin\DiscoverOperationsController@runs');

    // 系统安全管理（由动作级权限控制，超级管理员始终拥有全部权限）
    Route::group(function () {
        Route::get('admin/api/system/configs', 'app\controller\admin\SystemController@configList');
        Route::post('admin/api/system/config_update', 'app\controller\admin\SystemController@configUpdate');
        Route::get('admin/api/system/logs', 'app\controller\admin\SystemController@logs');
        Route::get('admin/api/system/login_logs', 'app\controller\admin\SystemController@loginLogs');
        Route::get('admin/api/admin/list', 'app\controller\admin\AuthController@adminList');
        Route::post('admin/api/admin/create', 'app\controller\admin\AuthController@createAdmin');
        Route::post('admin/api/admin/update', 'app\controller\admin\AuthController@updateAdmin');
        Route::post('admin/api/admin/delete', 'app\controller\admin\AuthController@deleteAdmin');

        // 权限管理
        Route::get('admin/api/roles', 'app\controller\admin\RoleController@list');
        Route::post('admin/api/role/create', 'app\controller\admin\RoleController@create');
        Route::post('admin/api/role/update', 'app\controller\admin\RoleController@update');
        Route::post('admin/api/role/delete', 'app\controller\admin\RoleController@delete');
        Route::get('admin/api/permission/role-menu-tree', 'app\controller\admin\PermissionController@getRoleMenuTree');
        Route::post('admin/api/permission/save-role-menus', 'app\controller\admin\PermissionController@saveRoleMenus');
        Route::get('admin/api/permission/role-permissions', 'app\controller\admin\PermissionController@getRolePermissions');
        Route::post('admin/api/permission/save-role-permissions', 'app\controller\admin\PermissionController@saveRolePermissions');

        // 菜单管理
        Route::get('admin/api/menus', 'app\controller\admin\MenuController@list');
        Route::post('admin/api/menu/create', 'app\controller\admin\MenuController@create');
        Route::post('admin/api/menu/update', 'app\controller\admin\MenuController@update');
        Route::post('admin/api/menu/delete', 'app\controller\admin\MenuController@delete');
        Route::get('admin/api/menu/permissions', 'app\controller\admin\MenuController@getPermissions');
        Route::post('admin/api/menu/permission/create', 'app\controller\admin\MenuController@createPermission');
        Route::post('admin/api/menu/permission/update', 'app\controller\admin\MenuController@updatePermission');
        Route::post('admin/api/menu/permission/delete', 'app\controller\admin\MenuController@deletePermission');
    });

    Route::get('admin/api/project/list', 'app\controller\admin\ProjectController@list');
    Route::post('admin/api/project/create', 'app\controller\admin\ProjectController@create');
    Route::post('admin/api/project/update', 'app\controller\admin\ProjectController@update');

    // 获取管理员菜单权限（所有管理员都可以访问）
    Route::get('admin/api/permission/admin-menus', 'app\controller\admin\PermissionController@getAdminMenus');

})->middleware([
    \app\middleware\AdminJwtAuth::class,
    \app\middleware\CheckPermissionAttribute::class,
    \app\middleware\AdminOperationLog::class,
]);
// Meeting API routes
Route::group(function () {
    Route::post('front/api/realtime/authorize', 'app\controller\MeetingController@realtimeAuthorize');
    Route::post('front/api/meeting/create', 'app\controller\MeetingController@create');
    Route::get('front/api/meeting/config', 'app\controller\MeetingController@config');
    Route::post('front/api/meeting/permission/apply', 'app\controller\MeetingController@applyPermission');
    Route::get('front/api/meeting/permission/applications', 'app\controller\MeetingController@applyRecords');
    Route::post('front/api/meeting/schedule', 'app\controller\MeetingController@schedule')->completeMatch(true);
    Route::post('front/api/meeting/schedule/update', 'app\controller\MeetingController@scheduleUpdate')->completeMatch(true);
    Route::post('front/api/meeting/schedule/cancel', 'app\controller\MeetingController@scheduleCancel')->completeMatch(true);
    Route::post('front/api/meeting/start', 'app\controller\MeetingController@startScheduled');
    Route::get('front/api/meeting/my-rooms', 'app\controller\MeetingController@myRooms');
    Route::post('front/api/meeting/join', 'app\controller\MeetingController@join');
    Route::get('front/api/meeting/status', 'app\controller\MeetingController@status');
    Route::get('front/api/meeting/participants', 'app\controller\MeetingController@participants');
    Route::post('front/api/meeting/participant/rename', 'app\controller\MeetingController@renameParticipant');
    Route::get('front/api/meeting/discussion', 'app\controller\MeetingController@discussion');
    Route::post('front/api/meeting/discussion/send', 'app\controller\MeetingController@discussionSend');
    Route::post('front/api/meeting/leave', 'app\controller\MeetingController@leave');
    Route::post('front/api/meeting/end', 'app\controller\MeetingController@end');
    Route::post('front/api/meeting/kick', 'app\controller\MeetingController@kick');
    Route::post('front/api/meeting/mute-all', 'app\controller\MeetingController@muteAll');
    Route::get('front/api/meeting/records', 'app\controller\MeetingController@records');
    Route::post('front/api/meeting/screen-share/start', 'app\controller\MeetingController@screenShareStart');
    Route::post('front/api/meeting/screen-share/stop', 'app\controller\MeetingController@screenShareStop');
    Route::post('front/api/meeting/screen-share/force-stop', 'app\controller\MeetingController@screenShareForceStop');
    Route::post('front/api/meeting/live/start', 'app\controller\MeetingController@liveStart');
    Route::post('front/api/meeting/live/ready', 'app\controller\MeetingController@liveReady');
    Route::post('front/api/meeting/live/stop', 'app\controller\MeetingController@liveStop');
    Route::get('front/api/meeting/live/status', 'app\controller\MeetingController@liveStatus');
})->middleware(\app\middleware\JwtAuth::class);
