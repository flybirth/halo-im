-- Track desktop co-hosts separately from passive viewers. A stale row is
-- reclaimed after two minutes, so closing a browser cannot exhaust the cap.
SET @db := DATABASE();
SET @sql := IF((SELECT COUNT(*) FROM information_schema.tables WHERE table_schema=@db AND table_name='live_cohosts')=0,
  'CREATE TABLE `live_cohosts` (`id` bigint unsigned NOT NULL AUTO_INCREMENT, `stream_id` varchar(128) NOT NULL, `user_id` varchar(128) NOT NULL, `created_at` datetime NOT NULL, `last_seen_at` datetime NOT NULL, `left_at` datetime DEFAULT NULL, PRIMARY KEY (`id`), UNIQUE KEY `uk_live_cohost_stream_user` (`stream_id`,`user_id`), KEY `idx_live_cohost_stream_state` (`stream_id`,`left_at`,`last_seen_at`)) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4', 'SELECT 1');
PREPARE s FROM @sql; EXECUTE s; DEALLOCATE PREPARE s;
