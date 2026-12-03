-- Host presence for auto-stopping abandoned live streams.
SET @db := DATABASE();
SET @sql := IF((SELECT COUNT(*) FROM information_schema.columns WHERE table_schema=@db AND table_name='live_streams' AND column_name='host_last_seen_at')=0,
  'ALTER TABLE live_streams ADD host_last_seen_at datetime DEFAULT NULL', 'SELECT 1');
PREPARE s FROM @sql; EXECUTE s; DEALLOCATE PREPARE s;
UPDATE live_streams SET host_last_seen_at = NOW() WHERE status IN ('starting','live') AND host_last_seen_at IS NULL;
