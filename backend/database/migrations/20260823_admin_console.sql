-- LINKX IM admin console foundation.
-- Apply after the existing 20260806/20260814/20260817 migrations.

CREATE TABLE IF NOT EXISTS `admin_sessions` (
  `id` char(36) NOT NULL,
  `admin_id` bigint UNSIGNED NOT NULL,
  `token_hash` char(64) NOT NULL,
  `ip` varchar(45) NULL,
  `user_agent` varchar(500) NULL,
  `expires_at` datetime NOT NULL,
  `revoked_at` datetime NULL,
  `created_at` datetime NOT NULL DEFAULT CURRENT_TIMESTAMP,
  PRIMARY KEY (`id`),
  UNIQUE KEY `uk_admin_session_token_hash` (`token_hash`),
  KEY `idx_admin_session_admin` (`admin_id`, `revoked_at`, `expires_at`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

CREATE TABLE IF NOT EXISTS `admin_login_logs` (
  `id` bigint UNSIGNED NOT NULL AUTO_INCREMENT,
  `admin_id` bigint UNSIGNED NULL,
  `username` varchar(50) NOT NULL,
  `success` tinyint(1) NOT NULL DEFAULT 0,
  `reason` varchar(100) NULL,
  `ip` varchar(45) NULL,
  `user_agent` varchar(500) NULL,
  `created_at` datetime NOT NULL DEFAULT CURRENT_TIMESTAMP,
  PRIMARY KEY (`id`),
  KEY `idx_admin_login_username_time` (`username`, `created_at`),
  KEY `idx_admin_login_ip_time` (`ip`, `created_at`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

CREATE TABLE IF NOT EXISTS `role_permissions` (
  `id` bigint UNSIGNED NOT NULL AUTO_INCREMENT,
  `role_id` bigint UNSIGNED NOT NULL,
  `permission_id` bigint UNSIGNED NOT NULL,
  `created_at` datetime NOT NULL DEFAULT CURRENT_TIMESTAMP,
  PRIMARY KEY (`id`),
  UNIQUE KEY `uk_role_permission` (`role_id`, `permission_id`),
  KEY `idx_role_permissions_permission` (`permission_id`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

CREATE TABLE IF NOT EXISTS `user_moderation_logs` (
  `id` bigint UNSIGNED NOT NULL AUTO_INCREMENT,
  `user_id` bigint UNSIGNED NOT NULL,
  `action` varchar(32) NOT NULL,
  `reason` varchar(255) NOT NULL,
  `ban_hours` int UNSIGNED NULL,
  `admin_id` bigint UNSIGNED NOT NULL,
  `created_at` datetime NOT NULL DEFAULT CURRENT_TIMESTAMP,
  PRIMARY KEY (`id`),
  KEY `idx_user_moderation_user_time` (`user_id`, `created_at`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

CREATE TABLE IF NOT EXISTS `group_moderation_logs` (
  `id` bigint UNSIGNED NOT NULL AUTO_INCREMENT,
  `group_id` varchar(64) NOT NULL,
  `target_user_id` bigint UNSIGNED NULL,
  `action` varchar(32) NOT NULL,
  `reason` varchar(255) NOT NULL,
  `duration_seconds` int UNSIGNED NULL,
  `admin_id` bigint UNSIGNED NOT NULL,
  `created_at` datetime NOT NULL DEFAULT CURRENT_TIMESTAMP,
  PRIMARY KEY (`id`),
  KEY `idx_group_moderation_group_time` (`group_id`, `created_at`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

CREATE TABLE IF NOT EXISTS `invite_codes` (
  `id` bigint UNSIGNED NOT NULL AUTO_INCREMENT,
  `code` varchar(32) NOT NULL,
  `owner_user_id` bigint UNSIGNED NOT NULL,
  `type` varchar(20) NOT NULL DEFAULT 'personal',
  `status` tinyint(1) NOT NULL DEFAULT 1,
  `max_uses` int UNSIGNED NULL,
  `used_count` int UNSIGNED NOT NULL DEFAULT 0,
  `expires_at` datetime NULL,
  `disabled_reason` varchar(255) NULL,
  `created_by` bigint UNSIGNED NULL,
  `created_at` datetime NOT NULL DEFAULT CURRENT_TIMESTAMP,
  `updated_at` datetime NOT NULL DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP,
  PRIMARY KEY (`id`),
  UNIQUE KEY `uk_invite_codes_code` (`code`),
  KEY `idx_invite_codes_owner` (`owner_user_id`),
  KEY `idx_invite_codes_status` (`status`, `expires_at`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

INSERT IGNORE INTO `invite_codes` (`code`, `owner_user_id`, `type`, `status`, `used_count`, `created_at`)
SELECT `invite_code`, `id`, IF(`phone` = '13888888888', 'root', 'personal'), 1,
       (SELECT COUNT(*) FROM `user_invitations` ui
        WHERE ui.`invite_code` COLLATE utf8mb4_unicode_ci = u.`invite_code` COLLATE utf8mb4_unicode_ci),
       COALESCE(`created_at`, NOW())
FROM `users` u
WHERE `invite_code` IS NOT NULL AND `invite_code` <> '';

CREATE TABLE IF NOT EXISTS `client_releases` (
  `id` bigint UNSIGNED NOT NULL AUTO_INCREMENT,
  `platform` varchar(16) NOT NULL,
  `version_name` varchar(32) NOT NULL,
  `build_number` int UNSIGNED NOT NULL,
  `download_url` varchar(1000) NOT NULL DEFAULT '',
  `object_key` varchar(500) NOT NULL DEFAULT '',
  `file_size` bigint UNSIGNED NULL,
  `sha256` char(64) NULL,
  `wgt_download_url` varchar(1000) NOT NULL DEFAULT '',
  `wgt_file_size` bigint UNSIGNED NULL,
  `wgt_sha256` char(64) NULL,
  `min_supported_build` int UNSIGNED NOT NULL DEFAULT 0,
  `force_update` tinyint(1) NOT NULL DEFAULT 0,
  `release_notes` text NULL,
  `status` varchar(16) NOT NULL DEFAULT 'draft',
  `published_by` bigint UNSIGNED NULL,
  `published_at` datetime NULL,
  `created_at` datetime NOT NULL DEFAULT CURRENT_TIMESTAMP,
  `updated_at` datetime NOT NULL DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP,
  PRIMARY KEY (`id`),
  UNIQUE KEY `uk_client_release_platform_build_version` (`platform`, `build_number`, `version_name`),
  KEY `idx_client_release_public` (`platform`, `status`, `build_number`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

CREATE TABLE IF NOT EXISTS `discover_news_sources` (
  `id` bigint UNSIGNED NOT NULL AUTO_INCREMENT,
  `name` varchar(100) NOT NULL,
  `feed_url` varchar(1000) NOT NULL,
  `allowed_hosts` text NOT NULL,
  `status` tinyint(1) NOT NULL DEFAULT 1,
  `per_sync_limit` int UNSIGNED NOT NULL DEFAULT 3,
  `poll_interval` int UNSIGNED NOT NULL DEFAULT 86400,
  `last_sync_at` datetime NULL,
  `last_success_at` datetime NULL,
  `last_error` varchar(500) NULL,
  `consecutive_failures` int UNSIGNED NOT NULL DEFAULT 0,
  `created_by` bigint UNSIGNED NULL,
  `updated_by` bigint UNSIGNED NULL,
  `created_at` datetime NOT NULL DEFAULT CURRENT_TIMESTAMP,
  `updated_at` datetime NOT NULL DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP,
  PRIMARY KEY (`id`),
  UNIQUE KEY `uk_discover_source_feed` (`feed_url`(512)),
  KEY `idx_discover_source_status` (`status`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

INSERT IGNORE INTO `discover_news_sources` (`name`, `feed_url`, `allowed_hosts`) VALUES
('CoinDesk', 'https://www.coindesk.com/arc/outboundfeeds/rss', '["coindesk.com","www.coindesk.com"]'),
('Cointelegraph', 'https://cointelegraph.com/rss', '["cointelegraph.com","www.cointelegraph.com"]'),
('Decrypt', 'https://decrypt.co/feed', '["decrypt.co","www.decrypt.co"]');

CREATE TABLE IF NOT EXISTS `discover_news_sync_runs` (
  `id` bigint UNSIGNED NOT NULL AUTO_INCREMENT,
  `trigger_type` varchar(20) NOT NULL DEFAULT 'schedule',
  `source_id` bigint UNSIGNED NULL,
  `status` varchar(20) NOT NULL DEFAULT 'running',
  `sources_ok` int UNSIGNED NOT NULL DEFAULT 0,
  `sources_failed` int UNSIGNED NOT NULL DEFAULT 0,
  `inserted_count` int UNSIGNED NOT NULL DEFAULT 0,
  `updated_count` int UNSIGNED NOT NULL DEFAULT 0,
  `error_summary` varchar(1000) NULL,
  `started_at` datetime NOT NULL,
  `finished_at` datetime NULL,
  `created_by` bigint UNSIGNED NULL,
  PRIMARY KEY (`id`),
  KEY `idx_discover_sync_started` (`started_at`),
  KEY `idx_discover_sync_source` (`source_id`, `started_at`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

INSERT IGNORE INTO `menus` (`name`, `path`, `icon`, `parent_id`, `is_dir`, `sort`) VALUES
('邀请码管理', '/invite/list', 'Ticket', 0, 0, 40),
('客户端发布', '/client/releases', 'Download', 0, 0, 50),
('发现页运营', '/discover/manage', 'Compass', 0, 0, 60),
('运维中心', '/operations/health', 'Monitor', 0, 0, 70);

SET @user_menu = (SELECT `id` FROM `menus` WHERE `path`='/user/list' LIMIT 1);
SET @group_menu = (SELECT `id` FROM `menus` WHERE `path`='/group/list' LIMIT 1);
SET @invite_menu = (SELECT `id` FROM `menus` WHERE `path`='/invite/list' LIMIT 1);
SET @client_menu = (SELECT `id` FROM `menus` WHERE `path`='/client/releases' LIMIT 1);
SET @discover_menu = (SELECT `id` FROM `menus` WHERE `path`='/discover/manage' LIMIT 1);
SET @operations_menu = (SELECT `id` FROM `menus` WHERE `path`='/operations/health' LIMIT 1);

INSERT IGNORE INTO `permissions` (`name`, `code`, `menu_id`) VALUES
('封禁用户', 'user:ban', @user_menu),
('解封用户', 'user:unban', @user_menu),
('强制下线', 'user:force_logout', @user_menu),
('禁言成员', 'group:mute_member', @group_menu),
('全员禁言', 'group:mute_all', @group_menu),
('移除成员', 'group:remove_member', @group_menu),
('解散群组', 'group:dissolve', @group_menu),
('查看邀请码', 'invite:view', @invite_menu),
('管理邀请码', 'invite:manage', @invite_menu),
('查看客户端版本', 'client:view', @client_menu),
('发布客户端版本', 'client:publish', @client_menu),
('查看发现页配置', 'discover:view', @discover_menu),
('管理发现页内容', 'discover:manage', @discover_menu),
('管理资讯源', 'discover:source_manage', @discover_menu),
('执行资讯采集', 'discover:sync', @discover_menu),
('查看运维状态', 'operations:view', @operations_menu);

INSERT IGNORE INTO `role_permissions` (`role_id`, `permission_id`)
SELECT `rm`.`role_id`, `p`.`id`
FROM `role_menus` `rm`
JOIN `permissions` `p` ON `p`.`menu_id` = `rm`.`menu_id`;

INSERT IGNORE INTO `role_menus` (`role_id`, `menu_id`)
SELECT `id`, @invite_menu FROM `roles` WHERE `id` = 1;
INSERT IGNORE INTO `role_menus` (`role_id`, `menu_id`)
SELECT `id`, @client_menu FROM `roles` WHERE `id` = 1;
INSERT IGNORE INTO `role_menus` (`role_id`, `menu_id`)
SELECT `id`, @discover_menu FROM `roles` WHERE `id` = 1;
INSERT IGNORE INTO `role_menus` (`role_id`, `menu_id`)
SELECT `id`, @operations_menu FROM `roles` WHERE `id` = 1;
INSERT IGNORE INTO `role_permissions` (`role_id`, `permission_id`)
SELECT 1, `id` FROM `permissions`;

DELIMITER $$
DROP PROCEDURE IF EXISTS linkx_admin_console_columns$$
CREATE PROCEDURE linkx_admin_console_columns()
BEGIN
  IF NOT EXISTS (SELECT 1 FROM information_schema.columns WHERE table_schema=DATABASE() AND table_name='admins' AND column_name='token_version') THEN
    ALTER TABLE `admins` ADD COLUMN `token_version` int UNSIGNED NOT NULL DEFAULT 0 AFTER `status`;
  END IF;
  IF NOT EXISTS (SELECT 1 FROM information_schema.columns WHERE table_schema=DATABASE() AND table_name='admins' AND column_name='failed_login_count') THEN
    ALTER TABLE `admins` ADD COLUMN `failed_login_count` int UNSIGNED NOT NULL DEFAULT 0 AFTER `token_version`;
  END IF;
  IF NOT EXISTS (SELECT 1 FROM information_schema.columns WHERE table_schema=DATABASE() AND table_name='admins' AND column_name='locked_until') THEN
    ALTER TABLE `admins` ADD COLUMN `locked_until` datetime NULL AFTER `failed_login_count`;
  END IF;
  IF NOT EXISTS (SELECT 1 FROM information_schema.columns WHERE table_schema=DATABASE() AND table_name='admin_logs' AND column_name='target_type') THEN
    ALTER TABLE `admin_logs`
      ADD COLUMN `target_type` varchar(50) NULL AFTER `action`,
      ADD COLUMN `target_id` varchar(128) NULL AFTER `target_type`,
      ADD COLUMN `reason` varchar(255) NULL AFTER `target_id`,
      ADD COLUMN `result_code` int NULL AFTER `params`,
      ADD COLUMN `success` tinyint(1) NOT NULL DEFAULT 1 AFTER `result_code`,
      ADD COLUMN `duration_ms` int UNSIGNED NULL AFTER `success`,
      ADD COLUMN `user_agent` varchar(500) NULL AFTER `ip`;
  END IF;
  IF NOT EXISTS (SELECT 1 FROM information_schema.columns WHERE table_schema=DATABASE() AND table_name='discover_news' AND column_name='is_pinned') THEN
    ALTER TABLE `discover_news`
      ADD COLUMN `is_pinned` tinyint(1) NOT NULL DEFAULT 0 AFTER `status`,
      ADD COLUMN `blocked_from_reimport` tinyint(1) NOT NULL DEFAULT 0 AFTER `is_pinned`;
  END IF;
END$$
CALL linkx_admin_console_columns()$$
DROP PROCEDURE IF EXISTS linkx_admin_console_columns$$
DELIMITER ;

INSERT INTO `system_configs` (`key`, `value`, `remark`) VALUES
('discover_enabled', '1', '是否显示发现页'),
('discover_browser_enabled', '1', '是否显示发现页浏览器'),
('discover_apps_enabled', '1', '是否显示发现应用'),
('discover_ads_enabled', '1', '是否显示运营推荐'),
('discover_news_enabled', '1', '是否显示资讯'),
('discover_fallback_enabled', '1', '无远端资讯时是否显示客户端兜底内容'),
('discover_news_limit', '8', '发现页资讯展示数量')
ON DUPLICATE KEY UPDATE `remark`=VALUES(`remark`);

-- Keep Herbal Courtyard as a recoverable operation entry, but do not expose
-- it until an operator explicitly enables it again in the new console.
UPDATE `discover_apps` SET `status` = 0 WHERE `name` = '药草小院';
UPDATE `discover_ads` SET `status` = 0 WHERE `title` = '药草小院';
