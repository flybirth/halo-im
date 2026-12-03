-- Audience presence for the host online count. A viewer stays online while
-- last_seen_at is inside the status-poll window. The creator is not stored.
SET @db := DATABASE();
SET @sql := IF((SELECT COUNT(*) FROM information_schema.tables WHERE table_schema=@db AND table_name='live_viewers')=0,
  'CREATE TABLE `live_viewers` (`id` bigint unsigned NOT NULL AUTO_INCREMENT, `stream_id` varchar(128) NOT NULL, `user_id` varchar(128) NOT NULL, `last_seen_at` datetime NOT NULL, PRIMARY KEY (`id`), UNIQUE KEY `uk_live_viewer_stream_user` (`stream_id`,`user_id`), KEY `idx_live_viewer_seen` (`stream_id`,`last_seen_at`)) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4', 'SELECT 1');
PREPARE s FROM @sql; EXECUTE s; DEALLOCATE PREPARE s;
