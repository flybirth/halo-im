# OpenIM PHP 后端项目

## 项目说明

基于 ThinkPHP 6.1 开发的 OpenIM 即时通讯系统后端 API。

## 环境要求

- PHP >= 7.2.5
- MySQL >= 5.7（推荐 8.0）
- Redis >= 5.0（推荐 7.0）
- Composer
- PHP cURL、SimpleXML 扩展

## 安装步骤

### 1. 安装依赖

```bash
composer install
```

### 2. 配置环境

复制 `.env.example` 为 `.env` 并修改配置：

```bash
cp .env.example .env
```

修改数据库和 Redis 配置。

### 3. 导入数据库

```bash
mysql -u root -p openim < database/openim.sql
mysql -u root -p openim < database/migrations/20260806_group_mute_controls.sql
mysql -u root -p openim < database/migrations/20260814_remove_wallet_red_packet_admin_surfaces.sql
mysql -u root -p openim < database/migrations/20260814_remove_external_business_metadata.sql
mysql -u root -p openim < database/migrations/20260814_discover_news_feed.sql
mysql -u root -p openim < database/migrations/20260903_meetings.sql
mysql -u root -p openim < database/migrations/20260904_meeting_controls.sql
mysql -u root -p openim < database/migrations/20260907_meeting_discussion.sql
mysql -u root -p openim < database/migrations/20260909_meeting_participant_display_name.sql
mysql -u root -p openim < database/migrations/20260911_meeting_realtime_permissions.sql
```

已有数据库不会自动执行 Docker 初始化脚本，需手动执行上述迁移。`20260806_group_mute_controls.sql` 为全员禁言补充业务库状态字段；两个 `20260814_remove_*` 文件只清理已停用功能的后台元数据；`20260814_discover_news_feed.sql` 新增资讯及采集状态表，并把药草小院应用图更新为发现页资讯卡片图片。

会议房间由服务端 `expires_at` 控制生命周期。生产 Compose 会运行
`meeting-expiry-scheduler`，每 15 秒执行一次 `php think meeting:expire`：
创建人离开不会结束房间，只有创建人明确结束、后台解散或到期 Worker
才会把房间标记为结束/过期并清理在线参会记录。手动部署时可使用：

```bash
php think meeting:expire
```

### 4. 启动服务

```bash
php think run
```

## 区块链资讯采集

采集命令为：

```bash
php think discover:sync-news
```

默认来源为 CoinDesk、Cointelegraph 和 Decrypt。系统只保存 RSS 提供的标题、摘要、来源、发布时间、缩略图地址和原文链接，不复制新闻全文；原文地址还会按来源域名白名单校验。

Compose 中的 `discover-news-scheduler` 每天执行一次，三个来源各取最新 3 篇，合并后页面展示最新 8 篇。单个来源失败不影响其他来源或发现页已有内容；多实例通过 MySQL 锁及原文地址哈希去重。

## 项目结构

```
openim-php-backend/
├── app/                    # 应用目录
│   ├── controller/        # 控制器
│   ├── model/            # 模型
│   ├── middleware/       # 中间件
│   └── service/          # 服务层
├── config/                # 配置文件
├── database/             # 数据库文件
├── public/               # 入口文件
└── route/                # 路由定义
```

## 数据库表

- users - 用户表
- groups - 群组表
- group_members - 群成员表
- chat_settings - 聊天设置表
- admins - 管理员表

## 运行

```bash
php think run
```
