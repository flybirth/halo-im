-- Dynamic meeting defaults, per-user authorizations and scheduled meeting fields.
CREATE TABLE IF NOT EXISTS `meeting_configs` (
  `id` bigint unsigned NOT NULL AUTO_INCREMENT,
  `config_key` varchar(80) NOT NULL,
  `config_value` varchar(255) NOT NULL,
  `value_type` varchar(20) NOT NULL DEFAULT 'string',
  `updated_by` bigint unsigned DEFAULT NULL,
  `created_at` datetime NOT NULL DEFAULT CURRENT_TIMESTAMP,
  `updated_at` datetime NOT NULL DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP,
  PRIMARY KEY (`id`), UNIQUE KEY `uk_meeting_config_key` (`config_key`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;
INSERT INTO `meeting_configs` (`config_key`,`config_value`,`value_type`) VALUES
 ('meeting_default_max_participants','20','int'),
 ('meeting_default_duration_minutes','120','int'),
 ('meeting_max_duration_minutes','1440','int'),
 ('meeting_advance_minutes','15','int'),
 ('meeting_allow_quick','1','bool'),
 ('meeting_allow_schedule','1','bool'),
 ('meeting_allow_early_join','0','bool')
ON DUPLICATE KEY UPDATE `config_key`=`config_key`;

CREATE TABLE IF NOT EXISTS `meeting_user_permissions` (
  `id` bigint unsigned NOT NULL AUTO_INCREMENT,
  `user_id` bigint unsigned NOT NULL,
  `can_start` tinyint(1) NOT NULL DEFAULT 1,
  `can_schedule` tinyint(1) NOT NULL DEFAULT 1,
  `can_join` tinyint(1) NOT NULL DEFAULT 1,
  `can_invite` tinyint(1) NOT NULL DEFAULT 1,
  `can_manage` tinyint(1) NOT NULL DEFAULT 0,
  `can_share_screen` tinyint(1) NOT NULL DEFAULT 1,
  `max_participants` smallint unsigned DEFAULT NULL,
  `max_duration_minutes` int unsigned DEFAULT NULL,
  `updated_by` bigint unsigned DEFAULT NULL,
  `created_at` datetime NOT NULL DEFAULT CURRENT_TIMESTAMP,
  `updated_at` datetime NOT NULL DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP,
  PRIMARY KEY (`id`), UNIQUE KEY `uk_meeting_user_permission` (`user_id`), KEY `idx_meeting_perm_updated` (`updated_at`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;
ALTER TABLE `meeting_user_permissions` MODIFY COLUMN `can_schedule` tinyint(1) NOT NULL DEFAULT 1;

SET @db := DATABASE();
SET @sql := IF((SELECT COUNT(*) FROM information_schema.columns WHERE table_schema=@db AND table_name='meetings' AND column_name='scheduled_start_at')=0, 'ALTER TABLE `meetings` ADD COLUMN `scheduled_start_at` datetime DEFAULT NULL AFTER `expires_at`', 'SELECT 1'); PREPARE s FROM @sql; EXECUTE s; DEALLOCATE PREPARE s;
SET @sql := IF((SELECT COUNT(*) FROM information_schema.columns WHERE table_schema=@db AND table_name='meetings' AND column_name='scheduled_duration_minutes')=0, 'ALTER TABLE `meetings` ADD COLUMN `scheduled_duration_minutes` int unsigned DEFAULT NULL AFTER `scheduled_start_at`', 'SELECT 1'); PREPARE s FROM @sql; EXECUTE s; DEALLOCATE PREPARE s;
SET @sql := IF((SELECT COUNT(*) FROM information_schema.columns WHERE table_schema=@db AND table_name='meetings' AND column_name='cancelled_at')=0, 'ALTER TABLE `meetings` ADD COLUMN `cancelled_at` datetime DEFAULT NULL AFTER `ended_at`', 'SELECT 1'); PREPARE s FROM @sql; EXECUTE s; DEALLOCATE PREPARE s;
SET @sql := IF((SELECT COUNT(*) FROM information_schema.columns WHERE table_schema=@db AND table_name='meetings' AND column_name='created_mode')=0, 'ALTER TABLE `meetings` ADD COLUMN `created_mode` enum(''quick'',''scheduled'') NOT NULL DEFAULT ''quick'' AFTER `meeting_type`', 'SELECT 1'); PREPARE s FROM @sql; EXECUTE s; DEALLOCATE PREPARE s;
SET @sql := IF((SELECT COUNT(*) FROM information_schema.columns WHERE table_schema=@db AND table_name='meetings' AND column_name='effective_max_participants')=0, 'ALTER TABLE `meetings` ADD COLUMN `effective_max_participants` smallint unsigned DEFAULT NULL AFTER `max_participants`', 'SELECT 1'); PREPARE s FROM @sql; EXECUTE s; DEALLOCATE PREPARE s;
SET @sql := IF((SELECT COUNT(*) FROM information_schema.columns WHERE table_schema=@db AND table_name='meetings' AND column_name='effective_duration_minutes')=0, 'ALTER TABLE `meetings` ADD COLUMN `effective_duration_minutes` int unsigned DEFAULT NULL AFTER `effective_max_participants`', 'SELECT 1'); PREPARE s FROM @sql; EXECUTE s; DEALLOCATE PREPARE s;
SET @sql := IF((SELECT COUNT(*) FROM information_schema.columns WHERE table_schema=@db AND table_name='meetings' AND column_name='status')=1, 'ALTER TABLE `meetings` MODIFY COLUMN `status` enum(''scheduled'',''created'',''active'',''ended'',''cancelled'',''expired'') NOT NULL DEFAULT ''created''', 'SELECT 1'); PREPARE s FROM @sql; EXECUTE s; DEALLOCATE PREPARE s;
SET @sql := IF((SELECT COUNT(*) FROM information_schema.statistics WHERE table_schema=@db AND table_name='meetings' AND index_name='idx_meetings_schedule')=0, 'ALTER TABLE `meetings` ADD KEY `idx_meetings_schedule` (`status`,`scheduled_start_at`)', 'SELECT 1'); PREPARE s FROM @sql; EXECUTE s; DEALLOCATE PREPARE s;
