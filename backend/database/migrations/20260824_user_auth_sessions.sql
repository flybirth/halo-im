CREATE TABLE IF NOT EXISTS `user_auth_sessions` (
  `id` varchar(32) NOT NULL,
  `user_id` bigint unsigned NOT NULL,
  `device_id` varchar(128) NOT NULL DEFAULT '',
  `platform_id` tinyint unsigned NOT NULL DEFAULT 5,
  `refresh_token_hash` char(64) NOT NULL,
  `previous_refresh_token_hash` char(64) DEFAULT NULL,
  `token_version` int unsigned NOT NULL DEFAULT 0,
  `expires_at` datetime NOT NULL,
  `last_used_at` datetime NOT NULL,
  `ip` varchar(64) NOT NULL DEFAULT '',
  `user_agent` varchar(500) NOT NULL DEFAULT '',
  `revoked_at` datetime DEFAULT NULL,
  `created_at` datetime NOT NULL,
  `updated_at` datetime NOT NULL,
  PRIMARY KEY (`id`),
  UNIQUE KEY `uniq_user_auth_refresh_hash` (`refresh_token_hash`),
  KEY `idx_user_auth_user_active` (`user_id`,`revoked_at`,`expires_at`),
  KEY `idx_user_auth_device` (`user_id`,`device_id`,`platform_id`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci COMMENT='用户长期登录刷新会话';

DELIMITER $$
DROP PROCEDURE IF EXISTS ensure_user_auth_session_rotation_columns$$
CREATE PROCEDURE ensure_user_auth_session_rotation_columns()
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM information_schema.columns
    WHERE table_schema = DATABASE()
      AND table_name = 'user_auth_sessions'
      AND column_name = 'previous_refresh_token_hash'
  ) THEN
    ALTER TABLE `user_auth_sessions`
      ADD COLUMN `previous_refresh_token_hash` char(64) DEFAULT NULL AFTER `refresh_token_hash`;
  END IF;
END$$
CALL ensure_user_auth_session_rotation_columns()$$
DROP PROCEDURE IF EXISTS ensure_user_auth_session_rotation_columns$$
DELIMITER ;
