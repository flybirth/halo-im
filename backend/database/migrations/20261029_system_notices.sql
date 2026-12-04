-- Pinned system notices. Rows stay after a live ends; phase carries the status.
SET @db := DATABASE();
SET @sql := IF((SELECT COUNT(*) FROM information_schema.tables WHERE table_schema=@db AND table_name='system_notices')=0,
  'CREATE TABLE `system_notices` (`id` bigint unsigned NOT NULL AUTO_INCREMENT, `kind` varchar(32) NOT NULL DEFAULT ''live'', `title` varchar(120) NOT NULL DEFAULT '''', `body` varchar(200) NOT NULL DEFAULT '''', `stream_id` varchar(128) DEFAULT NULL, `reservation_id` bigint unsigned DEFAULT NULL, `phase` varchar(16) NOT NULL DEFAULT ''scheduled'', `status` varchar(16) NOT NULL DEFAULT ''active'', `created_at` datetime NOT NULL, `updated_at` datetime NOT NULL, PRIMARY KEY (`id`), KEY `idx_system_notice_status` (`status`,`id`), KEY `idx_system_notice_stream` (`stream_id`,`status`), KEY `idx_system_notice_reservation` (`reservation_id`)) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4', 'SELECT 1');
PREPARE s FROM @sql; EXECUTE s; DEALLOCATE PREPARE s;

SET @phase_exists := (SELECT COUNT(*) FROM information_schema.COLUMNS WHERE TABLE_SCHEMA=@db AND TABLE_NAME='system_notices' AND COLUMN_NAME='phase');
SET @phase_sql := IF(@phase_exists=0, 'ALTER TABLE `system_notices` ADD COLUMN `phase` varchar(16) NOT NULL DEFAULT ''scheduled'' AFTER `stream_id`', 'SELECT 1');
PREPARE s FROM @phase_sql; EXECUTE s; DEALLOCATE PREPARE s;

SET @reservation_exists := (SELECT COUNT(*) FROM information_schema.COLUMNS WHERE TABLE_SCHEMA=@db AND TABLE_NAME='system_notices' AND COLUMN_NAME='reservation_id');
SET @reservation_sql := IF(@reservation_exists=0, 'ALTER TABLE `system_notices` ADD COLUMN `reservation_id` bigint unsigned DEFAULT NULL AFTER `stream_id`', 'SELECT 1');
PREPARE s FROM @reservation_sql; EXECUTE s; DEALLOCATE PREPARE s;
