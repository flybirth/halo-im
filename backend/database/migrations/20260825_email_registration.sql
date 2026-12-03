-- Email-only registration and verification-code storage.
-- Safe to run repeatedly on MySQL 8.

CREATE TABLE IF NOT EXISTS `email_verification_codes` (
  `id` bigint UNSIGNED NOT NULL AUTO_INCREMENT,
  `email` varchar(100) NOT NULL,
  `purpose` varchar(32) NOT NULL,
  `code_hash` varchar(255) NOT NULL,
  `attempts` tinyint UNSIGNED NOT NULL DEFAULT 0,
  `request_ip` varchar(45) NULL,
  `expires_at` datetime NOT NULL,
  `used_at` datetime NULL,
  `created_at` datetime NOT NULL DEFAULT CURRENT_TIMESTAMP,
  PRIMARY KEY (`id`),
  KEY `idx_email_verification_email` (`email`, `purpose`, `created_at`),
  KEY `idx_email_verification_ip` (`request_ip`, `purpose`, `created_at`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

INSERT INTO `system_configs` (`key`, `value`, `remark`)
VALUES ('registration_invite_required', '0', '注册时是否必须填写邀请码：0否，1是')
ON DUPLICATE KEY UPDATE
  `value` = VALUES(`value`),
  `remark` = VALUES(`remark`);
