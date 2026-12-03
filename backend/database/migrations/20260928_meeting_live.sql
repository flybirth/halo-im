-- TRTC relay-to-CDN state for Tencent Cloud Fast Live playback.
SET @db := DATABASE();
SET @sql := IF((SELECT COUNT(*) FROM information_schema.columns WHERE table_schema=@db AND table_name='meetings' AND column_name='live_status')=0,
  'ALTER TABLE `meetings` ADD COLUMN `live_status` varchar(16) NOT NULL DEFAULT ''idle'' AFTER `mute_all_event`', 'SELECT 1');
PREPARE s FROM @sql; EXECUTE s; DEALLOCATE PREPARE s;
SET @sql := IF((SELECT COUNT(*) FROM information_schema.columns WHERE table_schema=@db AND table_name='meetings' AND column_name='live_stream_id')=0,
  'ALTER TABLE `meetings` ADD COLUMN `live_stream_id` varchar(128) DEFAULT NULL AFTER `live_status`', 'SELECT 1');
PREPARE s FROM @sql; EXECUTE s; DEALLOCATE PREPARE s;
SET @sql := IF((SELECT COUNT(*) FROM information_schema.columns WHERE table_schema=@db AND table_name='meetings' AND column_name='live_started_at')=0,
  'ALTER TABLE `meetings` ADD COLUMN `live_started_at` datetime DEFAULT NULL AFTER `live_stream_id`', 'SELECT 1');
PREPARE s FROM @sql; EXECUTE s; DEALLOCATE PREPARE s;
SET @sql := IF((SELECT COUNT(*) FROM information_schema.columns WHERE table_schema=@db AND table_name='meetings' AND column_name='live_stopped_at')=0,
  'ALTER TABLE `meetings` ADD COLUMN `live_stopped_at` datetime DEFAULT NULL AFTER `live_started_at`', 'SELECT 1');
PREPARE s FROM @sql; EXECUTE s; DEALLOCATE PREPARE s;
