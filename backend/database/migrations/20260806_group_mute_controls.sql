-- Store the OpenIM whole-group mute state in the business database.
-- Safe to run repeatedly on MySQL 8.

DELIMITER $$

DROP PROCEDURE IF EXISTS add_group_mute_state$$
CREATE PROCEDURE add_group_mute_state()
BEGIN
    IF NOT EXISTS (
        SELECT 1
        FROM information_schema.COLUMNS
        WHERE TABLE_SCHEMA = DATABASE()
          AND TABLE_NAME = 'groups'
          AND COLUMN_NAME = 'is_all_muted'
    ) THEN
        ALTER TABLE `groups`
          ADD COLUMN `is_all_muted` tinyint(1) NOT NULL DEFAULT 0
          COMMENT '1 when normal group members are muted'
          AFTER `join_approval`;
    END IF;
END$$

CALL add_group_mute_state()$$
DROP PROCEDURE IF EXISTS add_group_mute_state$$

DELIMITER ;
