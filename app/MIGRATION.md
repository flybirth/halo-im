# LINKX Flutter 全量迁移清单与证据

更新：2026-10-19。只改 App 前端；旧客户端、后端、数据库、接口、账号策略
及第三方服务契约不变。2026-10-19 用户另行授权测试服 TRTC 运行配置更新及会议预约
路由完整匹配修复，接口与数据库结构不变，见下。
**尚未全部完成，不是可替换正式版的成品。**

## 本次 mobile-only 发布边界（2026-10-20）

本次只发布 Flutter 移动端源码与云端编译配置，不包含尚未单独发布的 PC/旧前端
改动。依赖这些改动的跨客户端 inventory 快照、检查工具及本机 preview 包装脚本
保留在本地，不随本次源码提交。本文此前的测试次数、安装包和检查结果属于历史
本机证据，不代表本次 clean clone 或 Codemagic 已运行通过。

跨客户端兼容验证仍为 **OPEN 发布门槛**，须在匹配的 PC/旧前端代码与检查工具
单独发布后完成，并保留真实收发、通知及音视频等验收要求；不为通过此次构建而
修改旧断言或刷新 inventory 降低范围。当前可运行的验证命令见 `README.md`。

Codemagic 切换为仓库根 `codemagic.yaml` 的 YAML 配置，选择 `main` 分支与
`linkx-ios-compile-check` 工作流后手动执行。它只在云端 Mac 编译真实 iOS
simulator Runner/扩展，不签署分发包、不生成可装到 iPhone 的 IPA、不启动应用、
不发布 TestFlight/App Store。iOS 测试线路启动保护仍保留。只有实际构建日志才是
编译证据；绿灯不等于登录、APNs、CallKit、投屏、真机兼容性或跨端验收。

## 当前完整范围与状态

“已写入”不等于真机或跨端验收。详细业务条目见 `PARITY.md`。

| 模块 | 已写入代码 | 还需完成/验收 |
| --- | --- | --- |
| 启动、线路、登录 | 原 S3 JSON、缓存及可用性选择；登录/注册/验证码/找回密码；安全凭据、并发刷新；退出接口失败仍本机退出，IM 恢复/退出/新登录串行与代际校验 | 真机弱网、线路切换、真实注册/账号切换及踢下线 |
| 会话和聊天 | 列表、未读角标、置顶/免打扰、草稿、时间/@提示、分页；会话多选、批量已读/删除（确认及部分失败保留）；文本/图片/文件/语音/视频、回复/转发/撤回/删除、收藏、搜索定位；群阅读详情、管理员撤回及新鲜角色校验；原生 SDK 附件上传进度、ACK 前保持发送中、重试清理旧进度与账号隔离 | 真机弱网重试、真实群历史；新旧互发全部类型 |
| 兼容消息 | 旧24个表情、@成员/@所有人、会议/直播卡片、通话记录、收到的名片/合并/位置消息、系统提示 | 真机卡片导航、删除消息定位、复杂通知；不把旧版没有的发送入口当必做功能 |
| 好友 | 列表/搜索、申请与同意/拒绝、资料、备注、删除、黑名单、群来源隐私、客服限制 | 双账号状态同步及隐私边界回归 |
| 群组 | 创建/加入/邀请/六位邀请码；群头像/名称/公告；成员分页、角色、管理员、禁言、群主转让、退群/解散；审批前重新核对待处理状态与当前账号 | 真实双账号审批并发、成员统计及 owner/admin/member 操作矩阵 |
| 我的/内容 | 头像/昵称/签名/性别/生日；密码/隐私/反馈；收藏定位与转发；邀请统计/趋势/记录；发现/文章/内置浏览器；本账号已上传生成附件清理、退出清理（保留相册/原文件/IM数据库） | 真实上传、历史数据、法律/帮助配置、浏览器回跳 |
| 语音/视频通话 | 原接口、显式接听、超时/取消/拒绝/挂断、TRTC原生预览/订阅、摄像头/麦克风/扬声器、收起、状态恢复、安卓后台通话与前台铃声；旧信令快速同步、挂断失败只重试挂断；静音/保持/中断状态分离 | 真实音频中断、蓝牙/耳机、完整信令时序、国内安卓↔海外iPhone单向视频回归 |
| 备用媒体线路 | 仅原永久地区错误请求旧fallback；校验批准/epoch/node/serverURL/token；接入原自建LiveKit；禁止普通网络错误切线及回退旧凭据；安卓MediaProjection及iOS ReplayKit投屏路径 | 原节点实际互通、双方迁移与重连、真实投屏画面 |
| 会议 | 权限申请、创建/加入/预约/修改/取消/开始、记录、成员/讨论、主持人静音/踢出/结束、TRTC及原LiveKit；进入前占用媒体、延迟入会清理、退出释放本人投屏、500条讨论去重；投屏全屏及旧iOS screen_主/辅流兼容 | 真实多端会议、后台退出/系统停止录屏、签名后的ReplayKit与主持人撤销回归 |
| 直播 | 列表/ID进入、观看、聊天、全屏、状态/断流恢复；避免轮询和签名轮换重建正常播放器；Android原生播放器HLS失败时可尝试原FLV地址，iOS保持旧HLS路径；窄屏/横屏 | 真机HLS/Android FLV、长时间观看；保留旧手机观看/PC开播连麦边界 |
| 安卓通知 | 原自建WSS、认证/心跳/重连/ACK、通知权限/频道、前台服务、来电过期、冷启动等待登录/SDK、注销 | 厂商后台/锁屏/重启/断网及实际送达；系统强行停止不能保证到达 |
| iOS普通通知 | 原Bundle ID、APNs注册、原push/bind、token轮换/环境校验、前台抑制重复、点击缓存/冷启动、注销/原SDK清理、旧提示音 | Mac编译/原团队分发签名及两台iPhone送达；取得token不等于送达 |
| iOS来电/投屏 | 原PushKit/CallKit绑定、冷启动事件队列、显式接听/挂断、系统铃声、保持/静音/音频激活、前台3秒租约；原标识ReplayKit扩展/App Group与过期授权检查 | **Windows未编译Swift/IPA：仍需原团队Mac签名、锁屏/冷启动/中断/跨应用投屏真机验收** |
| 发布/升级 | 独立工程、原图标、三套本地字体、开发APK构建脚本 | IPA、Android安装、全部跨端回归；Flutter发布/升级渠道及正式签名 |

## 本次用户已确定的 iOS 方式

- Halo iOS 使用独立包名 `top.haloim.app`，不复用 LINKX 的 `linkx.im.main`、描述文件或 APNs topic。
- Android仍为独立包 `buzz.linkx.linkx_flutter`。相同账号同时登录仍受旧后台策略约束。
- iOS使用Ad Hoc/TestFlight分发签名；开发沙盒token不会写入原正式APNs槽位。
- Windows不能执行Xcode签名。**未生成IPA，未证明APNs送达或双向视频正常**。
  尚无连接的Android真机，没有安装/真机互通通过记录。

## 0.3.13 会议与直播交互重做

- 本轮只改 Flutter 展示与交互；无新增后端接口、服务配置、第三方依赖或正式服部署。
  沿用独立测试包 `buzz.linkx.linkx_flutter.test`，版本 `0.3.13+16`，显示名 `linkx`。
- 会议首页保留加入、快速开会、预约三个入口；当前页内进行中的会议前置，预约按时间排序，
  往期会议折叠。参与记录和权限/申请记录移入次级入口；分页、下拉刷新和失败保留仍在。
  当前页排序不是跨分页的全量最近会议查询。
- 会议卡片只保留邀请、进入/开始；会议号旁可复制，修改/取消在更多菜单并保留二次确认。
  分享统一为“发送给好友或群 / 复制邀请信息”；选动作前不读取剪贴板、不发消息。
  邀请面板期间切换账号会拒绝旧操作，原好友/群确认、发送契约与显式重试不变。
- 主持人从预约卡片开始会议先进入准备页，确认摄像头选项后才申请权限、连接媒体；
  打开准备页或切换选项均不会 POST 或调用原生媒体。普通加入继续支持显式粘贴完整邀请。
- 会中采用深色画面、轻量底栏和白底讨论；竖屏拖动调整讨论高度/收起，横屏侧栏，
  草稿保留。原生舞台元素保持，减少动态效果设置生效；双击离开只弹一个确认。
- 直播列表改为节目卡片，观看以画面为主、讨论可收起，底部只保留讨论/邀请；
  保留全屏、暂停、重连与原手机观看/电脑版开播连麦边界。未新增手机推流。
- 最终源码回归：Flutter **546 项通过、1 项 Windows 符号链接权限测试跳过**；
  analyze 零问题；38 项原生源码检查、39 页面/103 HTTP/61 SDK 契约检查通过。
  包括 320px、200% 字号、键盘、分享关闭顺序、换号隔离、媒体视图稳定性。
  `test/goldens/meeting-journey-*.png`、`meeting-discussion-*.png`、
  `live-watch-*.png`、`session-*.png` 均为离线 fixture，不是真实媒体画面。
- 直播实际推流仍按用户要求等云配置完成；本轮未证明跨端媒体、iOS 编译签名、
  厂商推送或全机型无闪退，也不消除既有正式服文件首次失败的未定根因。
- ARM64 / x64 Profile APK 均成功构建，开发签名 v2 校验通过；versionCode 16，
  minSdk 24 / targetSdk 36。桌面副本与 build/preview 原件 SHA-256 一致：
  ARM64 `868e39eed756d7deee5897e5daacf9354673919e81c8cf9dd112e88daa27228b`；
  x64 `9f35c4f45edc263dde91050a6a6e7eee2d81e4dbdd6b94ff6e31aa7418964d05`。
- 2026-10-19 约香港时间 15:17–15:19，最终 x64 包覆盖安装 API35 模拟器成功，A 账号保留，
  原生产路由 Flutter 包未替换。真实点击验证首页、往期折叠、复制会议号中文反馈、
  显式粘贴正确预填、预约表单、更多菜单、直播列表及返回；未保存新预约、未发送消息、
  未请求摄像头/麦克风、未进入直播画面。该新进程 AndroidRuntime:E / flutter:E 为 0 行。
  设备证据：`build/preview/linkx-meeting-{home,copy,entry,schedule}-0313.png`、
  `build/preview/linkx-live-center-0313.png`。这些只证明上述本次模拟器检查，不保证无闪退。
  `build/preview/test-0313-final.log` 是全量测试结果；两个 build-0313 日志是最终构建记录。

## 0.3.12 独立测试环境与协作交互

- 用户授权切换测试服调试；仅测试服 PHP 容器的 TRTC AppID/key 更新，AppID 为
  `1600164287`。真实 call/initiate 返回的 UserSig 已在内存中以新 key 验签，随后
  call/end 结束合成测试呼叫；未加入媒体，不能作为双向通话验收。其他容器未重建，
  正式服未访问或发布，未更改业务接口、数据库结构、旧客户端或第三方服务契约。
- `config/test-routing.json` 固定 `https://test.linkx.buzz`；Android 包名
  `buzz.linkx.linkx_flutter.test`，显示名仍为 `linkx`，版本 `0.3.12+15`。
  Gradle 与 Dart 使用同一构建参数选择环境；原生产路由 App 的登录、IM 数据库、
  原生推送数据不迁入测试包。iOS 未隔离，禁止误用 Android 测试配置启动。
  原第三方对象存储等配置仍可能共享，不能把独立业务环境描述为全套云资源隔离。
- 已覆盖安装最终测试 x64 包并保留测试 A 登录，原 `buzz.linkx.linkx_flutter` 安装及数据保留。
  新建的专用测试账号 A/B 只用于测试；没有向客户会话发送。用户使用 B 账号
  从电脑版测试直播，临时开播授权保留等待其配置完成；自动合成推流未成功启动。
- 2026-10-19 香港时间 14:16–14:18，A 向 B 发送 495B、67200B、266000B 三个新内容
  文件，首次均得到 SDK ACK，分别约 8059ms、3860ms、8742ms，无重试。证据：
  `build/preview/test-files-0312-safe-events.log`（设备日志时间为 UTC）和
  `build/preview/test-files-0312.png`。本轮该进程 AndroidRuntime:E / flutter:E
  无错误行。不是接收端下载、锁屏通知、全机型稳定性验收，也不证明正式服旧失败根因修复。
- 直播已补既有 `/realtime/ws` 协议、聊天和状态事件、断线 HTTP 兜底、漏序补拉、
  同账号 token 刷新重认证；播放器保留手动暂停意图，处理后台/来电/页面覆盖/迟到初始化。
  未新增旧手机端没有的开播、连麦或屏幕共享。用户要求先重新配置云直播，实际推流播放验收暂缓。
- 直播实时订阅健康时改为约 30 秒 HTTP 校准；断线/未授权时恢复 3 秒聊天、10 秒状态
  兜底。减少重复请求不等于已完成大量观众压测，更不能据此承诺无限人数。
- 新增会前完整邀请文本、预约成功详情及中文状态，保持旧 220 会议卡片；允许显式粘贴
  完整邀请识别会议号，不自动读取剪贴板或自动入会。邀请时间标注北京时间 UTC+8；
  测试服真实 PHP 时区已确认 Asia/Shanghai，编辑预约先转换到设备本地时间。
- 会议/直播使用独立好友与已入群邀请页，不局限于已有会话；单选、确认、发送前检查
  当前账号和好友/群状态，失败保留页面，不自动群发。原普通转发入口不变。
- 会中讨论与直播讨论保持画面同屏：竖屏下方、横屏侧栏，收起保留草稿，显示未读。
  会议核心媒体控制保持可见。布局截图使用离线测试替身，不是真实摄像头/播放证明。
- 清理：自动合成推流进程已停止（没有实际开播），测试服临时配置脚本已删除；原用户
  私钥未改。受本机工具策略限制，临时 SSH 私钥副本未自动删除，待人工清理；
  具体本机路径不随源码公开。
  该目录已限制为当前 Windows 用户访问，副本不在仓库或安装包内。
- 本轮最终源码回归为 Flutter 521 项通过、1 项 Windows 符号链接测试跳过；analyze 无问题，
  38 项原生源码检查和 39 页面/103 HTTP/61 SDK 契约检查通过。包含会前邀请、会中讨论、
  直播布局及轮询降频测试；真实 SDK 邀请与最终包安装证据另列，不能替代真实媒体或并发验收。
- 真实邀请初测发现新建邀请误走 `createForwardMessage`，当前原生 SDK 仅接受 status=2
  的已发送消息，未发送草稿导致创建结果无法 JSON 解码。已按旧版改为每目标
  `createCustomMessage → sendMessage`，保留原 220/221 payload 与同目标显式重试 ID，
  不伪造发送成功状态；补充固定阶段的开发诊断与 6 项回归，不输出内容、账号或凭据。
- 最终模拟器/原生 SDK 实测：预约列表复制显示“会议信息已复制，可粘贴分享”；显式粘贴
  完整邀请识别会议号；测试 A 向测试 B 发送会议邀请于香港时间 14:44:37 得到成功 ACK
  （344ms），聊天中仅出现一张新会议卡片，点击后停在预填会议号的准备页，没有加入媒体。
  证据：`build/preview/invite-runtime-0312-safe-events.log`、
  `linkx-meeting-copy-feedback-0312.png`、`linkx-meeting-paste-0312.png`、
  `linkx-meeting-card-0312.png`、`linkx-meeting-entry-0312.png`（图片均在 build/preview）。
  本轮最终进程 AndroidRuntime:E / flutter:E 无错误行；不是跨端收取或全机型无闪退保证。
- **初测失败、后续已修复验证：取消预约。** 清理本轮合成测试预约时，正确的旧接口
  `/front/api/meeting/schedule/cancel` 返回 400，预约仍为待开始，未自动重试或直接修改数据库。
  测试部署的 `route/app.php:263–265` 先声明 `/schedule`，再声明 `/schedule/update` 与
  `/schedule/cancel`；框架默认 `route_complete_match=false`，部署 config/route/app 未覆盖。
  本地实际 ThinkPHP 规则匹配已复现前缀抢占，创建方法缺少预约时间返回 400，而真正取消
  方法无 400 分支。随后用户单独授权只修测试服，修复与验收见下一节。
  新增两项取消请求契约/400 失败保持回归，失败不会在界面伪装成功或触发自动重发。
- 最终 ARM64/x64 Profile 包已生成并通过 v2 签名校验，包名、显示名、版本均如上；
  桌面副本与 build/preview 原件 SHA-256 相同，不是商店正式签名版。
  ARM64：`00128efc8df4fe41b216ea2bcd9d8f3a987245c54db8d50b4a2b95904834bed1`。
  x64：`8ef32f5316f9d191ac7fb8d8417862ea31a03c9808547e5d0b0fabe4de13a75f`。

## 0.3.12 测试服会议路由修复（用户单独授权）

- 只为既有 POST `/front/api/meeting/schedule`、`/schedule/update`、`/schedule/cancel`
  三条路由增加 `completeMatch(true)`，阻止短路径抢占长路径；地址、参数、鉴权中间件、
  控制器逻辑、数据库结构均不变。未修改全局路由匹配或访问正式服。
- `backend/tests/verify_meeting_schedule_routes.php` 以实际 ThinkPHP RuleGroup/RuleItem
  验证正确 handler、拒绝 GET 和多余后缀，并在内存对照复现旧抢占：20 项通过。
  路由 PHP 语法检查通过；没有因此修改 App 代码或更换本节已有 APK。
- 测试部署只在原 PHP 镜像基础上覆盖路由文件，保留测试服其他差异；使用独立镜像
  `linkx-test-php:meeting-routes-20261019` 并在既有 `compose.live-test.yml` 指定该镜像，
  容器重建后仍会保留修复。PHP 环境变量完整一致，其他容器 ID 均未改变；TRTC key 未输出。
  运行文件 SHA-256 与暂存构建输入一致：
  `7d3ebf86a167a293581616571c0c3b3b0e4a44bc29a370bad0b93cce7abf4d5a`。
  公网 `https://test.linkx.buzz/front/api/app_config` 返回 code=0。
- 使用独立的专用路由测试账号经正常注册/鉴权，在公网实际创建一场合成会议，
  修改标题与预约时间后仍为同一 ID、列表只有一条，没有误建会议；随后取消，
  再查询确认持久状态为 cancelled。没有重新登录 A/B，不影响用户直播测试账号。
  密码与测试凭据仅保存在当前 Windows 用户保护的 DPAPI 文件，未写入仓库。
- 已安装 App 的测试 A 取消上一轮合成测试预约成功，列表显示“已取消”，并截图
  `build/preview/linkx-meeting-cancel-fixed-0312.png`。当前 App 进程运行，无 AndroidRuntime:E /
  flutter:E 错误行；没有加入会议媒体、发送新消息或打开摄像头/麦克风。
- 所有本轮测试预约均通过正常接口取消，保留正常历史记录，不直接删除数据。采用临时部署
  目录及 `rsync --delete` 同步构建输入，校验后临时目录已删除，没有创建部署备份。
  本轮部署/验收说明见 `build/preview/meeting-route-fix-0312-evidence.log`。

## 0.3.11 文件首发失败追踪（仍未确认根因）

- 用户授权后，仅向已确认的专用测试会话发送 5 个合成文本文件：265B、235520B、178B、
  223232B、223232B。4 次首发得到 SDK 成功回执；235520B 文件首次发送失败。
  失败时间为 2026-10-19 13:33:35.935（香港时间），SDK Future 约 3507ms 后抛出
  `PlatformException`，数字错误码 `10005`，异常文本只被归类为 `network`。
- `10005` 在原生 SDK 中是通用未知错误，不是单独的网络错误码；分类是客户端对异常
  关键词的判断。SDK Future 包含上传、发送与反序列化，不能由此断定某个上传端点故障。
  初始诊断标签 `upload` 后已更正为 `sdkSend`；原始事件证据没有被改写。
- 添加仅开发构建输出的有界诊断：阶段、时长、重试标记、固定错误分类/网络原因、数字
  错误码及内部源码位置。不输出异常原文、账号/消息 ID、文件名、内容、URL、token。
  不新增后台接口、自动重试或自动创建第二条消息。
- 发现并修复重启后的恢复问题：SDK 历史保留 `status=3` 文件时仍提供重试入口；重试
  使用列表中同 ID 的最新消息，校验账号、会话、失败状态和发送锁。后续同步确认成功时
  清除本地失败标记，旧按钮引用不能再次发送已经成功或被删除的消息。
- 首次失败根因仍未证实，后续成功不能作为根因修复证据。需要失败时间窗内的 IM
  第三方存储接口/上传源站错误记录。当前仓库规定的生产入口未监听，规定私钥路径不存在；
  本轮未尝试替代跳板、改服务器或变更第三方配置。
- 安全事件证据：`build/preview/file-first-0311-safe-events.log`。发送方 SDK 回执不是
  接收端下载或锁屏推送验收；Windows 未编译 iOS，此版本仍不是生产验收完成状态。
- 覆盖安装保留账号后，在同一测试会话重试上述原失败文件：约 2559ms 收到 SDK 成功
  回执，界面该文件仅 1 个气泡，失败标记/重试按钮均消失。进程 12252 的本轮
  AndroidRuntime:E / flutter:E 查询无错误行；这不是全机型零崩溃保证。
  截图 `build/preview/file-retry-0311-success.png`；未向其他会话发送、未退出或改权限。
- 完整 Flutter 测试 **415 项通过、1 项既有 Windows 符号链接权限跳过**；静态分析
  无问题；38 项原生/身份源码检查通过；原 39 页面 / 103 HTTP / 61 SDK 清单通过。
- `0.3.11+14` ARM64/x64 Profile APK 已构建、v2 签名校验通过，桌面副本哈希一致。
  ARM64 SHA-256：`1ea708eb9f8843f01fb34435a21feb66d4cc1ec457cb1772dce514ca27a19383`；
  x64：`1bf0ebc10787bf160dc823456a6d0a44d0eea24e7831a392765f3a017d66ac1d`。
  仍为开发签名验证包，不是面向客户的正式发布；未提交、推送或部署生产。

## 0.3.10 登录失效后的通知清理

- 对旧版截图的只读审计：`frontend/utils/sessionExit.js` 的失效退出没有注销 iOS
  普通 APNs；业务会话失效与推送绑定不是同一生命周期。这能解释该现象，但截图无法
  区分新投递与已排队通知。本轮不修改旧版、后端或正式服。
- 新版启动无会话先停本机推送，再请求公共配置；恢复失败停本机推送但保留可刷新的
  凭据，成功恢复不破坏后台通知。过期清理立即发出原生 stop，不等待安全存储或通话释放。
- 主动退出优先停止本机推送，再尽力远端解绑；解绑 401 不再刷新账号。VoIP 解绑失败
  仍尝试原 SDK 普通 APNs 清槽。原生 stop 超时/失败不再吞掉，阻止新账号进入，待重试
  清理成功后才允许换号。自动失效不新增远端普通 APNs 清槽调用。
- iOS 关闭通知接收状态、清理已显示通知/角标/待处理点击、注销 APNs；PushKit 停用时清理
  token、断开旧 registry，迟到 token/来电/音频回调按 owner/generation 检查。通知点击
  使用系统实际投递时间，拒绝上一次登录期间已投递的通知；正常冷启动不重置登录时间边界。
- 完整 Flutter 测试 **403 通过、1 项既有 Windows 符号链接能力跳过**，静态分析无问题；
  38 项原生/身份源码检查、39 页面 / 103 HTTP / 61 SDK 合同清单通过。
  日志：`build/preview/push-session-0310-tests.log`。源码正则检查不等于 Swift 编译或 APNs 真机验收。
- ARM64/x64 Profile APK `0.3.10+13` 均构建、签名验证通过，桌面副本哈希一致：
  ARM64 `9f7cae6b8979e4073e7e789226010b46ec32730bfdc23060b9dd318ee4a9df5a`；
  x64 `268e3b2f43e79f0d23666e270100f24b159ac1b6cdb3445f6394ce2cabd5b0ba`。
  未覆盖当前模拟器、未退出用户账号、未发送测试消息；本次无真实 APNs 测试。
- **后端合同限制仍在**：普通 APNs 绑定是 OpenIM 的 `(userID, platformID=1)` 共享槽，
  `/push/unbind` 不支持普通 APNs 按设备解绑；离线发送不检查业务 session。旧 payload
  无可靠收件人字段，旧通知若在新登录后才投递，客户端无法单靠投递时间识别。
  OpenIM UserLogout 也可能删除共享槽；本地 SDK wrapper 无状态保护，但 core 仅有二进制，
  尚未证实 kickout 后是否真的发该请求。不能声称新旧 iPhone 互不影响或服务器彻底停发。
- iOS 仍需 Mac/Xcode 原签名构建及两台 iPhone 验证：主动退出、401、被踢、断网退出、
  杀进程后恢复、换号、延迟普通通知及来电；Windows 尚无 IPA/真实 APNs 送达证据。

## 0.3.9 发送异常与通知真实性专项

- 通知设置入口确实调用 Android 系统设置及 iOS `UIApplication.openSettingsURLString`，
  不是占位按钮。去除“离开应用也能收到”的无条件保证；Android 区分应用总开关和
  聊天消息渠道开关，iOS 等待实际打开结果。重复点击/超时/迟到回执/离页均有保护，
  仅打开设置不修改权限或伪装推送已就绪。重连只绑定一次，未知状态先重新读取。
- 推送原生调用加 6 秒响应上限，畸形状态保持未知；旧 iOS presence 任务不再占用或
  清除新账号任务。Android 通知渠道初始化纳入前台服务异常保护。
- 发送专项先复现后修复：聊天三路事件流错误外泄、消息缺 ID 仍发送、入队 UI 回调
  抛错遗留 pending、创建消息无限等待、录音触觉与释放异常。创建超过 20 秒明确未发送；
  原生上传超过 60 秒仅显示等待确认，不假装取消或自动重发；失败仍沿用原消息 ID。
- 原生视频封面 API27+ 直接缩小解码，减少高分辨率整帧内存峰值；构造、释放及 OOM
  异常受控。这不代表第三方 SDK 本身或所有机型都不会发生原生崩溃。
- 静态分析无问题；完整 Flutter **394 项通过、1 项 Windows 符号链接权限跳过**；
  28 项原生/身份源码检查、39 页面 / 103 HTTP / 61 SDK 清单通过。
  日志：`build/preview/stability-039-tests.log`、`stability-039-native-checks.log`。
- 用户允许选择测试会话后，在 API35 模拟器仅向已确认的专用测试会话发送：
  `TEST039`、129 字节合成文档 `linkx-stability-039.txt`、2 秒纯蓝色视频。
  文字和视频正常发送；文件首次失败，原消息重试后成功，界面未新增第二个文件气泡。
  **首次失败原因未保留完整 SDK 详情，尚不能确定；不得推断已修复根因或宣称零异常。**
  三项均显示未读，不代表对方设备已打开/收到通知；没有发送客户内容或录制真实麦克风。
- 发送与前后台恢复期间进程 PID 保持 8971，所查该进程 AndroidRuntime:E/flutter:E 日志为空；
  这是本轮运行证据，不是所有设备不会闪退的保证。截图：`build/preview/linkx-stability-sends-039.png`。
  确认“去开启”进入 `com.android.settings` 的 linkx 通知页，没有自动授予通知权限。
- 版本 `0.3.9+12`，ARM64/x64 Profile APK 签名通过、桌面副本哈希一致：
  ARM64 `261e267a5d243adda57fe3fcdf06d987f7792f55292daf91db2850bf7a9a19cf`；
  x64 `4740a92ae4700bbb5a1c22f11887def5e96d421bd53f5fc852a0b447d533e6b7`。
  模拟器覆盖安装保留登录。后端/原第三方配置/旧版未修改，未提交、推送或发布正式服。
- 仍需验收：文件首次上传失败的可重复证据及安全诊断、真实语音录制收发、接收端确认、
  锁屏/杀进程/厂商后台通知，以及 Mac 编译和 iOS 真机。详见 `PARITY.md`。

## 0.3.8 跨功能质量与系统风险加固

- Android 7 通知设置回退到应用详情，视频封面路径验证去除仅 API26 可用的调用，
  仍限制到应用私有目录。后台来电尊重系统通知开关、关闭的通知渠道及静音/振动模式，
  成功发布通知后才开始铃声；原生播放器准备失败时释放资源。
- 推送状态与绑定按账号代际隔离，旧账号迟到回调不能覆盖新状态或停掉新通知服务。
  不改变原 push/bind、provider、APNs、WSS、消息与通话协议。
- 图片/视频读取验证实际本地文件、非空与 90 MiB 上限，异步选择/解码后重新核对账号
  和会话；Android 进程中断恢复只提示重选，不自动向当前聊天发送未知归属的附件。
  正在发送/会话失效不再静默当成功；入队即更新位置，失败沿用原消息重试。
- 视频初始化期间后台/遮挡/来电禁止自动播放，返回前台不自动恢复；超时/解码失败可
  重新加载。封面超时后迟到生成只清理原账号自有副本，不发送、不永久遗留待发缓存。
- 验证码发送期间锁定表单模式/邮箱；建群、入群、搜好友空输入有中文校验。好友确认、
  公共弹窗与退出/清理入口防重复操作；旧账号确认不能操作新登录。公共输入弹窗移除
  固定 300ms 等待，改为真正离页时释放。联系人选择在短屏+键盘+大字体下支持完整滚动。
- 补回关于页连续五击查看当前线路（间隔不超过 1.5 秒），只展示/复制 HTTPS origin，
  不暴露凭据、不探测/切换线路；离页、换标签或后台即隐藏。普通用户页面不显示诊断信息。
- 跨功能质量门槛及剩余真机范围见 `PARITY.md`。本轮不把单元测试、源码检查或模拟器
  结果等同 iOS、全部安卓版本、厂商省电策略、实际第三方文件源或跨端通话验收。
- 完整 Flutter 回归 **372 项通过，1 项 Windows 符号链接权限跳过**，静态分析无问题；
  四项脚本合计 24 个原生/身份契约检查通过，原 39 页面 / 103 HTTP / 61 SDK 清单通过。
  测试日志：`build/preview/quality-038-tests.log`。新增大字体表单 golden 已目视检查。
- 正常入口 `0.3.8+11` ARM64 / x64 Profile APK 已构建，签名验证通过，桌面副本哈希一致：
  ARM64 `f7f039c79dd5b98b2df6fd94babc59991f6646ad7778ecdf7e27451a41e404f4`；
  x64 `3444350d3f4c1e37267bb2c0474a0498f4d811ed9d65195f07de3a5059eb760f`。
  `minSdk=24`、`targetSdk=36`，为开发签名测试包，不是商店正式发行包。
- API35 模拟器覆盖安装保留账号，实测五击显示当前线路/切换标签隐藏、空搜索中文提示、
  打开系统文件选择器、读取 152 字节合成文档、确认页显示名称/大小与取消返回。
  没有发送消息、申请权限、录音或发起通话。证据：`build/preview/linkx-origin-038.png`、
  `linkx-search-validation-038.png`、`linkx-file-confirmation-038.png`。
- 修正 Windows 构建包装脚本将重定向的 Gradle 警告误判为失败的问题，仍以真实进程
  退出码判断成功。当前 WebRTC/LiveKit 插件的未来 Built-in Kotlin 兼容警告已登记为
  工具链升级前置验收，不盲目替换通话依赖。没有修改旧版/正式服或提交、推送代码。

## 0.3.7 文件选择与发送前确认

- 旧客户端只读排查发现 iOS 原生选择器展示异常被吞、插件不回调时 Promise 无期限等待的
  路径，均可能表现为“点文件无反应”；截图不能确认客户命中了哪一条。旧客户端没有修改
  或发布。Flutter 原有 `file.path != null` 才发送的分支也会静默忽略非普通本地路径，
  本次已移除该隐式丢弃。
- 新版“＋ → 文件”打开系统选择器，显示选择/准备状态；文件名、实际大小确认后才发送，
  支持重新选择和取消。选择器异常、云文件不可读、空文件、内容截断及原 90 MiB 上限
  均用中文提示；原生选择超时不会假装已取消或解除单实例锁，迟到结果不会自动发送。
- 通过文件提供方的字节流准备账号隔离副本，不要求每个提供方都有普通本地路径；只读取
  用户选择的 file/content 来源，不发起任意网络下载。原生提供方本身无法读取时明确
  提示先下载到手机。30 秒无读取进展及 2 分钟准备期限受控，大文件不整体读入内存。
- 本地副本仅允许严格生成名称；取消/准备失败只删除自有副本，保留原文件与其他账号。
  创建消息前失败保留确认页重试；入队后上传失败沿用消息旁重试，不重复创建消息。
  成功 ACK 后才标记副本可清理。原 OpenIM 文件消息字段、业务接口和第三方配置不变。
- 完整 Flutter 回归 **330 项通过、1 项原有 Windows 符号链接权限跳过**；静态分析无问题。
  新增服务、交互、缓存与 SDK 队列测试，覆盖超时/迟到回调、离页、重复点击、草稿引用保留、
  账号隔离及窄屏大字体；18 项原生命名/语言/通知契约、39 页面 / 103 HTTP / 61 SDK 清单通过。
- 版本 `0.3.7+10`，正常入口 ARM64 / x64 Profile APK 签名验证通过，桌面副本哈希一致：
  ARM64 `914a729f5b66edc9fd0ca31802961f72737479ba836bd467dfd941008e9bd46b`；
  x64 `b1f79288541df106d89a33ca70c6e4f3a52aa80d367492eed86957382c12fb46`。
  模拟器覆盖安装保留账号数据，实测系统选择器打开、读取本机 152 字节测试文档、显示
  文件名/大小确认页、取消、再次打开和系统取消返回；未向联系人发送测试消息。
  证据：`build/preview/linkx-file-picker-037.png`、`linkx-file-confirmation-037.png`。
- iOS 尚未有 Mac 构建/真机验证，不能据安卓结果宣称苹果 iCloud/全部第三方网盘已通过；
  跨端实际文件送达仍需验收。没有修改旧版、正式服或后台，未提交/推送代码。

## 0.3.6 语音录制与播放交互

- 移除白色录音弹层，聊天输入区直接切换“按住说话”：松开发送、上滑取消，显示真实
  音量、计时及取消状态；文字草稿和引用保留，切回文字恢复输入焦点。语音格式仍为
  AAC-LC / m4a，64 kbps / 44.1 kHz，原 OpenIM 创建、上传与消息协议不变。
- 授权未完成时松手、失焦、后台、页面遮挡、来电禁用、多点触控均取消，不自动发送。
  小于 1 秒提示重录，普通按住最多 60 秒；无障碍点击录音必须明确发送/取消，达到
  60 秒只停止并等待确认。未入发送队列的失败录音可重试/删除；已入队上传失败沿用
  消息旁的重试，避免重复创建消息。进入本地队列即滚动，不等待服务端 ACK。
- 语音气泡改为播放/暂停按钮、时长和进度；波形为装饰图形，进度来自实际播放器位置，
  不伪装成真实音频采样。快速切换只允许一个播放器；录音、来电、后台及页面遮挡时
  暂停，返回不自动恢复。闲置无持续动画，并适配减少动画与大字体。
- 新增 26 项录音、18 项播放和 1 项语音入队测试；完整 Flutter 回归 **297 项通过、
  1 项 Windows 符号链接权限跳过**，静态分析无问题；18 项原生命名/语言/通知契约、
  原 39 页面 / 103 HTTP / 61 SDK 清单校验通过。录音和播放状态使用注入的假设备验证，
  4 张使用正式字体的 golden 已目视检查，不等于真实麦克风及双端收发验收。
- 版本 `0.3.6+9`。正常入口 ARM64 / x64 Profile APK 已构建并验证签名，桌面副本
  哈希一致：ARM64 `1133ef8154291d94a3a781a19c7c944a6463ad224c6f8f353e827c351c16fb77`；
  x64 `b0568dd300e8f715ef5f3aa74bc1786cc9e95e6f89f8238a6910c1fbdafcff83`。
  x64 已覆盖安装模拟器，保留登录数据，确认旧语音显示新气泡、点击麦克风直接进入
  输入区录音模式，无弹层/自动授权。截图：`build/preview/linkx-voice-bubble-036.png`、
  `linkx-voice-input-036.png`。未操作真实录音/发送、未改系统授权、未修改正式服，
  未提交/推送代码；iOS 源码随公共组件更新，但仍未在 Mac 编译或真机验收。

## 0.3.5 用户文案与通知设置

- Android/iOS 应用名、Flutter 应用标题、CallKit/原生通知名称统一为 `linkx`；包名、
  Bundle ID、通知通道 ID 与推送协议不变。登录页不再显示体验版标签；关于仅显示名称与版本。
- 通知页移除后台连接、APNs/token、签名、迁移和真机验收文案，只呈现真实系统通知权限与
  开启/设置入口；仅异常时提供简短中文说明与重试。从系统设置返回重新读取权限，读取失败
  不伪装成“未允许”，进入页面不会申请新权限或修改用户通知选择。
- iOS 正式环境、Bundle ID 和 token 校验仍保留；仅替换面向用户的异常文案。
  会议/直播和线路错误也移除内部配置措辞。Android 系统设置页仍使用系统本身的语言。
- 模拟器无清数据重启后，输入服务和存储恢复。已看到邀请链接复制确认与系统剪贴板预览；
  针对系统剪贴板浮层遮挡，应用复制提示上移，短屏/键盘场景限制间距，避免溢出。
- 新增通知开启/关闭、设置返回、读取失败、内部错误屏蔽、大字体、产品命名与复制间距回归。
  iOS 尚未在 Mac 构建；页面文案产品化不表示完整功能与所有真机场景已验收。
- 版本 `0.3.5+8`。完整 Flutter 回归 **252 项通过、1 项 Windows 符号链接权限跳过**，
  静态分析无问题；18 项原生命名/语言/通知契约通过；原业务接口清单校验通过。
- 最终 ARM64 / x64 正常入口 Profile APK 已生成、签名验证通过，桌面副本哈希一致：
  ARM64 `936ce8f6a7cd051d209c631769528552ac4b6bb04cd69673ec721a04ffa93113`；
  x64 `9313b8da1c55ea214c287ea0bf6f4ee633742ad57fcf5ac20b707944f26fbb76`。
  x64 覆盖安装保留登录数据；安卓模拟器中邀请码/邀请链接确认均清晰可见，通知页展示
  新的用户文案。证据位于 `build/preview/linkx-copy-code-035.png`、
  `linkx-copy-link-035.png`、`linkx-notifications-035.png`。
  系统通知设置页也已确认名称显示 `linkx`。未改变模拟器系统语言和通知授权选择，
  未提交/推送代码或修改正式服。

## 0.3.4 复制反馈与中文提示

- 邀请码/邀请链接、群邀请码、消息、收藏、浏览器链接、会议号和直播 ID 共用复制反馈：
  等待系统剪贴板写入完成后才提示成功；失败中文提示；空内容不清空剪贴板；页面销毁后
  不再弹过期提示；重复点击不堆积成功提示。没有修改复制的原始内容及业务接口。
- Flutter 仅声明简体中文，英文系统环境下默认复制/粘贴/全选/确认/取消标签回归通过。
  Android 13+ 配置本应用的 `zh-CN`，低版本只调整 Activity 资源；不改设备系统语言，
  不自动授予或撤销权限。iOS 工程、主应用和投屏扩展声明 `zh-Hans`，保留中文权限用途说明。
- 应用内常见相机/麦克风/相册/通知权限、网络、播放和音视频 SDK 错误提供中文说明，
  保留安全错误码；中文业务限制保留原意；不显示原始 token、签名 URL 或异常堆栈。
  错误转换仅用于显示，不用于决定鉴权、重连或媒体降级。
- 完整 Flutter 回归 **242 项通过，1 项 Windows 符号链接权限限制跳过**；静态分析无问题；
  4 项原生中文声明 + 9 项通知生命周期源码契约通过；原接口清单校验通过。
- 包含真实 `LinkxApp → 我的 → 邀请好友` 路由下两种复制提示的回归，按模拟器
  1080×2400 / DPR 2.625 校验提示完整位于屏幕内；剪贴板延迟、失败、重复点击和退出页面也覆盖。
- 正常入口 ARM64 / x64 Profile APK 已构建且验证签名；x64 已覆盖安装模拟器，
  原登录数据保留，原生应用语言查询返回 `zh-CN`。
  ARM64 SHA-256：`9d87ebe5b0b934d13ab12edf36c7e7c60fe9220502b6497e70670fcfd3778052`；
  x64 SHA-256：`d2514f122b4d9f8d0c5548520bdf2d275aae12be988c0f486fad38898f940fe8`。
- 实际模拟器点击取证未完成：ADB 点击/媒体扫描出现长时间等待，读取 `/sdcard` 返回
  `Transport endpoint is not connected` / `Input/output error`；不将这一轮截图或录屏
  算作复制反馈设备验收通过。未清除应用数据或重置模拟器。
- 系统授权按钮、外部选择器和厂商设置页仍可能随系统语言；原生语言声明不等于所有系统
  弹窗已中文化。Windows 未编译或签名 iOS，新 iOS 配置需后续 Mac 构建及真机验证。
- 版本 0.3.4+7；沿用原线路和第三方服务，没有修改正式服、提交或推送仓库。

## 0.3.3 深色媒体页面可读性

- 修复黑底视频标题继承全局深色 `titleTextStyle` 的问题。图片/视频共用局部媒体
  框架：白色标题、返回按钮、状态栏与导航栏图标；保留原品牌字体，返回聊天恢复浅色主题。
- 视频播放时间使用白色文字；进度条采用品牌蓝及中性灰。图片加载/失败状态不再继承深色文字。
- 通话重试按钮改白字；通话收起/控制区域、直播按钮、会议成员姓名增加局部半透明黑色底板，
  不添加全屏阴影或改变媒体传输、业务权限、后端接口及原线路。
- 新增 7 项对比度/横竖屏/全屏切换回归；`test/goldens/video-preview-phone.png`
  为离线白色视频占位画面渲染证据，不是真实视频解码截图。完整测试 **217 通过，1 项
  Windows 符号链接权限限制跳过**；静态分析及旧端接口契约检查通过。
- 新版本为 0.3.3+6，使用原配置构建开发签名的 Profile 体验包；本轮未操作正式服，未提交代码。
- 最终两个独立 ABI 包均为 versionCode 6，v2 签名校验通过，桌面副本 hash 一致。
  ARM64 SHA-256：`039d1fcec0c870a96eb3bffa2d945f791c3a2ef0d2f1509d01aa65ea5b57c059`；
  x86_64 SHA-256：`91ee24bfe5350022cf8778eaad0f54cd7df2e4a59deb4444a9d1f83f41f1c7fd`。
- x86_64 包已覆盖安装并启动于 API 35 模拟器，没有卸载或清空应用数据。
  构建过程中曾验证按 ABI 拆包产物，但其自动版本码偏移不适合当前直接调试流程；
  最终已替换为与既有构建脚本一致的普通单 ABI 产物。模拟器使用开发包允许的保数据
  `adb install -r -d` 从中间产物恢复为 versionCode 6，避免后续调试安装触发卸载。

## 0.3.2 响应速度与滚动稳定性

- 保留全部后端/SDK 协议与账号隔离，不部署、不提交；沿用原线路配置。
- 启动复用同一线路刚完成的公开配置探测响应一次（限 10 秒、线路相同），
  避免重复网络往返；后续刷新仍访问原接口，不缓存账号数据。
- 首页惰性页面保持实例和滚动位置，隐藏页停止 ticker/会话重建；未读投影
  与连接状态通知分离；搜索仅在查询或会话数据改变时更新索引。
- 聊天单消息/ACK 增量更新，媒体 State 保持，缩略图限制解码尺寸；本地排队
  立即反馈，服务器 ACK 不抢滚动；静止阅读时用可见行锚点保持位置。
- 发现页分区独立返回即展示，长内容懒构建；通讯录/详情页事件突发合并刷新，
  保留已有内容，详情页进度提示不再挤动正文；过期资料响应不覆盖当前账号。
- 控件保持最新要求：底部导航无选中底色，开关无静态粗描边，输入栏不显示
  空白禁用发送块；原生返回手势、字体、无障碍点击区域保留。
- 验证：静态分析无问题，**210 项 Flutter 测试通过，1 项 Windows 符号链接
  权限限制跳过**；9 项 Android 推送生命周期源码约束通过；39 页面 / 103 HTTP
  操作 / 61 SDK facade 契约检查通过。
- 新回归样本覆盖 5000 会话、1000 条历史、10000 条有序数据、400 条资讯，
  并确认 50 次通讯录事件合并刷新、首屏仅挂载可见条目、异步 ACK/来消息不抢
  阅读位置。这些是机制回归证据，不是实际网络速度或真机 FPS 提升百分比。
- ARM64 AOT Profile 体验包：`build/preview/LINKX-Preview-0.3.2-profile-android-arm64.apk`，
  版本 0.3.2+5，110169352 字节，Android API 24+，开发 v2 签名校验通过。
  SHA-256：`1590d2abb2e6be0d9bece2e431c0a06f10a0d4a1f1dfcd36c1ed05f5a07b3c8b`。
  桌面同名副本已生成。Profile 用于性能体验，不是应用商店正式签名发布。
- 离线设备性能场景见 `integration_test/smoothness_test.dart`：隔离消息/联系人/
  聊天组件，不启动真实会话、推送或呼叫；结果不代表实际跨境网络、媒体解码、
  通话、真机后台通知或全功能验收。
- API 35 / x86_64 模拟器已完成 AOT Profile 离线集成测试：1000 会话、800 联系人、
  120 条文本消息，覆盖列表滚动、切页、进入聊天/滚动/键盘与附件面板，测试通过。
  `build/preview/smoothness-profile.json` 记录业务 HTTP 请求为 0、发送消息为 0、
  非预期原生调用为空。文本输入由控制器注入，不作为真实输入法打字速度证据。
- 上述帧数据采集时模拟器为软件渲染，构建 / 光栅化 P95 分别为：会话滚动
  1.867 / 28.597 ms，切页 8.611 / 15.173 ms，聊天场景 7.779 / 30.516 ms。
  软件光栅化存在超帧预算；没有旧版对照，不声明提升百分比或稳定 60 FPS。
- 随后已把 LINKX_API35 的 GPU 与桌面启动快捷方式改为 `host`，实际 SurfaceFlinger
  确认为 AMD Radeon 780M Graphics，重启完成。未清空 AVD 或应用数据；恢复普通
  0.3.2+5 应用后截图为登录页，当前进程 crash 缓冲区无崩溃，未自动登录、发消息或呼叫。
  硬件渲染下尚未重新采集同场景帧数据，不把配置切换当作性能提升测量。
- 模拟器正常业务包（不是离线测试入口）：
  `build/preview/LINKX-Preview-0.3.2-profile-android-x64.apk`，桌面同名副本已生成。
  SHA-256：`21fe7ec8cfb42e35fffe8382f1da44152c65d990ecb5d99ba644e48e131e2965`。

## 0.3.1 产品化界面与交互检查

- 保持原接口、业务入口、第三方 SDK 与线路配置；本次不做包体精简。
- 重做登录、主导航、消息列表、聊天、通讯录、发现和个人中心的层级、
  排版与共享控件；保留三套本地品牌字体和官方 Logo。
- 登录支持自动填充、键盘下一项/完成、错误反馈和小屏滚动；聊天附件
  改为自适应底部图标面板，关闭后保留草稿/引用；刷新失败保留已加载内容。
- `flutter analyze` 无问题；**182 项 Flutter 测试通过、1 项环境限制跳过**；
  `tool/check_android_push_lifecycle.mjs` 9 项源码约束通过。
- 源码约束与模拟器不等于真机通知验收。模拟器发现的前台服务启动超时
  已修改为每次启动先晋升前台、串行停服及按 startId 清理。
- API 35 / x86_64 模拟器已安装 0.3.1+4，保留现有登录，启动恢复后
  进程持续运行超过 3 分钟，`LinkxPushService isForeground=true`，该新进程
  的 crash 日志无崩溃。未向实际联系人发消息/呼叫，未验证厂商后台推送。
- ARM64 与 x86_64 开发 APK 构建和 v2 签名校验通过，均保持独立预览包名；
  桌面同名安装包已生成，版本号与安装模拟器版本一致。
- ARM64 SHA-256：`bbb005cc11ed5e31275bb51343e529979bba7aea442122892e4df46d323c09d9`。
- x86_64 SHA-256：`bf47cbbc80ac5f4b90c03952698c824606b61e8d87fe78598ca2ab3c2124f26c`。
- `test/goldens/` 的界面图来自隔离的本地测试数据，不是真实用户/消息/通话证据。

## 历史自动化记录：0.3.0

- 旧端清单 **39页面 / 103 HTTP操作 / 61 SDK facade操作**，契约检查通过。
- **162项Flutter测试通过，1项跳过，0项失败**：HTTP/会话竞态、消息去重、
  上传进度/重试、会话批量操作、缓存范围、权限/角色、呼叫取消/接听、CN2审批、
  TRTC视图绑定、媒体清理失败/超时、摄像头启动确认、会议投屏撤销、直播稳定性、
  iOS身份/token/CallKit事件、注销竞态、320/390窄屏及横屏布局等。
- 跳过项为 Windows 未获创建符号链接权限的缓存隔离测试；不计为已通过。
- Android原生构建成功，版本 **0.3.0+3**，开发签名ARM64包：
  `build/preview/LINKX-Preview-0.3.0-android-arm64.apk`。
- `test/goldens/`是本地fixture渲染图，不是实际账号截图。
- 最终构建和校验值以本次产物为准，不能沿用下面历史版本的hash。
- 0.3.0产物：202734749字节，SHA-256：
  `329e47b1abeae2088364aee3fb3734478aa8a51da47bcd6d3afcff89ec392e85`。
- 最终静态分析无问题，APK v2 签名校验通过。包名 `buzz.linkx.linkx_flutter`，versionCode 3，
  最低API 24、target 36、ARM64；开发包，不是正式发布签名。
- iOS plist/entitlements XML、三个构建配置的Bundle ID、原版提示音hash
  静态检查通过；这是文件检查，**不是Swift/Xcode编译验证**。
- 没有改旧端/后端、没有部署、未提交或推送Git。

## 历史记录：第一版0.1.0（以下不是当前进度）

## Requested outcome

Keep old and new clients alongside each other, keep every existing business API unchanged, and migrate all currently shipped functions to Flutter. Existing account, message, group, authorization and moderation semantics remain authoritative.

## Acceptance gates

1. **Contracts**: snapshot every legacy page, business endpoint and OpenIM facade operation; detect drift automatically. A listed endpoint is not an implemented feature.
2. **Core**: remote routing, secure credentials, login/register/password recovery, session refresh, OpenIM lifecycle, conversations and messaging.
3. **Social**: all message types, search/forward/quote/revoke/read receipts, friends/applications/blocklist, group roles/approvals/mutes/QR/invites.
4. **Account/content**: profile/settings/privacy/favorites/help/reports/discover/news/browser.
5. **Realtime/media**: original call signaling, native TRTC views/audio lifecycle, incoming call recovery, meeting and live permissions, cohost approval, screen sharing, chat, full-screen and reconnection. Preserve old mobile/PC capability restrictions.
6. **Native**: APNs normal messages; PushKit/CallKit for actual incoming calls only; Android self-hosted gateway/foreground service/notifications/ACK/replay. Notification click must wait for authentication and IM readiness.
7. **Release**: installable Android/iOS packages; old/new interoperation on actual phones; foreground/background/locked/cold-start/network loss/logout/account switch; explicit production approval.

## Status (2026-10-18)

Migration started; no production changes, no old-client replacement, no completeness claim.

| Area | Implementation | Verification |
| --- | --- | --- |
| Legacy contract inventory | 39 pages / 101 HTTP operations / 61 OpenIM facade operations recorded; concrete Flutter routes checked against legacy | Inventory check passed; inventory is not feature parity |
| Independent Flutter project/toolchain | Android/iOS projects; local fonts and official icons; separate preview identity | Flutter 3.47.7 / Dart 3.13.5; Android SDK 35/36, NDK, CMake and JDK installed; ARM64 debug APK built and signature verified |
| Routing/authentication/session/security | Existing remote JSON, concurrent availability selection, secure token storage, login/register/reset, renewable sessions | Unit/widget tests passed; real account login pending |
| Conversations and chat | Conversation list, text/image/file send, quote/revoke, history, read receipts, retry and deduplication implemented as first slice | SDK channel mocks passed; native transport and old/new mutual messaging pending |
| Contacts/groups and message operations | Friend/joined-group list, user search and friend request implemented; other operations still pending | Compilation only; real-device verification pending |
| Account/discover/favorites | Profile edit/password/privacy/feedback and configured discover content implemented; favorites and remaining pages pending | Compilation only; real-device verification pending |
| Voice/video calls | Pending | Both real platforms required |
| Meeting/live/screen sharing | Pending | Cross-client real-device required |
| Native notifications and incoming calls | Pending | New application identity provisioning required |
| Release/upgrade | Pending | No `.wgt` compatibility; do not consume old update artifacts |

## First preview build evidence (2026-10-18)

- `flutter analyze --no-pub`: no issues.
- `flutter test --reporter expanded`: **30 tests passed**. Includes mock HTTP/token
  renewal failures, logout/write races, route validation, SDK channel message
  retry/deduplication, portrait/landscape/large text and local golden screenshots.
- Local historical `node tool/legacy-contract.mjs --check`: passed, including
  checking that Flutter references no new concrete business API routes. The
  dependent cross-client tooling is not included in this mobile-only publication;
  this record is not a clean-checkout validation of the current source.
- Local historical `tool/build-preview.ps1` (not included in this publication):
  Android debug build succeeded. This is **not a
  production build** and is signed with the local Android development key.
- Artifact: `build/preview/LINKX-Preview-0.1.0-android-arm64.apk`.
  Package `buzz.linkx.linkx_flutter`, version `0.1.0+1`, minimum Android API 24,
  target 36, ABI `arm64-v8a`, 123331589 bytes.
- SHA-256: `8c474e0825ef9d27bf60d59bbd2a0e61bf8e22ec6114a67c5394fe572a5a458c`.
- `apksigner verify --verbose`: verified (APK signature v2).
- Config source: existing public LINKX bundle
  `https://linkx.buzz/assets/index-C7nNamMT.js` references
  `https://linkxjson.s3.ap-southeast-1.amazonaws.com/ga.json`.
  The same document is passed at build time through `config/legacy-routing.json`;
  it is not a second routing service, and no origin list is hard-coded.
- `adb devices -l`: no Android device connected. Optional emulator installation
  was attempted, but the official emulator archive download closed before it
  completed. **No installation/device/backend-interoperation pass is claimed.**
- Preview PNGs in `test/goldens/` were rendered locally by Flutter with fixture
  data and inspected. They are **not** screenshots of a logged-in real account.

No existing client source, backend API, database, production deployment, TRTC
application, push provider or other third-party account/configuration was changed.
No commit or push was performed. A separate preview package enables coexistence
but does not override the existing backend's same-platform login policy.

## Constraints requiring explicit treatment

- Windows cannot build/sign iOS through the standard Apple toolchain; a Mac/Xcode and actual iPhone are required for iOS acceptance.
- Different package/bundle IDs allow side-by-side installation but need their own push/entitlement/signing configuration. Do not reuse an APNs token under a different bundle/topic.
- Existing backend same-platform login/kickout policy must not be bypassed by pretending the new mobile app is a web/tablet client.
- Existing version API has platform/build inputs but no Flutter distribution-channel input. Keep automatic legacy updates disabled; a compatible distribution decision is required before production release.
- Android force-stop and OEM battery restrictions remain operating-system constraints.
- Static checks, mocked API tests and compilation do not prove notification delivery or bidirectional video.
