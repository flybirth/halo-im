-- Meeting rooms and participant audit records for meeting-code based calls.
CREATE TABLE IF NOT EXISTS `meetings` (
  `id` bigint unsigned NOT NULL AUTO_INCREMENT,
  `meeting_code` varchar(9) NOT NULL,
  `title` varchar(120) NOT NULL DEFAULT '',
  `creator_id` varchar(64) NOT NULL,
  `meeting_type` enum('audio','video') NOT NULL DEFAULT 'video',
  `room_name` varchar(128) NOT NULL,
  `password_hash` varchar(255) DEFAULT NULL,
  `status` enum('created','active','ended','expired') NOT NULL DEFAULT 'created',
  `max_participants` smallint unsigned NOT NULL DEFAULT 20,
  `expires_at` datetime NOT NULL,
  `started_at` datetime DEFAULT NULL,
  `ended_at` datetime DEFAULT NULL,
  `screen_share_user_id` varchar(64) DEFAULT NULL,
  `screen_share_started_at` datetime DEFAULT NULL,
  `screen_share_event` bigint unsigned NOT NULL DEFAULT 0,
  `created_at` datetime NOT NULL,
  `updated_at` datetime NOT NULL,
  PRIMARY KEY (`id`),
  UNIQUE KEY `uk_meetings_code` (`meeting_code`),
  UNIQUE KEY `uk_meetings_room` (`room_name`),
  KEY `idx_meetings_creator` (`creator_id`),
  KEY `idx_meetings_status_expiry` (`status`,`expires_at`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

CREATE TABLE IF NOT EXISTS `meeting_participants` (
  `id` bigint unsigned NOT NULL AUTO_INCREMENT,
  `meeting_id` bigint unsigned NOT NULL,
  `user_id` varchar(64) NOT NULL,
  `role` enum('host','participant') NOT NULL DEFAULT 'participant',
  `status` enum('invited','joining','joined','left','removed','join_failed') NOT NULL DEFAULT 'joining',
  `joined_at` datetime DEFAULT NULL,
  `left_at` datetime DEFAULT NULL,
  `last_heartbeat_at` datetime DEFAULT NULL,
  `removed_at` datetime DEFAULT NULL,
  `created_at` datetime NOT NULL,
  `updated_at` datetime NOT NULL,
  PRIMARY KEY (`id`),
  UNIQUE KEY `uk_meeting_participant` (`meeting_id`,`user_id`),
  KEY `idx_meeting_participant_status` (`meeting_id`,`status`),
  CONSTRAINT `fk_meeting_participant_meeting` FOREIGN KEY (`meeting_id`) REFERENCES `meetings` (`id`) ON DELETE CASCADE
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;
