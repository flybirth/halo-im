-- Group promotion invite code support.
-- Adds a unique 6-character code to every group and backfills old rows.

SET @column_exists := (
  SELECT COUNT(*)
  FROM INFORMATION_SCHEMA.COLUMNS
  WHERE TABLE_SCHEMA = DATABASE()
    AND TABLE_NAME = 'groups'
    AND COLUMN_NAME = 'invite_code'
);

SET @add_column_sql := IF(
  @column_exists = 0,
  'ALTER TABLE `groups` ADD COLUMN `invite_code` varchar(6) NULL COMMENT ''群推广码'' AFTER `group_id`',
  'SELECT 1'
);
PREPARE add_column_stmt FROM @add_column_sql;
EXECUTE add_column_stmt;
DEALLOCATE PREPARE add_column_stmt;

DROP PROCEDURE IF EXISTS backfill_group_invite_code;
DELIMITER $$
CREATE PROCEDURE backfill_group_invite_code()
BEGIN
  DECLARE done INT DEFAULT 0;
  DECLARE target_id BIGINT UNSIGNED;
  DECLARE new_code VARCHAR(6);
  DECLARE group_cursor CURSOR FOR
    SELECT id FROM `groups` WHERE invite_code IS NULL OR invite_code = '';
  DECLARE CONTINUE HANDLER FOR NOT FOUND SET done = 1;

  OPEN group_cursor;

  group_loop: LOOP
    FETCH group_cursor INTO target_id;
    IF done = 1 THEN
      LEAVE group_loop;
    END IF;

    code_loop: LOOP
      SET new_code = UPPER(SUBSTRING(MD5(CONCAT(UUID(), RAND(), NOW(6), target_id)), 1, 6));
      IF NOT EXISTS (SELECT 1 FROM `groups` WHERE invite_code = new_code) THEN
        UPDATE `groups` SET invite_code = new_code WHERE id = target_id;
        LEAVE code_loop;
      END IF;
    END LOOP;
  END LOOP;

  CLOSE group_cursor;
END$$
DELIMITER ;

CALL backfill_group_invite_code();
DROP PROCEDURE IF EXISTS backfill_group_invite_code;

SET @index_exists := (
  SELECT COUNT(*)
  FROM INFORMATION_SCHEMA.STATISTICS
  WHERE TABLE_SCHEMA = DATABASE()
    AND TABLE_NAME = 'groups'
    AND INDEX_NAME = 'uk_groups_invite_code'
);

SET @add_index_sql := IF(
  @index_exists = 0,
  'CREATE UNIQUE INDEX `uk_groups_invite_code` ON `groups` (`invite_code`)',
  'SELECT 1'
);
PREPARE add_index_stmt FROM @add_index_sql;
EXECUTE add_index_stmt;
DEALLOCATE PREPARE add_index_stmt;
