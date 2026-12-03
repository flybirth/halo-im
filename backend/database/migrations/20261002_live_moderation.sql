-- Idempotent upgrade. Existing direct-join seats must apply again.
SET @db := DATABASE();
SET @sql := IF((SELECT COUNT(*) FROM information_schema.columns WHERE table_schema=@db AND table_name='live_cohosts' AND column_name='status')=0,
 'ALTER TABLE live_cohosts ADD status varchar(16) NOT NULL DEFAULT ''revoked'', ADD reviewed_at datetime DEFAULT NULL, ADD screen_status varchar(16) NOT NULL DEFAULT ''none'', ADD screen_requested_at datetime DEFAULT NULL', 'SELECT 1');
PREPARE s FROM @sql; EXECUTE s; DEALLOCATE PREPARE s;
SET @sql := IF((SELECT COUNT(*) FROM information_schema.columns WHERE table_schema=@db AND table_name='live_streams' AND column_name='screen_presenter_id')=0,
 'ALTER TABLE live_streams ADD screen_presenter_id varchar(128) NOT NULL DEFAULT ''''', 'SELECT 1');
PREPARE s FROM @sql; EXECUTE s; DEALLOCATE PREPARE s;
