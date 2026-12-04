# CN2 LiveKit 五 IP 节点池

该目录描述单台 CN2 服务器上的五个 LiveKit 逻辑节点。五个节点共享服务器资源，但分别公布独立公网 IP，供 IM 后端按健康状态和房间负载动态选择。

| 节点 | 公网 IP | API/信令 | RTC TCP | RTC UDP |
| --- | --- | ---: | ---: | ---: |
| cn2-202 | 43.225.198.202 | 7880 | 7881 | 50000 |
| cn2-203 | 43.225.198.203 | 7882 | 7883 | 50001 |
| cn2-204 | 43.225.198.204 | 7884 | 7885 | 50002 |
| cn2-205 | 43.225.198.205 | 7886 | 7887 | 50003 |
| cn2-206 | 43.225.198.206 | 7888 | 7889 | 50004 |

运行要点：

- 使用 host 网络，以便 LiveKit 绑定并公布宿主机的指定公网 IP。
- 五个节点使用与 AWS 正式服一致的 API Key/Secret；仓库模板不得提交真实密钥。
- API 端口仅允许 AWS 正式服访问。
- RTC TCP 和 RTC UDP 端口面向客户端开放，媒体流不经过 Cloudflare。
- Docker 使用 `unless-stopped` 自动恢复；Tencent TRTC 始终是 IM 的主线路，CN2 仅在运维明确打开 `LIVEKIT_FALLBACK_ENABLED=true` 且确认腾讯区域性故障时作为应急线路。AWS 不运行 LiveKit，也不作为媒体备选。
- `app.linkx.buzz/livekit/cn2-*` 只代理 WebSocket 信令，WebRTC 媒体直接连接节点配置中的 `node_ip`。
