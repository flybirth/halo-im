/*
 Navicat Premium Data Transfer

 Source Server         : localhost
 Source Server Type    : MySQL
 Source Server Version : 80045
 Source Host           : localhost:3306
 Source Schema         : openim

 Target Server Type    : MySQL
 Target Server Version : 80045
 File Encoding         : 65001

 Date: 17/04/2026 22:28:43
*/

SET NAMES utf8mb4;
SET FOREIGN_KEY_CHECKS = 0;

-- ----------------------------
-- Table structure for admin_logs
-- ----------------------------
DROP TABLE IF EXISTS `admin_logs`;
CREATE TABLE `admin_logs`  (
  `id` bigint UNSIGNED NOT NULL AUTO_INCREMENT,
  `admin_id` bigint UNSIGNED NOT NULL COMMENT '管理员ID',
  `module` varchar(50) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci NOT NULL COMMENT '模块名',
  `action` varchar(50) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci NOT NULL COMMENT '操作名',
  `method` varchar(10) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci NOT NULL COMMENT 'HTTP方法',
  `url` varchar(255) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci NOT NULL COMMENT '请求URL',
  `params` text CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci NULL COMMENT '请求参数JSON',
  `ip` varchar(45) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci NULL DEFAULT NULL COMMENT 'IP地址',
  `created_at` datetime NOT NULL DEFAULT CURRENT_TIMESTAMP,
  PRIMARY KEY (`id`) USING BTREE,
  INDEX `idx_admin_id`(`admin_id` ASC) USING BTREE,
  INDEX `idx_module`(`module` ASC) USING BTREE,
  INDEX `idx_created_at`(`created_at` ASC) USING BTREE
) ENGINE = InnoDB AUTO_INCREMENT = 3 CHARACTER SET = utf8mb4 COLLATE = utf8mb4_0900_ai_ci ROW_FORMAT = Dynamic;

-- ----------------------------
-- Records of admin_logs
-- ----------------------------

-- ----------------------------
-- Table structure for admin_roles
-- ----------------------------
DROP TABLE IF EXISTS `admin_roles`;
CREATE TABLE `admin_roles`  (
  `id` bigint UNSIGNED NOT NULL AUTO_INCREMENT,
  `admin_id` bigint UNSIGNED NOT NULL,
  `role_id` bigint UNSIGNED NOT NULL,
  `created_at` timestamp NULL DEFAULT CURRENT_TIMESTAMP,
  PRIMARY KEY (`id`) USING BTREE,
  UNIQUE INDEX `idx_admin_role`(`admin_id` ASC, `role_id` ASC) USING BTREE,
  INDEX `fk_admin_roles_role`(`role_id` ASC) USING BTREE,
  CONSTRAINT `fk_admin_roles_admin` FOREIGN KEY (`admin_id`) REFERENCES `admins` (`id`) ON DELETE CASCADE ON UPDATE RESTRICT,
  CONSTRAINT `fk_admin_roles_role` FOREIGN KEY (`role_id`) REFERENCES `roles` (`id`) ON DELETE CASCADE ON UPDATE RESTRICT
) ENGINE = InnoDB AUTO_INCREMENT = 2 CHARACTER SET = utf8mb4 COLLATE = utf8mb4_unicode_ci ROW_FORMAT = Dynamic;

-- ----------------------------
-- Records of admin_roles
-- ----------------------------

-- ----------------------------
-- Table structure for admins
-- ----------------------------
DROP TABLE IF EXISTS `admins`;
CREATE TABLE `admins`  (
  `id` bigint UNSIGNED NOT NULL AUTO_INCREMENT,
  `username` varchar(50) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci NOT NULL COMMENT 'ç”¨æˆ·å',
  `nickname` varchar(50) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci NULL DEFAULT NULL COMMENT 'æ˜µç§°',
  `password` varchar(255) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci NOT NULL COMMENT 'å¯†ç ',
  `role` tinyint(1) NOT NULL DEFAULT 2 COMMENT 'è§’è‰² 1:è¶…çº§ç®¡ç†å‘˜ 2:æ™®é€šç®¡ç†å‘˜',
  `status` tinyint(1) NOT NULL DEFAULT 1 COMMENT 'çŠ¶æ€ 0:ç¦ç”¨ 1:æ­£å¸¸',
  `last_login_at` datetime NULL DEFAULT NULL COMMENT 'æœ€åŽç™»å½•æ—¶é—´',
  `last_login_ip` varchar(45) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci NULL DEFAULT NULL COMMENT 'æœ€åŽç™»å½•IP',
  `created_at` datetime NOT NULL DEFAULT CURRENT_TIMESTAMP,
  `updated_at` datetime NOT NULL DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP,
  PRIMARY KEY (`id`) USING BTREE,
  UNIQUE INDEX `uk_username`(`username` ASC) USING BTREE
) ENGINE = InnoDB AUTO_INCREMENT = 3 CHARACTER SET = utf8mb4 COLLATE = utf8mb4_0900_ai_ci COMMENT = 'ç®¡ç†å‘˜è¡¨' ROW_FORMAT = Dynamic;

-- ----------------------------
-- Records of admins
-- ----------------------------

-- ----------------------------
-- Table structure for call_records
-- ----------------------------
DROP TABLE IF EXISTS `call_records`;
CREATE TABLE `call_records`  (
  `id` bigint UNSIGNED NOT NULL AUTO_INCREMENT,
  `room_name` varchar(128) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci NOT NULL COMMENT 'LiveKit房间名',
  `caller_id` varchar(64) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci NOT NULL COMMENT '呼叫者用户ID',
  `caller_nickname` varchar(64) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci NULL DEFAULT NULL COMMENT '呼叫者昵称',
  `receiver_id` varchar(64) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci NOT NULL COMMENT '接收者用户ID',
  `receiver_nickname` varchar(64) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci NULL DEFAULT NULL COMMENT '接收者昵称',
  `call_type` varchar(16) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci NOT NULL COMMENT '通话类型 c100=视频 c101=语音',
  `status` tinyint(1) NOT NULL DEFAULT 0 COMMENT '状态 0:未接听 1:通话中 2:已拒绝 3:已取消 4:已完成',
  `duration` int NOT NULL DEFAULT 0 COMMENT '通话时长(秒)',
  `start_time` datetime NULL DEFAULT NULL COMMENT '接通时间',
  `end_time` datetime NULL DEFAULT NULL COMMENT '结束时间',
  `created_at` datetime NOT NULL DEFAULT CURRENT_TIMESTAMP,
  `updated_at` datetime NOT NULL DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP,
  PRIMARY KEY (`id`) USING BTREE,
  INDEX `idx_caller_id`(`caller_id` ASC) USING BTREE,
  INDEX `idx_receiver_id`(`receiver_id` ASC) USING BTREE,
  INDEX `idx_room_name`(`room_name` ASC) USING BTREE,
  INDEX `idx_created_at`(`created_at` ASC) USING BTREE
) ENGINE = InnoDB AUTO_INCREMENT = 208 CHARACTER SET = utf8mb4 COLLATE = utf8mb4_0900_ai_ci COMMENT = '通话记录表' ROW_FORMAT = Dynamic;

-- ----------------------------
-- Records of call_records
-- ----------------------------

-- ----------------------------
-- Table structure for chat_settings
-- ----------------------------
DROP TABLE IF EXISTS `chat_settings`;
CREATE TABLE `chat_settings`  (
  `id` bigint UNSIGNED NOT NULL AUTO_INCREMENT,
  `user_id` bigint UNSIGNED NOT NULL COMMENT 'ç”¨æˆ·ID',
  `chat_id` varchar(64) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci NOT NULL COMMENT 'ä¼šè¯ID',
  `chat_type` tinyint(1) NOT NULL COMMENT 'ç±»åž‹ 1:å•èŠ 2:ç¾¤èŠ',
  `is_muted` tinyint(1) NOT NULL DEFAULT 0 COMMENT 'æ˜¯å¦å…æ‰“æ‰°',
  `is_pinned` tinyint(1) NOT NULL DEFAULT 0 COMMENT 'æ˜¯å¦ç½®é¡¶',
  `background_url` varchar(255) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci NULL DEFAULT NULL COMMENT 'èŠå¤©èƒŒæ™¯',
  `updated_at` datetime NOT NULL DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP,
  PRIMARY KEY (`id`) USING BTREE,
  INDEX `idx_user_chat`(`user_id` ASC, `chat_id` ASC) USING BTREE
) ENGINE = InnoDB CHARACTER SET = utf8mb4 COLLATE = utf8mb4_0900_ai_ci COMMENT = 'èŠå¤©è®¾ç½®è¡¨' ROW_FORMAT = Dynamic;

-- ----------------------------
-- Records of chat_settings
-- ----------------------------

-- ----------------------------
-- Table structure for message_favorites
-- ----------------------------
DROP TABLE IF EXISTS `message_favorites`;
CREATE TABLE `message_favorites`  (
  `id` bigint UNSIGNED NOT NULL AUTO_INCREMENT,
  `user_id` bigint UNSIGNED NOT NULL COMMENT 'favorite owner user id',
  `source_message_id` varchar(128) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci NOT NULL COMMENT 'source message id/clientMsgID',
  `source_conversation_id` varchar(128) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci NOT NULL COMMENT 'source conversation id',
  `source_conversation_type` tinyint NOT NULL DEFAULT 1 COMMENT 'conversation type: 1 single, 3 group',
  `source_conversation_name` varchar(255) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci NOT NULL DEFAULT '' COMMENT 'source conversation name',
  `sender_id` varchar(64) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci NOT NULL DEFAULT '' COMMENT 'sender OpenIM user id',
  `sender_name` varchar(100) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci NOT NULL DEFAULT '' COMMENT 'sender name',
  `sender_face_url` varchar(512) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci NOT NULL DEFAULT '' COMMENT 'sender avatar url',
  `content_type` int NOT NULL COMMENT 'OpenIM content type',
  `content_summary` varchar(500) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci NOT NULL DEFAULT '' COMMENT 'favorite content summary',
  `message_snapshot` mediumtext CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci NOT NULL COMMENT 'message snapshot json',
  `created_at` datetime NOT NULL DEFAULT CURRENT_TIMESTAMP,
  `updated_at` datetime NOT NULL DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP,
  `deleted_at` datetime NULL DEFAULT NULL,
  PRIMARY KEY (`id`) USING BTREE,
  UNIQUE INDEX `uk_user_message`(`user_id` ASC, `source_message_id` ASC) USING BTREE,
  INDEX `idx_user_created`(`user_id` ASC, `created_at` ASC) USING BTREE,
  INDEX `idx_user_content`(`user_id` ASC, `content_type` ASC) USING BTREE,
  INDEX `idx_conversation`(`source_conversation_id` ASC) USING BTREE
) ENGINE = InnoDB CHARACTER SET = utf8mb4 COLLATE = utf8mb4_0900_ai_ci COMMENT = 'message favorites' ROW_FORMAT = Dynamic;

-- ----------------------------
-- Records of message_favorites
-- ----------------------------

-- ----------------------------
-- Table structure for openim_webhook_events
-- ----------------------------
DROP TABLE IF EXISTS `openim_webhook_events`;
CREATE TABLE `openim_webhook_events` (
  `id` bigint UNSIGNED NOT NULL AUTO_INCREMENT,
  `command` varchar(100) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci NOT NULL COMMENT 'OpenIM callback command',
  `operation_id` varchar(128) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci NOT NULL DEFAULT '' COMMENT 'OpenIM operationID header or payload field',
  `payload_hash` char(64) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci NOT NULL COMMENT 'sha256(command|payload)',
  `payload_json` mediumtext CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci NOT NULL COMMENT 'raw callback payload json',
  `status` tinyint NOT NULL DEFAULT 0 COMMENT '0 processing, 1 done, 2 failed',
  `error_msg` varchar(1000) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci NULL DEFAULT NULL,
  `processed_at` datetime NULL DEFAULT NULL,
  `created_at` datetime NOT NULL DEFAULT CURRENT_TIMESTAMP,
  `updated_at` datetime NOT NULL DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP,
  PRIMARY KEY (`id`) USING BTREE,
  UNIQUE INDEX `uk_command_payload`(`command` ASC, `payload_hash` ASC) USING BTREE,
  INDEX `idx_command_created`(`command` ASC, `created_at` ASC) USING BTREE,
  INDEX `idx_operation_id`(`operation_id` ASC) USING BTREE,
  INDEX `idx_status_created`(`status` ASC, `created_at` ASC) USING BTREE
) ENGINE = InnoDB CHARACTER SET = utf8mb4 COLLATE = utf8mb4_0900_ai_ci COMMENT = 'OpenIM webhook processing events' ROW_FORMAT = Dynamic;

-- ----------------------------
-- Records of openim_webhook_events
-- ----------------------------

-- ----------------------------
-- Table structure for user_friend_applications
-- ----------------------------
DROP TABLE IF EXISTS `user_friend_applications`;
CREATE TABLE `user_friend_applications` (
  `id` bigint UNSIGNED NOT NULL AUTO_INCREMENT,
  `from_user_id` bigint UNSIGNED NULL DEFAULT NULL COMMENT 'local applicant user id',
  `to_user_id` bigint UNSIGNED NULL DEFAULT NULL COMMENT 'local target user id',
  `from_im_user_id` varchar(64) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci NOT NULL COMMENT 'OpenIM applicant user id',
  `to_im_user_id` varchar(64) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci NOT NULL COMMENT 'OpenIM target user id',
  `req_msg` varchar(500) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci NOT NULL DEFAULT '' COMMENT 'friend request message',
  `handle_msg` varchar(500) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci NOT NULL DEFAULT '' COMMENT 'handle message',
  `handle_result` tinyint NOT NULL DEFAULT 0 COMMENT '0 pending, 1 agreed, -1 refused',
  `created_at` datetime NOT NULL DEFAULT CURRENT_TIMESTAMP,
  `updated_at` datetime NOT NULL DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP,
  PRIMARY KEY (`id`) USING BTREE,
  UNIQUE INDEX `uk_from_to`(`from_im_user_id` ASC, `to_im_user_id` ASC) USING BTREE,
  INDEX `idx_to_status`(`to_im_user_id` ASC, `handle_result` ASC) USING BTREE,
  INDEX `idx_from_status`(`from_im_user_id` ASC, `handle_result` ASC) USING BTREE
) ENGINE = InnoDB CHARACTER SET = utf8mb4 COLLATE = utf8mb4_0900_ai_ci COMMENT = 'OpenIM friend applications mirror' ROW_FORMAT = Dynamic;

-- ----------------------------
-- Records of user_friend_applications
-- ----------------------------

-- ----------------------------
-- Table structure for user_friends
-- ----------------------------
DROP TABLE IF EXISTS `user_friends`;
CREATE TABLE `user_friends` (
  `id` bigint UNSIGNED NOT NULL AUTO_INCREMENT,
  `owner_user_id` bigint UNSIGNED NULL DEFAULT NULL COMMENT 'local owner user id',
  `friend_user_id` bigint UNSIGNED NULL DEFAULT NULL COMMENT 'local friend user id',
  `owner_im_user_id` varchar(64) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci NOT NULL COMMENT 'OpenIM owner user id',
  `friend_im_user_id` varchar(64) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci NOT NULL COMMENT 'OpenIM friend user id',
  `remark` varchar(100) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci NOT NULL DEFAULT '' COMMENT 'friend remark',
  `req_msg` varchar(500) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci NOT NULL DEFAULT '' COMMENT 'source friend request message',
  `add_source` tinyint NOT NULL DEFAULT 0 COMMENT '1 apply agree, 2 import, 3 direct',
  `status` tinyint NOT NULL DEFAULT 1 COMMENT '1 active, 0 deleted',
  `created_at` datetime NOT NULL DEFAULT CURRENT_TIMESTAMP,
  `updated_at` datetime NOT NULL DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP,
  `deleted_at` datetime NULL DEFAULT NULL,
  PRIMARY KEY (`id`) USING BTREE,
  UNIQUE INDEX `uk_owner_friend`(`owner_im_user_id` ASC, `friend_im_user_id` ASC) USING BTREE,
  INDEX `idx_owner_status`(`owner_im_user_id` ASC, `status` ASC) USING BTREE,
  INDEX `idx_friend_status`(`friend_im_user_id` ASC, `status` ASC) USING BTREE
) ENGINE = InnoDB CHARACTER SET = utf8mb4 COLLATE = utf8mb4_0900_ai_ci COMMENT = 'OpenIM friends mirror' ROW_FORMAT = Dynamic;

-- ----------------------------
-- Records of user_friends
-- ----------------------------

-- ----------------------------
-- Table structure for user_blacklist
-- ----------------------------
DROP TABLE IF EXISTS `user_blacklist`;
CREATE TABLE `user_blacklist` (
  `id` bigint UNSIGNED NOT NULL AUTO_INCREMENT,
  `owner_user_id` bigint UNSIGNED NULL DEFAULT NULL COMMENT 'local owner user id',
  `black_user_id` bigint UNSIGNED NULL DEFAULT NULL COMMENT 'local blocked user id',
  `owner_im_user_id` varchar(64) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci NOT NULL COMMENT 'OpenIM owner user id',
  `black_im_user_id` varchar(64) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci NOT NULL COMMENT 'OpenIM blocked user id',
  `status` tinyint NOT NULL DEFAULT 1 COMMENT '1 active, 0 removed',
  `created_at` datetime NOT NULL DEFAULT CURRENT_TIMESTAMP,
  `updated_at` datetime NOT NULL DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP,
  `deleted_at` datetime NULL DEFAULT NULL,
  PRIMARY KEY (`id`) USING BTREE,
  UNIQUE INDEX `uk_owner_black`(`owner_im_user_id` ASC, `black_im_user_id` ASC) USING BTREE,
  INDEX `idx_owner_status`(`owner_im_user_id` ASC, `status` ASC) USING BTREE,
  INDEX `idx_black_status`(`black_im_user_id` ASC, `status` ASC) USING BTREE
) ENGINE = InnoDB CHARACTER SET = utf8mb4 COLLATE = utf8mb4_0900_ai_ci COMMENT = 'OpenIM blacklist mirror' ROW_FORMAT = Dynamic;

-- ----------------------------
-- Records of user_blacklist
-- ----------------------------

-- ----------------------------
-- Table structure for group_members
-- ----------------------------
DROP TABLE IF EXISTS `group_members`;
CREATE TABLE `group_members`  (
  `id` bigint UNSIGNED NOT NULL AUTO_INCREMENT,
  `group_id` varchar(64) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci NOT NULL COMMENT 'ç¾¤ç»„ID',
  `user_id` bigint UNSIGNED NOT NULL COMMENT 'ç”¨æˆ·ID',
  `role` tinyint(1) NOT NULL DEFAULT 3 COMMENT 'è§’è‰² 1:ç¾¤ä¸» 2:ç®¡ç†å‘˜ 3:æ™®é€šæˆå‘˜',
  `nickname` varchar(50) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci NULL DEFAULT NULL COMMENT 'ç¾¤å†…æ˜µç§°',
  `join_time` datetime NOT NULL DEFAULT CURRENT_TIMESTAMP COMMENT 'åŠ å…¥æ—¶é—´',
  `mute_until` datetime NULL DEFAULT NULL COMMENT 'ç¦è¨€æˆªæ­¢æ—¶é—´',
  PRIMARY KEY (`id`) USING BTREE,
  INDEX `idx_group_id`(`group_id` ASC) USING BTREE,
  INDEX `idx_user_id`(`user_id` ASC) USING BTREE
) ENGINE = InnoDB AUTO_INCREMENT = 6 CHARACTER SET = utf8mb4 COLLATE = utf8mb4_0900_ai_ci COMMENT = 'ç¾¤æˆå‘˜è¡¨' ROW_FORMAT = Dynamic;

-- ----------------------------
-- Records of group_members
-- ----------------------------

-- ----------------------------
-- Table structure for groups
-- ----------------------------
DROP TABLE IF EXISTS `groups`;
CREATE TABLE `groups`  (
  `id` bigint UNSIGNED NOT NULL AUTO_INCREMENT,
  `group_id` varchar(64) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci NOT NULL COMMENT 'OpenIMç¾¤ç»„ID',
  `name` varchar(100) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci NOT NULL COMMENT 'ç¾¤åç§°',
  `avatar` varchar(255) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci NULL DEFAULT NULL COMMENT 'ç¾¤å¤´åƒ',
  `owner_id` bigint UNSIGNED NOT NULL COMMENT 'ç¾¤ä¸»ID',
  `member_count` int NOT NULL DEFAULT 0 COMMENT 'æˆå‘˜æ•°é‡',
  `status` tinyint(1) NOT NULL DEFAULT 1 COMMENT 'çŠ¶æ€ 0:å·²è§£æ•£ 1:æ­£å¸¸',
  `join_approval` tinyint(1) NOT NULL DEFAULT 0 COMMENT 'join mode 0:direct 1:approval 2:closed',
  `is_all_muted` tinyint(1) NOT NULL DEFAULT 0 COMMENT '1 when normal group members are muted',
  `allow_member_friend_add` tinyint(1) NOT NULL DEFAULT 1 COMMENT 'allow members to discover each other from group surfaces',
  `announcement` text CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci NULL COMMENT 'ç¾¤å…¬å‘Š',
  `announcement_time` datetime NULL DEFAULT NULL COMMENT 'å…¬å‘Šå‘å¸ƒæ—¶é—´',
  `created_at` datetime NOT NULL DEFAULT CURRENT_TIMESTAMP,
  `updated_at` datetime NOT NULL DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP,
  PRIMARY KEY (`id`) USING BTREE,
  UNIQUE INDEX `uk_group_id`(`group_id` ASC) USING BTREE
) ENGINE = InnoDB AUTO_INCREMENT = 4 CHARACTER SET = utf8mb4 COLLATE = utf8mb4_0900_ai_ci COMMENT = 'ç¾¤ç»„è¡¨' ROW_FORMAT = Dynamic;

-- ----------------------------
-- Records of groups
-- ----------------------------

-- ----------------------------
-- Table structure for menus
-- ----------------------------
DROP TABLE IF EXISTS `menus`;
CREATE TABLE `menus`  (
  `id` bigint UNSIGNED NOT NULL AUTO_INCREMENT,
  `name` varchar(100) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci NOT NULL COMMENT '菜单名称',
  `path` varchar(255) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci NOT NULL COMMENT '路由路径',
  `icon` varchar(100) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci NULL DEFAULT NULL COMMENT '图标',
  `parent_id` bigint UNSIGNED NULL DEFAULT 0 COMMENT '父菜单ID',
  `is_dir` tinyint NULL DEFAULT 0 COMMENT '是否为目录（0=菜单，1=目录）',
  `sort` int NULL DEFAULT 0 COMMENT '排序',
  `created_at` timestamp NULL DEFAULT CURRENT_TIMESTAMP,
  `updated_at` timestamp NULL DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP,
  PRIMARY KEY (`id`) USING BTREE,
  UNIQUE INDEX `path`(`path` ASC) USING BTREE
) ENGINE = InnoDB AUTO_INCREMENT = 18 CHARACTER SET = utf8mb4 COLLATE = utf8mb4_unicode_ci ROW_FORMAT = Dynamic;

-- ----------------------------
-- Records of menus
-- ----------------------------
INSERT INTO `menus` VALUES (1, '仪表盘', '/dashboard', 'DataBoard', 0, 0, 1, '2026-04-09 09:01:42', '2026-04-09 09:01:42');
INSERT INTO `menus` VALUES (2, '用户管理', '/user', 'User', 0, 1, 2, '2026-04-09 09:01:42', '2026-04-09 09:01:42');
INSERT INTO `menus` VALUES (3, '用户列表', '/user/list', 'User', 2, 0, 2, '2026-04-09 09:01:42', '2026-04-09 09:01:42');
INSERT INTO `menus` VALUES (4, '群组管理', '/group', 'ChatLineSquare', 0, 1, 3, '2026-04-09 09:01:42', '2026-04-09 09:01:42');
INSERT INTO `menus` VALUES (5, '群组列表', '/group/list', 'ChatLineSquare', 4, 0, 3, '2026-04-09 09:01:42', '2026-04-09 09:01:42');
INSERT INTO `menus` VALUES (6, '红包管理', '/red-packet', 'Present', 0, 1, 4, '2026-04-09 09:01:42', '2026-04-09 09:01:42');
INSERT INTO `menus` VALUES (7, '红包记录', '/red-packet/list', 'Present', 6, 0, 4, '2026-04-09 09:01:42', '2026-04-09 09:01:42');
INSERT INTO `menus` VALUES (8, '红包统计', '/red-packet/stats', 'Present', 6, 0, 5, '2026-04-09 09:01:42', '2026-04-09 09:01:42');
INSERT INTO `menus` VALUES (9, '钱包管理', '/wallet', 'Wallet', 0, 1, 6, '2026-04-09 09:01:42', '2026-04-09 09:01:42');
INSERT INTO `menus` VALUES (10, '钱包列表', '/wallet/list', 'Wallet', 9, 0, 6, '2026-04-09 09:01:42', '2026-04-09 09:01:42');
INSERT INTO `menus` VALUES (11, '充值审核', '/wallet/recharge', 'Wallet', 9, 0, 7, '2026-04-09 09:01:42', '2026-04-09 09:01:42');
INSERT INTO `menus` VALUES (12, '提现审核', '/wallet/withdraw', 'Wallet', 9, 0, 8, '2026-04-09 09:01:42', '2026-04-09 09:01:42');
INSERT INTO `menus` VALUES (13, '资金统计', '/wallet/stats', 'Wallet', 9, 0, 9, '2026-04-09 09:01:42', '2026-04-09 09:01:42');
INSERT INTO `menus` VALUES (14, '系统管理', '/system', 'Setting', 0, 1, 10, '2026-04-09 09:01:42', '2026-04-09 09:01:42');
INSERT INTO `menus` VALUES (15, '系统配置', '/system/config', 'Setting', 14, 0, 10, '2026-04-09 09:01:42', '2026-04-09 09:01:42');
INSERT INTO `menus` VALUES (16, '操作日志', '/system/logs', 'Setting', 14, 0, 11, '2026-04-09 09:01:42', '2026-04-09 09:01:42');
INSERT INTO `menus` VALUES (17, '管理员管理', '/system/admins', 'Setting', 14, 0, 12, '2026-04-09 09:01:42', '2026-04-09 09:01:42');
INSERT INTO `menus` VALUES (18, '菜单权限', '/system/permissions', 'Setting', 14, 0, 13, '2026-04-09 09:01:42', '2026-04-09 09:01:42');

-- ----------------------------
-- Table structure for messages
-- ----------------------------
DROP TABLE IF EXISTS `messages`;
CREATE TABLE `messages`  (
  `id` bigint UNSIGNED NOT NULL AUTO_INCREMENT,
  `sender_id` bigint UNSIGNED NOT NULL COMMENT 'å‘é€è€…ID',
  `recv_id` bigint UNSIGNED NULL DEFAULT NULL COMMENT 'æŽ¥æ”¶è€…IDï¼ˆå•èŠï¼‰',
  `group_id` varchar(64) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci NULL DEFAULT NULL COMMENT 'ç¾¤ç»„IDï¼ˆç¾¤èŠï¼‰',
  `content` longtext CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci NOT NULL COMMENT 'æ¶ˆæ¯å†…å®¹',
  `msg_type` tinyint(1) NOT NULL COMMENT 'æ¶ˆæ¯ç±»åž‹ 1:æ–‡æœ¬ 2:çº¢åŒ…',
  `status` tinyint(1) NOT NULL DEFAULT 1 COMMENT 'çŠ¶æ€ 0:å¤±è´¥ 1:æˆåŠŸ',
  `retry_count` int NOT NULL DEFAULT 0 COMMENT 'é‡è¯•æ¬¡æ•°',
  `created_at` datetime NOT NULL DEFAULT CURRENT_TIMESTAMP,
  `updated_at` datetime NOT NULL DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP,
  PRIMARY KEY (`id`) USING BTREE,
  INDEX `idx_sender_id`(`sender_id` ASC) USING BTREE,
  INDEX `idx_status`(`status` ASC) USING BTREE
) ENGINE = InnoDB AUTO_INCREMENT = 38 CHARACTER SET = utf8mb4 COLLATE = utf8mb4_0900_ai_ci COMMENT = 'æ¶ˆæ¯è¡¨' ROW_FORMAT = Dynamic;

-- ----------------------------
-- Records of messages
-- ----------------------------

-- ----------------------------
-- Table structure for permissions
-- ----------------------------
DROP TABLE IF EXISTS `permissions`;
CREATE TABLE `permissions`  (
  `id` bigint UNSIGNED NOT NULL AUTO_INCREMENT,
  `name` varchar(100) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci NOT NULL COMMENT '权限名称',
  `code` varchar(100) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci NOT NULL COMMENT '权限代码',
  `menu_id` bigint UNSIGNED NOT NULL COMMENT '菜单ID',
  `created_at` timestamp NULL DEFAULT CURRENT_TIMESTAMP,
  PRIMARY KEY (`id`) USING BTREE,
  UNIQUE INDEX `code`(`code` ASC) USING BTREE,
  INDEX `menu_id`(`menu_id` ASC) USING BTREE,
  CONSTRAINT `permissions_ibfk_1` FOREIGN KEY (`menu_id`) REFERENCES `menus` (`id`) ON DELETE CASCADE ON UPDATE RESTRICT
) ENGINE = InnoDB AUTO_INCREMENT = 19 CHARACTER SET = utf8mb4 COLLATE = utf8mb4_unicode_ci ROW_FORMAT = Dynamic;

-- ----------------------------
-- Records of permissions
-- ----------------------------
INSERT INTO `permissions` VALUES (1, '查看', 'dashboard:view', 1, '2026-04-09 09:01:42');
INSERT INTO `permissions` VALUES (2, '查看', 'user:view', 3, '2026-04-09 09:01:42');
INSERT INTO `permissions` VALUES (3, '编辑', 'user:edit', 3, '2026-04-09 09:01:42');
INSERT INTO `permissions` VALUES (4, '删除', 'user:delete', 3, '2026-04-09 09:01:42');
INSERT INTO `permissions` VALUES (5, '查看', 'group:view', 5, '2026-04-09 09:01:42');
INSERT INTO `permissions` VALUES (6, '编辑', 'group:edit', 5, '2026-04-09 09:01:42');
INSERT INTO `permissions` VALUES (7, '查看', 'redpacket:view', 7, '2026-04-09 09:01:42');
INSERT INTO `permissions` VALUES (8, '查看', 'redpacket:stats', 8, '2026-04-09 09:01:42');
INSERT INTO `permissions` VALUES (9, '查看', 'wallet:view', 10, '2026-04-09 09:01:42');
INSERT INTO `permissions` VALUES (10, '查看', 'wallet:recharge', 11, '2026-04-09 09:01:42');
INSERT INTO `permissions` VALUES (11, '审核', 'wallet:recharge_review', 11, '2026-04-09 09:01:42');
INSERT INTO `permissions` VALUES (12, '查看', 'wallet:withdraw', 12, '2026-04-09 09:01:42');
INSERT INTO `permissions` VALUES (13, '审核', 'wallet:withdraw_review', 12, '2026-04-09 09:01:42');
INSERT INTO `permissions` VALUES (14, '查看', 'wallet:stats', 13, '2026-04-09 09:01:42');
INSERT INTO `permissions` VALUES (15, '查看', 'system:config', 15, '2026-04-09 09:01:42');
INSERT INTO `permissions` VALUES (16, '编辑', 'system:config_edit', 15, '2026-04-09 09:01:42');
INSERT INTO `permissions` VALUES (17, '查看', 'system:logs', 16, '2026-04-09 09:01:42');
INSERT INTO `permissions` VALUES (18, '查看', 'system:admins', 17, '2026-04-09 09:01:42');
INSERT INTO `permissions` VALUES (19, '编辑', 'system:admins_edit', 17, '2026-04-09 09:01:42');

-- ----------------------------
-- Table structure for red_packet_records
-- ----------------------------
DROP TABLE IF EXISTS `red_packet_records`;
CREATE TABLE `red_packet_records`  (
  `id` bigint UNSIGNED NOT NULL AUTO_INCREMENT,
  `red_packet_id` bigint UNSIGNED NOT NULL COMMENT 'çº¢åŒ…ID',
  `user_id` bigint UNSIGNED NOT NULL COMMENT 'ç”¨æˆ·ID',
  `amount` decimal(10, 2) NOT NULL COMMENT 'é¢†å–é‡‘é¢',
  `grabbed_at` datetime NOT NULL DEFAULT CURRENT_TIMESTAMP COMMENT 'é¢†å–æ—¶é—´',
  PRIMARY KEY (`id`) USING BTREE,
  UNIQUE INDEX `uk_red_packet_user`(`red_packet_id` ASC, `user_id` ASC) USING BTREE,
  INDEX `idx_red_packet_id`(`red_packet_id` ASC) USING BTREE,
  INDEX `idx_user_id`(`user_id` ASC) USING BTREE
) ENGINE = InnoDB AUTO_INCREMENT = 8 CHARACTER SET = utf8mb4 COLLATE = utf8mb4_0900_ai_ci COMMENT = 'çº¢åŒ…é¢†å–è®°å½•è¡¨' ROW_FORMAT = Dynamic;

-- ----------------------------
-- Records of red_packet_records
-- ----------------------------

-- ----------------------------
-- Table structure for red_packets
-- ----------------------------
DROP TABLE IF EXISTS `red_packets`;
CREATE TABLE `red_packets`  (
  `id` bigint UNSIGNED NOT NULL AUTO_INCREMENT,
  `sender_id` bigint UNSIGNED NOT NULL COMMENT 'å‘é€è€…ID',
  `type` tinyint(1) NOT NULL COMMENT 'ç±»åž‹ 1:å•å‘ 2:ç¾¤å‘',
  `subtype` tinyint(1) NOT NULL DEFAULT 1,
  `total_amount` decimal(10, 2) NOT NULL COMMENT 'æ€»é‡‘é¢',
  `total_count` int NOT NULL COMMENT 'çº¢åŒ…ä¸ªæ•°',
  `remain_amount` decimal(10, 2) NOT NULL COMMENT 'å‰©ä½™é‡‘é¢',
  `remain_count` int NOT NULL COMMENT 'å‰©ä½™ä¸ªæ•°',
  `chat_id` varchar(64) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci NOT NULL COMMENT 'ä¼šè¯ID',
  `recv_id` bigint UNSIGNED NULL DEFAULT NULL,
  `group_id` bigint UNSIGNED NULL DEFAULT NULL,
  `status` tinyint(1) NOT NULL DEFAULT 1 COMMENT 'çŠ¶æ€ 1:è¿›è¡Œä¸­ 2:å·²æŠ¢å®Œ 3:å·²è¿‡æœŸ',
  `expired_at` datetime NOT NULL COMMENT 'è¿‡æœŸæ—¶é—´',
  `created_at` datetime NOT NULL DEFAULT CURRENT_TIMESTAMP,
  PRIMARY KEY (`id`) USING BTREE,
  INDEX `idx_sender_id`(`sender_id` ASC) USING BTREE,
  INDEX `idx_chat_id`(`chat_id` ASC) USING BTREE
) ENGINE = InnoDB AUTO_INCREMENT = 39 CHARACTER SET = utf8mb4 COLLATE = utf8mb4_0900_ai_ci COMMENT = 'çº¢åŒ…è¡¨' ROW_FORMAT = Dynamic;

-- ----------------------------
-- Records of red_packets
-- ----------------------------

-- ----------------------------
-- Table structure for role_menus
-- ----------------------------
DROP TABLE IF EXISTS `role_menus`;
CREATE TABLE `role_menus`  (
  `id` bigint UNSIGNED NOT NULL AUTO_INCREMENT,
  `role_id` bigint UNSIGNED NOT NULL,
  `menu_id` bigint UNSIGNED NOT NULL,
  `created_at` timestamp NULL DEFAULT CURRENT_TIMESTAMP,
  PRIMARY KEY (`id`) USING BTREE,
  UNIQUE INDEX `role_menu`(`role_id` ASC, `menu_id` ASC) USING BTREE,
  INDEX `menu_id`(`menu_id` ASC) USING BTREE,
  CONSTRAINT `role_menus_ibfk_1` FOREIGN KEY (`role_id`) REFERENCES `roles` (`id`) ON DELETE CASCADE ON UPDATE RESTRICT,
  CONSTRAINT `role_menus_ibfk_2` FOREIGN KEY (`menu_id`) REFERENCES `menus` (`id`) ON DELETE CASCADE ON UPDATE RESTRICT
) ENGINE = InnoDB AUTO_INCREMENT = 64 CHARACTER SET = utf8mb4 COLLATE = utf8mb4_unicode_ci ROW_FORMAT = Dynamic;

-- ----------------------------
-- Records of role_menus
-- ----------------------------
INSERT INTO `role_menus` VALUES (1, 1, 1, '2026-04-09 09:01:42');
INSERT INTO `role_menus` VALUES (2, 1, 4, '2026-04-09 09:01:42');
INSERT INTO `role_menus` VALUES (3, 1, 5, '2026-04-09 09:01:42');
INSERT INTO `role_menus` VALUES (4, 1, 6, '2026-04-09 09:01:42');
INSERT INTO `role_menus` VALUES (5, 1, 7, '2026-04-09 09:01:42');
INSERT INTO `role_menus` VALUES (6, 1, 8, '2026-04-09 09:01:42');
INSERT INTO `role_menus` VALUES (7, 1, 14, '2026-04-09 09:01:42');
INSERT INTO `role_menus` VALUES (8, 1, 17, '2026-04-09 09:01:42');
INSERT INTO `role_menus` VALUES (9, 1, 15, '2026-04-09 09:01:42');
INSERT INTO `role_menus` VALUES (10, 1, 16, '2026-04-09 09:01:42');
INSERT INTO `role_menus` VALUES (11, 1, 18, '2026-04-09 09:01:42');
INSERT INTO `role_menus` VALUES (12, 1, 2, '2026-04-09 09:01:42');
INSERT INTO `role_menus` VALUES (13, 1, 3, '2026-04-09 09:01:42');
INSERT INTO `role_menus` VALUES (14, 1, 9, '2026-04-09 09:01:42');
INSERT INTO `role_menus` VALUES (15, 1, 10, '2026-04-09 09:01:42');
INSERT INTO `role_menus` VALUES (16, 1, 11, '2026-04-09 09:01:42');
INSERT INTO `role_menus` VALUES (17, 1, 13, '2026-04-09 09:01:42');
INSERT INTO `role_menus` VALUES (18, 1, 12, '2026-04-09 09:01:42');
INSERT INTO `role_menus` VALUES (32, 2, 1, '2026-04-09 09:01:42');
INSERT INTO `role_menus` VALUES (33, 2, 4, '2026-04-09 09:01:42');
INSERT INTO `role_menus` VALUES (34, 2, 5, '2026-04-09 09:01:42');
INSERT INTO `role_menus` VALUES (35, 2, 6, '2026-04-09 09:01:42');
INSERT INTO `role_menus` VALUES (36, 2, 7, '2026-04-09 09:01:42');
INSERT INTO `role_menus` VALUES (37, 2, 8, '2026-04-09 09:01:42');
INSERT INTO `role_menus` VALUES (38, 2, 14, '2026-04-09 09:01:42');
INSERT INTO `role_menus` VALUES (39, 2, 18, '2026-04-09 09:01:42');
INSERT INTO `role_menus` VALUES (40, 2, 2, '2026-04-09 09:01:42');
INSERT INTO `role_menus` VALUES (41, 2, 3, '2026-04-09 09:01:42');
INSERT INTO `role_menus` VALUES (42, 2, 9, '2026-04-09 09:01:42');
INSERT INTO `role_menus` VALUES (43, 2, 10, '2026-04-09 09:01:42');
INSERT INTO `role_menus` VALUES (44, 2, 11, '2026-04-09 09:01:42');
INSERT INTO `role_menus` VALUES (45, 2, 13, '2026-04-09 09:01:42');
INSERT INTO `role_menus` VALUES (46, 2, 12, '2026-04-09 09:01:42');
INSERT INTO `role_menus` VALUES (47, 3, 1, '2026-04-09 09:02:08');
INSERT INTO `role_menus` VALUES (48, 3, 4, '2026-04-09 09:02:08');
INSERT INTO `role_menus` VALUES (49, 3, 5, '2026-04-09 09:02:08');
INSERT INTO `role_menus` VALUES (50, 3, 6, '2026-04-09 09:02:08');
INSERT INTO `role_menus` VALUES (51, 3, 7, '2026-04-09 09:02:08');
INSERT INTO `role_menus` VALUES (52, 3, 8, '2026-04-09 09:02:08');
INSERT INTO `role_menus` VALUES (53, 3, 14, '2026-04-09 09:02:08');
INSERT INTO `role_menus` VALUES (54, 3, 17, '2026-04-09 09:02:08');
INSERT INTO `role_menus` VALUES (55, 3, 15, '2026-04-09 09:02:08');
INSERT INTO `role_menus` VALUES (56, 3, 16, '2026-04-09 09:02:08');
INSERT INTO `role_menus` VALUES (57, 3, 18, '2026-04-09 09:02:08');
INSERT INTO `role_menus` VALUES (58, 3, 2, '2026-04-09 09:02:08');
INSERT INTO `role_menus` VALUES (59, 3, 3, '2026-04-09 09:02:08');
INSERT INTO `role_menus` VALUES (60, 3, 9, '2026-04-09 09:02:08');
INSERT INTO `role_menus` VALUES (61, 3, 10, '2026-04-09 09:02:08');
INSERT INTO `role_menus` VALUES (62, 3, 11, '2026-04-09 09:02:08');
INSERT INTO `role_menus` VALUES (63, 3, 13, '2026-04-09 09:02:08');
INSERT INTO `role_menus` VALUES (64, 3, 12, '2026-04-09 09:02:08');

-- ----------------------------
-- Table structure for roles
-- ----------------------------
DROP TABLE IF EXISTS `roles`;
CREATE TABLE `roles`  (
  `id` bigint UNSIGNED NOT NULL AUTO_INCREMENT,
  `name` varchar(100) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci NOT NULL COMMENT '角色名称',
  `description` varchar(255) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci NULL DEFAULT NULL COMMENT '角色描述',
  `created_at` timestamp NULL DEFAULT CURRENT_TIMESTAMP,
  `updated_at` timestamp NULL DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP,
  PRIMARY KEY (`id`) USING BTREE,
  UNIQUE INDEX `name`(`name` ASC) USING BTREE
) ENGINE = InnoDB AUTO_INCREMENT = 3 CHARACTER SET = utf8mb4 COLLATE = utf8mb4_unicode_ci ROW_FORMAT = Dynamic;

-- ----------------------------
-- Records of roles
-- ----------------------------
INSERT INTO `roles` VALUES (1, '超级管理员', '拥有所有权限', '2026-04-09 09:01:42', '2026-04-09 09:01:42');
INSERT INTO `roles` VALUES (2, '普通管理员', '拥有基础管理权限', '2026-04-09 09:01:42', '2026-04-09 09:01:42');
INSERT INTO `roles` VALUES (3, 'admin', 'admin 用户角色', '2026-04-09 09:02:08', '2026-04-09 09:02:08');

-- ----------------------------
-- Table structure for system_configs
-- ----------------------------
DROP TABLE IF EXISTS `system_configs`;
CREATE TABLE `system_configs`  (
  `id` bigint UNSIGNED NOT NULL AUTO_INCREMENT,
  `key` varchar(100) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci NOT NULL,
  `value` text CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci NULL,
  `remark` varchar(255) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci NULL DEFAULT NULL,
  `updated_at` datetime NOT NULL DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP,
  PRIMARY KEY (`id`) USING BTREE,
  UNIQUE INDEX `uk_key`(`key` ASC) USING BTREE
) ENGINE = InnoDB AUTO_INCREMENT = 6 CHARACTER SET = utf8mb4 COLLATE = utf8mb4_0900_ai_ci ROW_FORMAT = Dynamic;

-- ----------------------------
-- Records of system_configs
-- ----------------------------
INSERT INTO `system_configs` VALUES (1, 'site_name', 'OpenIM管理后台', '站点名称', '2026-04-09 09:14:20');
INSERT INTO `system_configs` VALUES (2, 'red_packet_expire_hours', '24', '红包过期时间(小时)', '2026-04-09 09:14:20');
INSERT INTO `system_configs` VALUES (3, 'max_group_members', '500', '群最大成员数', '2026-04-09 09:14:20');
INSERT INTO `system_configs` VALUES (4, 'withdraw_min_amount', '10', '最低提现金额', '2026-04-09 09:14:20');
INSERT INTO `system_configs` VALUES (5, 'recharge_need_review', '0', '充值是否需要审核', '2026-04-09 09:14:20');
INSERT INTO `system_configs` VALUES (6, 'withdraw_need_review', '1', '提现是否需要审核', '2026-04-09 09:14:20');

-- ----------------------------
-- Table structure for users
-- ----------------------------
DROP TABLE IF EXISTS `users`;
CREATE TABLE `users`  (
  `id` bigint UNSIGNED NOT NULL AUTO_INCREMENT,
  `user_id` varchar(64) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci NOT NULL COMMENT 'OpenIMç”¨æˆ·ID',
  `username` varchar(50) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci NOT NULL COMMENT 'ç”¨æˆ·å',
  `email` varchar(100) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci NULL DEFAULT NULL COMMENT 'é‚®ç®±',
  `phone` varchar(20) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci NULL DEFAULT NULL COMMENT 'æ‰‹æœºå·',
  `password` varchar(255) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci NOT NULL COMMENT 'å¯†ç ',
  `avatar` varchar(255) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci NULL DEFAULT NULL COMMENT 'å¤´åƒ',
  `nickname` varchar(50) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci NULL DEFAULT NULL COMMENT 'æ˜µç§°',
  `status` tinyint(1) NOT NULL DEFAULT 1 COMMENT 'çŠ¶æ€ 0:ç¦ç”¨ 1:æ­£å¸¸',
  `created_at` datetime NOT NULL DEFAULT CURRENT_TIMESTAMP,
  `updated_at` datetime NOT NULL DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP,
  PRIMARY KEY (`id`) USING BTREE,
  UNIQUE INDEX `uk_user_id`(`user_id` ASC) USING BTREE,
  UNIQUE INDEX `uk_username`(`username` ASC) USING BTREE,
  UNIQUE INDEX `uk_email`(`email` ASC) USING BTREE,
  UNIQUE INDEX `uk_phone`(`phone` ASC) USING BTREE
) ENGINE = InnoDB AUTO_INCREMENT = 14 CHARACTER SET = utf8mb4 COLLATE = utf8mb4_0900_ai_ci COMMENT = 'ç”¨æˆ·è¡¨' ROW_FORMAT = Dynamic;

-- ----------------------------
-- Records of users
-- ----------------------------

-- ----------------------------
-- Table structure for wallet_bills
-- ----------------------------
DROP TABLE IF EXISTS `wallet_bills`;
CREATE TABLE `wallet_bills`  (
  `id` bigint UNSIGNED NOT NULL AUTO_INCREMENT,
  `user_id` bigint UNSIGNED NOT NULL COMMENT 'ç”¨æˆ·ID',
  `type` tinyint(1) NOT NULL COMMENT 'ç±»åž‹ 1:çº¢åŒ…æ”¶å…¥ 2:çº¢åŒ…æ”¯å‡º 3:å……å€¼ 4:æçŽ°',
  `amount` decimal(10, 2) NOT NULL COMMENT 'é‡‘é¢',
  `balance_after` decimal(10, 2) NOT NULL COMMENT 'æ“ä½œåŽä½™é¢',
  `related_id` bigint UNSIGNED NULL DEFAULT NULL COMMENT 'å…³è”ID',
  `remark` varchar(255) CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci NULL DEFAULT NULL COMMENT 'å¤‡æ³¨',
  `review_status` tinyint(1) NOT NULL DEFAULT 1 COMMENT 'å®¡æ ¸çŠ¶æ€ 0:å¾…å®¡æ ¸ 1:å·²é€šè¿‡ 2:å·²æ‹’ç»',
  `created_at` datetime NOT NULL DEFAULT CURRENT_TIMESTAMP,
  PRIMARY KEY (`id`) USING BTREE,
  INDEX `idx_user_id`(`user_id` ASC) USING BTREE,
  INDEX `idx_type`(`type` ASC) USING BTREE
) ENGINE = InnoDB AUTO_INCREMENT = 4 CHARACTER SET = utf8mb4 COLLATE = utf8mb4_0900_ai_ci COMMENT = 'é’±åŒ…è´¦å•è¡¨' ROW_FORMAT = Dynamic;

-- ----------------------------
-- Records of wallet_bills
-- ----------------------------

-- ----------------------------
-- Table structure for wallets
-- ----------------------------
DROP TABLE IF EXISTS `wallets`;
CREATE TABLE `wallets`  (
  `id` bigint UNSIGNED NOT NULL AUTO_INCREMENT,
  `user_id` bigint UNSIGNED NOT NULL COMMENT 'ç”¨æˆ·ID',
  `balance` decimal(10, 2) NOT NULL DEFAULT 0.00 COMMENT 'ä½™é¢',
  `frozen_amount` decimal(10, 2) NOT NULL DEFAULT 0.00 COMMENT 'å†»ç»“é‡‘é¢',
  `total_recharge` decimal(10, 2) NOT NULL DEFAULT 0.00 COMMENT 'ç´¯è®¡å……å€¼',
  `total_withdraw` decimal(10, 2) NOT NULL DEFAULT 0.00 COMMENT 'ç´¯è®¡æçŽ°',
  `updated_at` datetime NOT NULL DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP,
  PRIMARY KEY (`id`) USING BTREE,
  UNIQUE INDEX `uk_user_id`(`user_id` ASC) USING BTREE
) ENGINE = InnoDB AUTO_INCREMENT = 13 CHARACTER SET = utf8mb4 COLLATE = utf8mb4_0900_ai_ci COMMENT = 'é’±åŒ…è¡¨' ROW_FORMAT = Dynamic;

-- ----------------------------
-- Records of wallets
-- ----------------------------

SET FOREIGN_KEY_CHECKS = 1;

-- 第三方登录：users 表新增 third_uid 字段
ALTER TABLE `users` ADD COLUMN `third_uid` varchar(128) NULL DEFAULT NULL COMMENT '第三方系统用户ID' AFTER `user_id`;
ALTER TABLE `users` ADD UNIQUE INDEX `uk_third_uid`(`third_uid` ASC);


insert into `system_configs` (id, `key`, `value`, `remark`) values (7,'third_sync_ip_whitelist','127.0.0.1','用户同步白名单');

CREATE TABLE third_sync_tasks (
  id bigint UNSIGNED AUTO_INCREMENT PRIMARY KEY,
  third_uid varchar(128) NOT NULL,
  email varchar(100) NOT NULL,
  status tinyint DEFAULT 0 COMMENT '0:pending 1:completed 2:failed',
  error_msg varchar(255) NULL,
  created_at datetime DEFAULT CURRENT_TIMESTAMP,
  updated_at datetime DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP
);


ALTER TABLE `users` ADD COLUMN `third_parent_uid` varchar(128) NULL DEFAULT NULL COMMENT '第三方系统用户父ID' AFTER `third_uid`;

ALTER TABLE `third_sync_tasks` ADD COLUMN `avatar` varchar(128) NULL DEFAULT NULL COMMENT '用户头像' AFTER `third_uid`;
ALTER TABLE `third_sync_tasks` ADD COLUMN `third_parent_uid` varchar(128) NULL DEFAULT NULL COMMENT '第三方系统用户父ID' AFTER `avatar`;




