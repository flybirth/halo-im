-- Update system config remarks to Chinese.
-- This script only changes the remark column. Existing config values are kept on duplicate keys.

INSERT INTO `system_configs` (`key`, `value`, `remark`)
VALUES
  ('third_order_credit_rate', '1', '第三方订单授信比例'),
  ('third_order_red_packet_rate', '1', '第三方订单公群红包比例'),
  ('public_credit_red_packet_interval_minutes', '5', '公群授信红包聚合间隔分钟数'),
  ('public_credit_red_packet_sender_id', '', '发送公群授信红包消息的本地用户ID'),
  ('withdraw_min_amount', '10', '最低提现金额'),
  ('third_aes_key', '', '第三方登录AES-256-CBC密钥Base64'),
  ('third_aes_iv', '', '第三方登录AES-256-CBC向量Base64'),
  ('openim_friend_uid', '', '第三方用户自动添加的OpenIM好友ID，多个用英文逗号分隔'),
  ('third_public_group_id', 'public_notice2', '第三方用户公群ID'),
  ('third_public_group_name', 'Public Notice', '第三方用户公群名称'),
  ('third_public_group_owner_id', '14', '第三方用户公群群主本地用户ID'),
  ('third_order_sync_url', 'https://t.lokhnews.top/sapi/order/payList', '第三方订单同步接口地址'),
  ('third_order_date_param', 'ymd', '第三方订单同步日期参数名'),
  ('third_order_sync_token', '', '第三方订单同步Bearer Token，为空表示不传'),
  ('third_order_mock_json', '', '第三方订单同步本地测试Mock JSON'),
  ('third_order_page_size', '500', '第三方订单同步每页记录数'),
  ('third_order_red_packet_mode', 'single', '第三方订单红包处理模式：single单订单延迟处理，aggregate旧聚合窗口处理'),
  ('third_order_red_packet_due_limit', '100', '每次扫描到期第三方订单红包任务数量上限'),
  ('third_order_sync_delay_days', '2', '默认同步多少天前的第三方订单'),
  ('third_order_red_packet_delay_seconds', '0', '测试用红包延迟秒数，0表示按延迟天数计算'),
  ('third_order_red_packet_delay_days', '2', '按订单支付时间延迟发放公群红包的天数'),
  ('third_partner_member_credit_rate', '1', '合作商户订单用户授信比例'),
  ('third_partner_merchant_credit_rate', '0.2', '合作商户订单商户授信比例'),
  ('third_partner_red_packet_rate', '0.1', '合作商户订单公群红包比例'),
  ('third_normal_member_credit_rate', '0.2', '普通订单用户授信比例'),
  ('third_normal_red_packet_rate', '0.05', '普通订单公群红包比例'),
  ('third_order_agent_credit_rate', '0.05', '第三方订单代理授信比例'),
  ('third_withdraw_url', '', '第三方提现转账接口地址，POST JSON包含uid、balance、flowId')
ON DUPLICATE KEY UPDATE `remark` = VALUES(`remark`);
