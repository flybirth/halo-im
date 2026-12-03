-- Independent LINKX Live chat messages.
SET @db := DATABASE();
SET @sql := IF((SELECT COUNT(*) FROM information_schema.tables WHERE table_schema=@db AND table_name='live_chat_messages')=0,
  'CREATE TABLE `live_chat_messages` (`id` bigint unsigned NOT NULL AUTO_INCREMENT, `stream_id` varchar(128) NOT NULL, `user_id` varchar(128) NOT NULL, `content` varchar(500) NOT NULL, `created_at` datetime NOT NULL, PRIMARY KEY (`id`), KEY `idx_live_chat_stream_id` (`stream_id`,`id`), KEY `idx_live_chat_user_id` (`user_id`)) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4',
  'SELECT 1');
PREPARE s FROM @sql; EXECUTE s; DEALLOCATE PREPARE s;
