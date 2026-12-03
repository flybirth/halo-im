-- A reservation is a preview. It is not a live room and must not use
-- live_streams.status=starting, which the heartbeat expiry would reclaim.
SET @db := DATABASE();
SET @sql := IF((SELECT COUNT(*) FROM information_schema.tables WHERE table_schema=@db AND table_name='live_reservations')=0,
  'CREATE TABLE `live_reservations` (`id` bigint unsigned NOT NULL AUTO_INCREMENT, `creator_id` varchar(128) NOT NULL, `title` varchar(120) NOT NULL DEFAULT '''', `starts_at` datetime NOT NULL, `status` varchar(16) NOT NULL DEFAULT ''scheduled'', `stream_id` varchar(128) DEFAULT NULL, `reminded_at` datetime DEFAULT NULL, `started_notified_at` datetime DEFAULT NULL, `created_at` datetime NOT NULL, `updated_at` datetime NOT NULL, PRIMARY KEY (`id`), KEY `idx_live_res_creator_status` (`creator_id`,`status`), KEY `idx_live_res_status_start` (`status`,`starts_at`)) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4', 'SELECT 1');
PREPARE s FROM @sql; EXECUTE s; DEALLOCATE PREPARE s;
SET @sql := IF((SELECT COUNT(*) FROM information_schema.tables WHERE table_schema=@db AND table_name='live_reservation_subscribers')=0,
  'CREATE TABLE `live_reservation_subscribers` (`id` bigint unsigned NOT NULL AUTO_INCREMENT, `reservation_id` bigint unsigned NOT NULL, `user_id` varchar(128) NOT NULL, `created_at` datetime NOT NULL, PRIMARY KEY (`id`), UNIQUE KEY `uk_live_res_sub` (`reservation_id`,`user_id`), KEY `idx_live_res_sub_user` (`user_id`,`reservation_id`)) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4', 'SELECT 1');
PREPARE s FROM @sql; EXECUTE s; DEALLOCATE PREPARE s;
