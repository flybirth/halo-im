-- Account identity, invitation, password reset and privacy settings.
-- Safe to run repeatedly on MySQL 8.

DELIMITER $$

DROP PROCEDURE IF EXISTS add_column_if_missing$$
CREATE PROCEDURE add_column_if_missing(
    IN p_table VARCHAR(64),
    IN p_column VARCHAR(64),
    IN p_definition TEXT
)
BEGIN
    IF NOT EXISTS (
        SELECT 1
        FROM information_schema.COLUMNS
        WHERE TABLE_SCHEMA = DATABASE()
          AND TABLE_NAME = p_table
          AND COLUMN_NAME = p_column
    ) THEN
        SET @ddl = CONCAT('ALTER TABLE `', p_table, '` ADD COLUMN `', p_column, '` ', p_definition);
        PREPARE stmt FROM @ddl;
        EXECUTE stmt;
        DEALLOCATE PREPARE stmt;
    END IF;
END$$

DROP PROCEDURE IF EXISTS add_index_if_missing$$
CREATE PROCEDURE add_index_if_missing(
    IN p_table VARCHAR(64),
    IN p_index VARCHAR(64),
    IN p_definition TEXT
)
BEGIN
    IF NOT EXISTS (
        SELECT 1
        FROM information_schema.STATISTICS
        WHERE TABLE_SCHEMA = DATABASE()
          AND TABLE_NAME = p_table
          AND INDEX_NAME = p_index
    ) THEN
        SET @ddl = CONCAT('ALTER TABLE `', p_table, '` ADD ', p_definition);
        PREPARE stmt FROM @ddl;
        EXECUTE stmt;
        DEALLOCATE PREPARE stmt;
    END IF;
END$$

CALL add_column_if_missing('users', 'registration_no', "varchar(20) NULL COMMENT 'public registration number' AFTER `user_id`")$$
CALL add_column_if_missing('users', 'invite_code', "varchar(16) NULL COMMENT 'personal invitation code' AFTER `registration_no`")$$
CALL add_column_if_missing('users', 'inviter_id', "bigint UNSIGNED NULL COMMENT 'inviting user database id' AFTER `invite_code`")$$
CALL add_column_if_missing('users', 'gender', "tinyint UNSIGNED NOT NULL DEFAULT 0 COMMENT '0 unknown, 1 male, 2 female' AFTER `nickname`")$$
CALL add_column_if_missing('users', 'signature', "varchar(255) NULL COMMENT 'personal signature' AFTER `gender`")$$
CALL add_column_if_missing('users', 'birthday', "date NULL COMMENT 'birthday' AFTER `signature`")$$

CALL add_index_if_missing('users', 'uk_registration_no', 'UNIQUE INDEX `uk_registration_no` (`registration_no`)')$$
CALL add_index_if_missing('users', 'uk_invite_code', 'UNIQUE INDEX `uk_invite_code` (`invite_code`)')$$
CALL add_index_if_missing('users', 'idx_inviter_id', 'INDEX `idx_inviter_id` (`inviter_id`)')$$

DROP PROCEDURE IF EXISTS add_column_if_missing$$
DROP PROCEDURE IF EXISTS add_index_if_missing$$

DELIMITER ;

CREATE TABLE IF NOT EXISTS `user_privacy_settings` (
  `id` bigint UNSIGNED NOT NULL AUTO_INCREMENT,
  `user_id` bigint UNSIGNED NOT NULL,
  `online_visibility` tinyint UNSIGNED NOT NULL DEFAULT 0 COMMENT '0 everyone, 1 friends, 2 nobody',
  `group_invite_permission` tinyint UNSIGNED NOT NULL DEFAULT 1 COMMENT '0 everyone, 1 friends, 2 nobody',
  `allow_group_friend_add` tinyint(1) NOT NULL DEFAULT 1 COMMENT 'allow users in same group to add friend',
  `created_at` datetime NOT NULL DEFAULT CURRENT_TIMESTAMP,
  `updated_at` datetime NOT NULL DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP,
  PRIMARY KEY (`id`),
  UNIQUE KEY `uk_user_privacy_user_id` (`user_id`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

CREATE TABLE IF NOT EXISTS `user_invitations` (
  `id` bigint UNSIGNED NOT NULL AUTO_INCREMENT,
  `inviter_id` bigint UNSIGNED NOT NULL,
  `invitee_id` bigint UNSIGNED NOT NULL,
  `invite_code` varchar(16) NOT NULL,
  `created_at` datetime NOT NULL DEFAULT CURRENT_TIMESTAMP,
  PRIMARY KEY (`id`),
  UNIQUE KEY `uk_invitee_id` (`invitee_id`),
  KEY `idx_inviter_id` (`inviter_id`),
  KEY `idx_invite_code` (`invite_code`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

CREATE TABLE IF NOT EXISTS `password_reset_codes` (
  `id` bigint UNSIGNED NOT NULL AUTO_INCREMENT,
  `user_id` bigint UNSIGNED NOT NULL,
  `account` varchar(100) NOT NULL,
  `channel` varchar(16) NOT NULL,
  `code_hash` varchar(255) NOT NULL,
  `attempts` tinyint UNSIGNED NOT NULL DEFAULT 0,
  `expires_at` datetime NOT NULL,
  `used_at` datetime NULL,
  `created_at` datetime NOT NULL DEFAULT CURRENT_TIMESTAMP,
  PRIMARY KEY (`id`),
  KEY `idx_reset_user_created` (`user_id`, `created_at`),
  KEY `idx_reset_account_created` (`account`, `created_at`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

CREATE TABLE IF NOT EXISTS `user_feedback` (
  `id` bigint UNSIGNED NOT NULL AUTO_INCREMENT,
  `user_id` bigint UNSIGNED NOT NULL,
  `content` varchar(1000) NOT NULL,
  `app_version` varchar(32) NULL,
  `device_info` varchar(500) NULL,
  `status` tinyint UNSIGNED NOT NULL DEFAULT 0 COMMENT '0 pending, 1 processing, 2 resolved',
  `admin_reply` varchar(1000) NULL,
  `created_at` datetime NOT NULL DEFAULT CURRENT_TIMESTAMP,
  `updated_at` datetime NOT NULL DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP,
  PRIMARY KEY (`id`),
  KEY `idx_feedback_user` (`user_id`),
  KEY `idx_feedback_status` (`status`, `created_at`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

UPDATE `users`
SET `registration_no` = CONCAT('10', LPAD(`id`, 8, '0'))
WHERE `registration_no` IS NULL OR `registration_no` = '';

UPDATE `users`
SET `invite_code` = CONCAT('IM', LPAD(UPPER(HEX(`id`)), 6, '0'))
WHERE `invite_code` IS NULL OR `invite_code` = '';

INSERT INTO `user_privacy_settings`
  (`user_id`, `online_visibility`, `group_invite_permission`, `allow_group_friend_add`, `created_at`, `updated_at`)
SELECT `id`, 0, 1, 1, NOW(), NOW()
FROM `users`
ON DUPLICATE KEY UPDATE `user_id` = VALUES(`user_id`);

INSERT INTO `system_configs` (`key`, `value`, `remark`)
VALUES ('registration_invite_required', '0', 'Require invitation at registration')
ON DUPLICATE KEY UPDATE `key` = VALUES(`key`);
