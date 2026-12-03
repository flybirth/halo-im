-- Realtime event/permission compatibility migration.
-- The mode columns are nullable so an old row can be interpreted as:
-- 0 -> disabled, 1 -> enabled, NULL -> system.
SET @db := DATABASE();

SET @sql := IF((SELECT COUNT(*) FROM information_schema.columns WHERE table_schema=@db AND table_name='meeting_user_permissions' AND column_name='can_start_mode')=0,
 'ALTER TABLE `meeting_user_permissions` ADD COLUMN `can_start_mode` enum(''disabled'',''system'',''enabled'') DEFAULT NULL AFTER `can_start`', 'SELECT 1');
PREPARE s FROM @sql; EXECUTE s; DEALLOCATE PREPARE s;
SET @sql := IF((SELECT COUNT(*) FROM information_schema.columns WHERE table_schema=@db AND table_name='meeting_user_permissions' AND column_name='can_schedule_mode')=0,
 'ALTER TABLE `meeting_user_permissions` ADD COLUMN `can_schedule_mode` enum(''disabled'',''system'',''enabled'') DEFAULT NULL AFTER `can_schedule`', 'SELECT 1');
PREPARE s FROM @sql; EXECUTE s; DEALLOCATE PREPARE s;
SET @sql := IF((SELECT COUNT(*) FROM information_schema.columns WHERE table_schema=@db AND table_name='meeting_user_permissions' AND column_name='can_join_mode')=0,
 'ALTER TABLE `meeting_user_permissions` ADD COLUMN `can_join_mode` enum(''disabled'',''system'',''enabled'') DEFAULT NULL AFTER `can_join`', 'SELECT 1');
PREPARE s FROM @sql; EXECUTE s; DEALLOCATE PREPARE s;
SET @sql := IF((SELECT COUNT(*) FROM information_schema.columns WHERE table_schema=@db AND table_name='meeting_user_permissions' AND column_name='can_invite_mode')=0,
 'ALTER TABLE `meeting_user_permissions` ADD COLUMN `can_invite_mode` enum(''disabled'',''system'',''enabled'') DEFAULT NULL AFTER `can_invite`', 'SELECT 1');
PREPARE s FROM @sql; EXECUTE s; DEALLOCATE PREPARE s;
SET @sql := IF((SELECT COUNT(*) FROM information_schema.columns WHERE table_schema=@db AND table_name='meeting_user_permissions' AND column_name='can_manage_mode')=0,
 'ALTER TABLE `meeting_user_permissions` ADD COLUMN `can_manage_mode` enum(''disabled'',''system'',''enabled'') DEFAULT NULL AFTER `can_manage`', 'SELECT 1');
PREPARE s FROM @sql; EXECUTE s; DEALLOCATE PREPARE s;
SET @sql := IF((SELECT COUNT(*) FROM information_schema.columns WHERE table_schema=@db AND table_name='meeting_user_permissions' AND column_name='can_share_screen_mode')=0,
 'ALTER TABLE `meeting_user_permissions` ADD COLUMN `can_share_screen_mode` enum(''disabled'',''system'',''enabled'') DEFAULT NULL AFTER `can_share_screen`', 'SELECT 1');
PREPARE s FROM @sql; EXECUTE s; DEALLOCATE PREPARE s;
