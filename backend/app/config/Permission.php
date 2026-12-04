<?php

namespace app\config;

/**
 * 权限常量定义
 */
class Permission
{
    // 仪表盘
    const DASHBOARD_VIEW = 'dashboard:view';

    // 用户管理
    const USER_VIEW = 'user:view';
    const USER_EDIT = 'user:edit';
    const USER_DELETE = 'user:delete';
    const USER_BAN = 'user:ban';
    const USER_UNBAN = 'user:unban';
    const USER_FORCE_LOGOUT = 'user:force_logout';

    // 群组管理
    const GROUP_VIEW = 'group:view';
    const GROUP_EDIT = 'group:edit';
    const GROUP_MUTE_MEMBER = 'group:mute_member';
    const GROUP_MUTE_ALL = 'group:mute_all';
    const GROUP_REMOVE_MEMBER = 'group:remove_member';
    const GROUP_DISSOLVE = 'group:dissolve';

    const INVITE_VIEW = 'invite:view';
    const INVITE_MANAGE = 'invite:manage';

    const CLIENT_VIEW = 'client:view';
    const CLIENT_PUBLISH = 'client:publish';

    const DISCOVER_VIEW = 'discover:view';
    const DISCOVER_MANAGE = 'discover:manage';
    const DISCOVER_SOURCE_MANAGE = 'discover:source_manage';
    const DISCOVER_SYNC = 'discover:sync';

    const OPERATIONS_VIEW = 'operations:view';

    // 内容安全
    const CONTENT_MESSAGE_VIEW = 'content:message_view';
    const CONTENT_CALL_VIEW = 'content:call_view';
    const CONTENT_SENSITIVE_VIEW = 'content:sensitive_view';
    const CONTENT_SENSITIVE_EDIT = 'content:sensitive_edit';
    const CONTENT_REPORT_VIEW = 'content:report_view';
    const CONTENT_REPORT_EDIT = 'content:report_edit';

    // 发现管理
    const DISCOVER_APP_VIEW = 'discover:app_view';
    const DISCOVER_APP_EDIT = 'discover:app_edit';

    // 系统管理
    const SYSTEM_CONFIG = 'system:config';
    const SYSTEM_CONFIG_EDIT = 'system:config_edit';
    const SYSTEM_LOGS = 'system:logs';
    const SYSTEM_ADMINS = 'system:admins';
    const SYSTEM_ADMINS_EDIT = 'system:admins_edit';
    const SYSTEM_NOTICES = 'system:notices';
    const SYSTEM_NOTICES_SEND = 'system:notices_send';
    const PROJECT_VIEW = 'project:view';
    const PROJECT_EDIT = 'project:edit';
    const MEETING_VIEW = 'meeting:view';
    const MEETING_CONFIG = 'meeting:config';
    const MEETING_USER_EDIT = 'meeting:user_edit';

    /**
     * 获取所有权限
     */
    public static function all()
    {
        return [
            self::DASHBOARD_VIEW,
            self::USER_VIEW,
            self::USER_EDIT,
            self::USER_DELETE,
            self::USER_BAN,
            self::USER_UNBAN,
            self::USER_FORCE_LOGOUT,
            self::GROUP_VIEW,
            self::GROUP_EDIT,
            self::GROUP_MUTE_MEMBER,
            self::GROUP_MUTE_ALL,
            self::GROUP_REMOVE_MEMBER,
            self::GROUP_DISSOLVE,
            self::INVITE_VIEW,
            self::INVITE_MANAGE,
            self::CLIENT_VIEW,
            self::CLIENT_PUBLISH,
            self::DISCOVER_VIEW,
            self::DISCOVER_MANAGE,
            self::DISCOVER_SOURCE_MANAGE,
            self::DISCOVER_SYNC,
            self::OPERATIONS_VIEW,
            self::CONTENT_MESSAGE_VIEW,
            self::CONTENT_CALL_VIEW,
            self::CONTENT_SENSITIVE_VIEW,
            self::CONTENT_SENSITIVE_EDIT,
            self::CONTENT_REPORT_VIEW,
            self::CONTENT_REPORT_EDIT,
            self::DISCOVER_APP_VIEW,
            self::DISCOVER_APP_EDIT,
            self::SYSTEM_CONFIG,
            self::SYSTEM_CONFIG_EDIT,
            self::SYSTEM_LOGS,
            self::SYSTEM_ADMINS,
            self::SYSTEM_ADMINS_EDIT,
            self::SYSTEM_NOTICES,
            self::SYSTEM_NOTICES_SEND,
            self::PROJECT_VIEW,
            self::PROJECT_EDIT,
            self::MEETING_VIEW,
            self::MEETING_CONFIG,
            self::MEETING_USER_EDIT,
        ];
    }
}
