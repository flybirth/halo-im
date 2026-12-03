-- Store group-level join and member-friend permissions in the business database.
-- Safe to run repeatedly on MySQL 8.

DELIMITER $$

DROP PROCEDURE IF EXISTS add_group_access_controls$$
CREATE PROCEDURE add_group_access_controls()
BEGIN
    IF NOT EXISTS (
        SELECT 1
        FROM information_schema.COLUMNS
        WHERE TABLE_SCHEMA = DATABASE()
          AND TABLE_NAME = 'groups'
          AND COLUMN_NAME = 'allow_member_friend_add'
    ) THEN
        ALTER TABLE `groups`
          ADD COLUMN `allow_member_friend_add` tinyint(1) NOT NULL DEFAULT 1
          COMMENT 'allow members to discover each other from group surfaces'
          AFTER `is_all_muted`;
    END IF;

    ALTER TABLE `groups`
      MODIFY COLUMN `join_approval` tinyint(1) NOT NULL DEFAULT 0
      COMMENT 'join mode 0:direct 1:approval 2:closed';
END$$

CALL add_group_access_controls()$$
DROP PROCEDURE IF EXISTS add_group_access_controls$$

DELIMITER ;
