-- Allow each participant to choose a meeting-local display name.
SET @db_name = DATABASE();
SET @sql = (
  SELECT IF(
    EXISTS(
      SELECT 1 FROM INFORMATION_SCHEMA.COLUMNS
      WHERE TABLE_SCHEMA=@db_name AND TABLE_NAME='meeting_participants' AND COLUMN_NAME='display_name'
    ),
    'SELECT 1',
    'ALTER TABLE meeting_participants ADD COLUMN display_name varchar(80) DEFAULT NULL COMMENT ''会议内显示名称'' AFTER user_id'
  )
);
PREPARE stmt FROM @sql;
EXECUTE stmt;
DEALLOCATE PREPARE stmt;
