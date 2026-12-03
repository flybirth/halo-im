-- Meeting join switch + user permission applications.
INSERT INTO `meeting_configs` (`config_key`,`config_value`,`value_type`)
VALUES ('meeting_allow_join','1','bool')
ON DUPLICATE KEY UPDATE `config_key`=`config_key`;

CREATE TABLE IF NOT EXISTS `meeting_permission_applications` (
  `id` bigint unsigned NOT NULL AUTO_INCREMENT,
  `user_id` bigint unsigned NOT NULL,
  `want_start` tinyint(1) NOT NULL DEFAULT 0,
  `want_join` tinyint(1) NOT NULL DEFAULT 0,
  `want_schedule` tinyint(1) NOT NULL DEFAULT 0,
  `description` varchar(500) NOT NULL DEFAULT '',
  `status` enum('pending','approved','rejected') NOT NULL DEFAULT 'pending',
  `admin_id` bigint unsigned DEFAULT NULL,
  `admin_remark` varchar(255) DEFAULT NULL,
  `created_at` datetime NOT NULL DEFAULT CURRENT_TIMESTAMP,
  `reviewed_at` datetime DEFAULT NULL,
  PRIMARY KEY (`id`),
  KEY `idx_meeting_apply_user_status` (`user_id`,`status`),
  KEY `idx_meeting_apply_status_time` (`status`,`created_at`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;
