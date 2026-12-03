SET NAMES utf8mb4;

ALTER TABLE `users`
  ADD COLUMN `ban_reason` varchar(255) NULL AFTER `status`,
  ADD COLUMN `banned_at` datetime NULL AFTER `ban_reason`,
  ADD COLUMN `banned_until` datetime NULL AFTER `banned_at`,
  ADD COLUMN `banned_by` bigint UNSIGNED NULL AFTER `banned_until`;

CREATE INDEX `idx_users_banned_until` ON `users` (`status`, `banned_until`);
