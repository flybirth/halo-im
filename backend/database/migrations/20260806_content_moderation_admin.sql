SET NAMES utf8mb4;

CREATE TABLE IF NOT EXISTS `im_message_records` (
  `id` bigint UNSIGNED NOT NULL AUTO_INCREMENT,
  `client_msg_id` varchar(128) NOT NULL,
  `server_msg_id` varchar(128) NULL,
  `sender_im_user_id` varchar(64) NOT NULL,
  `recv_im_user_id` varchar(64) NULL,
  `group_id` varchar(64) NULL,
  `session_type` tinyint UNSIGNED NOT NULL DEFAULT 1,
  `content_type` int UNSIGNED NOT NULL DEFAULT 1,
  `content` longtext NULL,
  `sender_nickname` varchar(100) NULL,
  `sender_face_url` varchar(500) NULL,
  `status` tinyint NOT NULL DEFAULT 1 COMMENT '0 failed, 1 sent, 2 blocked',
  `source` varchar(20) NOT NULL DEFAULT 'openim',
  `send_time` datetime NULL,
  `created_at` datetime NOT NULL DEFAULT CURRENT_TIMESTAMP,
  PRIMARY KEY (`id`),
  UNIQUE KEY `uk_client_msg_id` (`client_msg_id`),
  KEY `idx_message_sender` (`sender_im_user_id`, `send_time`),
  KEY `idx_message_recv` (`recv_im_user_id`, `send_time`),
  KEY `idx_message_group` (`group_id`, `send_time`),
  KEY `idx_message_type_time` (`content_type`, `send_time`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

CREATE TABLE IF NOT EXISTS `sensitive_words` (
  `id` bigint UNSIGNED NOT NULL AUTO_INCREMENT,
  `word` varchar(255) NOT NULL,
  `match_type` tinyint UNSIGNED NOT NULL DEFAULT 1 COMMENT '1 substring, 2 regex',
  `action` tinyint UNSIGNED NOT NULL DEFAULT 1 COMMENT '1 block, 2 record only',
  `status` tinyint(1) NOT NULL DEFAULT 1,
  `remark` varchar(255) NULL,
  `created_by` bigint UNSIGNED NULL,
  `created_at` datetime NOT NULL DEFAULT CURRENT_TIMESTAMP,
  `updated_at` datetime NOT NULL DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP,
  PRIMARY KEY (`id`),
  UNIQUE KEY `uk_sensitive_word` (`word`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

CREATE TABLE IF NOT EXISTS `user_reports` (
  `id` bigint UNSIGNED NOT NULL AUTO_INCREMENT,
  `reporter_user_id` bigint UNSIGNED NULL,
  `reporter_im_user_id` varchar(64) NOT NULL,
  `target_type` varchar(20) NOT NULL COMMENT 'user, message, group, system',
  `target_id` varchar(128) NOT NULL,
  `reason` varchar(100) NOT NULL,
  `description` varchar(1000) NULL,
  `snapshot_json` longtext NULL,
  `source` varchar(20) NOT NULL DEFAULT 'user',
  `status` tinyint UNSIGNED NOT NULL DEFAULT 0 COMMENT '0 pending, 1 processing, 2 resolved, 3 rejected',
  `admin_reply` varchar(1000) NULL,
  `handled_by` bigint UNSIGNED NULL,
  `handled_at` datetime NULL,
  `created_at` datetime NOT NULL DEFAULT CURRENT_TIMESTAMP,
  `updated_at` datetime NOT NULL DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP,
  PRIMARY KEY (`id`),
  KEY `idx_report_status` (`status`, `created_at`),
  KEY `idx_report_target` (`target_type`, `target_id`),
  KEY `idx_reporter` (`reporter_im_user_id`, `created_at`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

CREATE TABLE IF NOT EXISTS `user_presence` (
  `user_im_id` varchar(64) NOT NULL,
  `is_online` tinyint(1) NOT NULL DEFAULT 0,
  `platform_id` int NULL,
  `last_online_at` datetime NULL,
  `last_offline_at` datetime NULL,
  `updated_at` datetime NOT NULL DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP,
  PRIMARY KEY (`user_im_id`),
  KEY `idx_presence_online` (`is_online`, `updated_at`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

INSERT INTO `menus` (`name`, `path`, `icon`, `parent_id`, `is_dir`, `sort`)
VALUES ('内容安全', '/content', 'Warning', 0, 1, 4)
ON DUPLICATE KEY UPDATE `name` = VALUES(`name`), `icon` = VALUES(`icon`);
SET @content_menu_id = (SELECT `id` FROM `menus` WHERE `path` = '/content' LIMIT 1);

INSERT INTO `menus` (`name`, `path`, `icon`, `parent_id`, `is_dir`, `sort`) VALUES
  ('消息记录', '/content/messages', 'ChatDotRound', @content_menu_id, 0, 1),
  ('通话记录', '/content/calls', 'Phone', @content_menu_id, 0, 2),
  ('敏感词管理', '/content/sensitive-words', 'Filter', @content_menu_id, 0, 3),
  ('举报与反馈', '/content/reports', 'WarningFilled', @content_menu_id, 0, 4)
ON DUPLICATE KEY UPDATE `name` = VALUES(`name`), `parent_id` = VALUES(`parent_id`), `icon` = VALUES(`icon`);

SET @message_menu_id = (SELECT `id` FROM `menus` WHERE `path` = '/content/messages' LIMIT 1);
SET @call_menu_id = (SELECT `id` FROM `menus` WHERE `path` = '/content/calls' LIMIT 1);
SET @sensitive_menu_id = (SELECT `id` FROM `menus` WHERE `path` = '/content/sensitive-words' LIMIT 1);
SET @report_menu_id = (SELECT `id` FROM `menus` WHERE `path` = '/content/reports' LIMIT 1);

INSERT INTO `permissions` (`name`, `code`, `menu_id`) VALUES
  ('查看消息记录', 'content:message_view', @message_menu_id),
  ('查看通话记录', 'content:call_view', @call_menu_id),
  ('查看敏感词', 'content:sensitive_view', @sensitive_menu_id),
  ('管理敏感词', 'content:sensitive_edit', @sensitive_menu_id),
  ('查看举报反馈', 'content:report_view', @report_menu_id),
  ('处理举报反馈', 'content:report_edit', @report_menu_id)
ON DUPLICATE KEY UPDATE `name` = VALUES(`name`), `menu_id` = VALUES(`menu_id`);

INSERT IGNORE INTO `role_menus` (`role_id`, `menu_id`)
SELECT `id`, @content_menu_id FROM `roles`;
INSERT IGNORE INTO `role_menus` (`role_id`, `menu_id`)
SELECT `id`, @message_menu_id FROM `roles`;
INSERT IGNORE INTO `role_menus` (`role_id`, `menu_id`)
SELECT `id`, @call_menu_id FROM `roles`;
INSERT IGNORE INTO `role_menus` (`role_id`, `menu_id`)
SELECT `id`, @sensitive_menu_id FROM `roles`;
INSERT IGNORE INTO `role_menus` (`role_id`, `menu_id`)
SELECT `id`, @report_menu_id FROM `roles`;
