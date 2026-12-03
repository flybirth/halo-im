-- Invalidate all previously issued business JWTs after password changes.
-- Safe to run repeatedly on MySQL 8.

DELIMITER $$

DROP PROCEDURE IF EXISTS add_user_token_version$$
CREATE PROCEDURE add_user_token_version()
BEGIN
    IF NOT EXISTS (
        SELECT 1
        FROM information_schema.COLUMNS
        WHERE TABLE_SCHEMA = DATABASE()
          AND TABLE_NAME = 'users'
          AND COLUMN_NAME = 'token_version'
    ) THEN
        ALTER TABLE `users`
          ADD COLUMN `token_version` int UNSIGNED NOT NULL DEFAULT 0
          COMMENT 'incremented to revoke previously issued business JWTs'
          AFTER `password`;
    END IF;
END$$

CALL add_user_token_version()$$
DROP PROCEDURE IF EXISTS add_user_token_version$$

DELIMITER ;
