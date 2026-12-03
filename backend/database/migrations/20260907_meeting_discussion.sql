-- Persistent text discussion messages for meeting rooms.
CREATE TABLE IF NOT EXISTS `meeting_discussion_messages` (
  `id` bigint unsigned NOT NULL AUTO_INCREMENT,
  `meeting_id` bigint unsigned NOT NULL,
  `user_id` varchar(64) NOT NULL,
  `content` varchar(500) NOT NULL,
  `created_at` datetime NOT NULL,
  PRIMARY KEY (`id`),
  KEY `idx_meeting_discussion_meeting_id` (`meeting_id`,`id`),
  CONSTRAINT `fk_meeting_discussion_meeting` FOREIGN KEY (`meeting_id`) REFERENCES `meetings` (`id`) ON DELETE CASCADE
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;
