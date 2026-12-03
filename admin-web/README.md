# LINKX 管理中心

独立的 Vue 3 管理后台，访问路径为 `/admin-web/`。它复用现有 PHP 管理 API，不保存 OpenIM 管理 Token、APNs 私钥、数据库密码或完整设备 Token。

## 本地开发

```bash
npm install
npm run dev
```

开发服务器会把 `/admin/api` 代理到 `http://127.0.0.1:5781`。生产构建：

```bash
npm run lint
npm run build
```

构建产物位于 `admin-web/dist`。构建脚本会把产品字体和正式 Logo 一并复制到产物中，不依赖外部字体 CDN。

## 上线顺序

1. 先执行 `backend/database/migrations/20260823_admin_console.sql`。
2. 再发布 PHP 后端。
3. 构建并发布 `admin-web/dist`。
4. 确认 `/admin-web/`、`/admin/api/auth/profile` 和 `/admin/api/operations/health` 可访问。

已有数据库必须手动执行迁移；MySQL 的 `/docker-entrypoint-initdb.d` 只会在空数据卷首次初始化时执行。Docker 新环境已在 `deploy/compose.prod.yml` 中按依赖顺序挂载相关迁移。

## 安全说明

- 管理员 Token 只保存于当前浏览器标签页的 `sessionStorage`。
- 连续登录失败会触发账号锁定与 IP 频率限制。
- 密码至少 10 位，并同时包含字母和数字。
- 封禁、下线、禁言、解散、邀请码启停、版本发布等操作由后端动作权限独立校验。
- 所有写操作记录目标、原因、成功状态、业务码、耗时、IP 和 User-Agent，并过滤密码、Token 与密钥。
