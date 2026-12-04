-- One row per viewer stays after they leave, so a room can report UV and PV.
-- visits counts a return after the online window. Heartbeats only move last_seen_at.
SET @db := DATABASE();
SET @sql := IF((SELECT COUNT(*) FROM information_schema.columns WHERE table_schema=@db AND table_name='live_viewers' AND column_name='visits')=0,
  'ALTER TABLE `live_viewers` ADD COLUMN `visits` int unsigned NOT NULL DEFAULT 1 AFTER `last_seen_at`', 'SELECT 1');
PREPARE s FROM @sql; EXECUTE s; DEALLOCATE PREPARE s;
SET @sql := IF((SELECT COUNT(*) FROM information_schema.columns WHERE table_schema=@db AND table_name='live_viewers' AND column_name='first_seen_at')=0,
  'ALTER TABLE `live_viewers` ADD COLUMN `first_seen_at` datetime DEFAULT NULL AFTER `visits`', 'SELECT 1');
PREPARE s FROM @sql; EXECUTE s; DEALLOCATE PREPARE s;
UPDATE `live_viewers` SET `first_seen_at` = `last_seen_at` WHERE `first_seen_at` IS NULL;
