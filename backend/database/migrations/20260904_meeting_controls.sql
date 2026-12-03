-- Host-control event cursor for meeting-wide mute notifications.
SET @has_mute_all_event := (
  SELECT COUNT(*) FROM information_schema.columns
  WHERE table_schema = DATABASE() AND table_name = 'meetings' AND column_name = 'mute_all_event'
);
SET @add_mute_all_event_sql := IF(
  @has_mute_all_event = 0,
  'ALTER TABLE `meetings` ADD COLUMN `mute_all_event` bigint unsigned NOT NULL DEFAULT 0 AFTER `screen_share_event`',
  'SELECT 1'
);
PREPARE add_mute_all_event_stmt FROM @add_mute_all_event_sql;
EXECUTE add_mute_all_event_stmt;
DEALLOCATE PREPARE add_mute_all_event_stmt;
