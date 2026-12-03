-- A live reaches the farm only when the host checks 推送到农场.
-- Existing rows stay off, so a broadcast does not appear there by itself.
SET @db := DATABASE();
SET @sql := IF((SELECT COUNT(*) FROM information_schema.columns WHERE table_schema=@db AND table_name='live_streams' AND column_name='push_farm')=0,
  'ALTER TABLE live_streams ADD push_farm tinyint NOT NULL DEFAULT 0', 'SELECT 1');
PREPARE s FROM @sql; EXECUTE s; DEALLOCATE PREPARE s;
SET @sql := IF((SELECT COUNT(*) FROM information_schema.columns WHERE table_schema=@db AND table_name='live_reservations' AND column_name='push_farm')=0,
  'ALTER TABLE live_reservations ADD push_farm tinyint NOT NULL DEFAULT 0', 'SELECT 1');
PREPARE s FROM @sql; EXECUTE s; DEALLOCATE PREPARE s;
