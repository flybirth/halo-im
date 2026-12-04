export const discoverArticles = [
  {
    id: 'ecosystem-2026',
    category: '产品进展',
    title: 'Halo 发现页已开放',
    summary: '消息、社群和服务入口集中到发现页，聊天主流程保持不变。',
    date: '2026-08-09',
    readTime: '3 分钟',
    tone: 'blue',
    paragraphs: [
      'Halo 发现页已开放。公告、产品进展和服务入口会集中显示在这里，不用再从聊天记录里找。',
      '首批入口覆盖积分、群组、邀请好友、帮助中心和通话记录。后续可由运营后台调整顺序、内容和上下线状态。',
      '发现页不改变聊天体验。消息、通讯录和个人中心仍保持独立，资讯与服务统一收口到这里。',
    ],
  },
  {
    id: 'security-guide',
    category: '安全提醒',
    title: '保护账户的五个基本习惯',
    summary: '不要共享验证码、登录密码或账户验证信息，所有敏感操作都应由本人确认。',
    date: '2026-08-08',
    readTime: '4 分钟',
    tone: 'amber',
    paragraphs: [
      '任何工作人员都不会通过聊天索要验证码、登录密码，或要求远程控制您的设备。遇到类似要求时，请立即停止操作并通过官方入口反馈。',
      '为账户设置独立密码，开启可用的二次验证，并定期检查登录设备。涉及转账、提现和授权时，务必核对目标地址、金额与网络。',
      '发现页中的外部应用会标明来源，并在离开 Halo 前再次确认目标站点。',
    ],
  },
  {
    id: 'community-update',
    category: '社群动态',
    title: '更方便地管理群组',
    summary: '新的群组入口让成员、公告、权限和会话状态更容易被找到。',
    date: '2026-08-07',
    readTime: '2 分钟',
    tone: 'blue',
    paragraphs: [
      '群组是 Halo 里和朋友、同事协作的常用方式。新的入口把群资料、成员和设置放在一起，减少来回跳转。',
      '群主与管理员可以更直观地查看权限相关操作，普通成员也能快速找到公告和成员列表。',
      '后续版本会继续补充群活动和常用服务入口。',
    ],
  },
]

export function getDiscoverArticle(id) {
  return discoverArticles.find((item) => item.id === id) || discoverArticles[0]
}
