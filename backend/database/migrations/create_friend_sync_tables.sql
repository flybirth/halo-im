CREATE TABLE IF NOT EXISTS `user_friend_applications` (
  `id` bigint UNSIGNED NOT NULL AUTO_INCREMENT,
  `from_user_id` bigint UNSIGNED NULL DEFAULT NULL COMMENT 'local applicant user id',
  `to_user_id` bigint UNSIGNED NULL DEFAULT NULL COMMENT 'local target user id',
  `from_im_user_id` varchar(64) NOT NULL COMMENT 'OpenIM applicant user id',
  `to_im_user_id` varchar(64) NOT NULL COMMENT 'OpenIM target user id',
  `req_msg` varchar(500) NOT NULL DEFAULT '' COMMENT 'friend request message',
  `handle_msg` varchar(500) NOT NULL DEFAULT '' COMMENT 'handle message',
  `handle_result` tinyint NOT NULL DEFAULT 0 COMMENT '0 pending, 1 agreed, -1 refused',
  `created_at` datetime NOT NULL DEFAULT CURRENT_TIMESTAMP,
  `updated_at` datetime NOT NULL DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP,
  PRIMARY KEY (`id`),
  UNIQUE KEY `uk_from_to` (`from_im_user_id`, `to_im_user_id`),
  KEY `idx_to_status` (`to_im_user_id`, `handle_result`),
  KEY `idx_from_status` (`from_im_user_id`, `handle_result`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci COMMENT='OpenIM friend applications mirror';

CREATE TABLE IF NOT EXISTS `user_friends` (
  `id` bigint UNSIGNED NOT NULL AUTO_INCREMENT,
  `owner_user_id` bigint UNSIGNED NULL DEFAULT NULL COMMENT 'local owner user id',
  `friend_user_id` bigint UNSIGNED NULL DEFAULT NULL COMMENT 'local friend user id',
  `owner_im_user_id` varchar(64) NOT NULL COMMENT 'OpenIM owner user id',
  `friend_im_user_id` varchar(64) NOT NULL COMMENT 'OpenIM friend user id',
  `remark` varchar(100) NOT NULL DEFAULT '' COMMENT 'friend remark',
  `req_msg` varchar(500) NOT NULL DEFAULT '' COMMENT 'source friend request message',
  `add_source` tinyint NOT NULL DEFAULT 0 COMMENT '1 apply agree, 2 import, 3 direct',
  `status` tinyint NOT NULL DEFAULT 1 COMMENT '1 active, 0 deleted',
  `created_at` datetime NOT NULL DEFAULT CURRENT_TIMESTAMP,
  `updated_at` datetime NOT NULL DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP,
  `deleted_at` datetime NULL DEFAULT NULL,
  PRIMARY KEY (`id`),
  UNIQUE KEY `uk_owner_friend` (`owner_im_user_id`, `friend_im_user_id`),
  KEY `idx_owner_status` (`owner_im_user_id`, `status`),
  KEY `idx_friend_status` (`friend_im_user_id`, `status`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci COMMENT='OpenIM friends mirror';

CREATE TABLE IF NOT EXISTS `user_blacklist` (
  `id` bigint UNSIGNED NOT NULL AUTO_INCREMENT,
  `owner_user_id` bigint UNSIGNED NULL DEFAULT NULL COMMENT 'local owner user id',
  `black_user_id` bigint UNSIGNED NULL DEFAULT NULL COMMENT 'local blocked user id',
  `owner_im_user_id` varchar(64) NOT NULL COMMENT 'OpenIM owner user id',
  `black_im_user_id` varchar(64) NOT NULL COMMENT 'OpenIM blocked user id',
  `status` tinyint NOT NULL DEFAULT 1 COMMENT '1 active, 0 removed',
  `created_at` datetime NOT NULL DEFAULT CURRENT_TIMESTAMP,
  `updated_at` datetime NOT NULL DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP,
  `deleted_at` datetime NULL DEFAULT NULL,
  PRIMARY KEY (`id`),
  UNIQUE KEY `uk_owner_black` (`owner_im_user_id`, `black_im_user_id`),
  KEY `idx_owner_status` (`owner_im_user_id`, `status`),
  KEY `idx_black_status` (`black_im_user_id`, `status`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci COMMENT='OpenIM blacklist mirror';
