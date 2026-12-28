# VPS 管理网络和家庭服务访问

家庭主机和 VPS 均已配置管理网络的 SSH 入站限制。VPS 之间的限制见 [P1-5d](#p1-5d-vps-之间的-ssh-入站限制)。
按应用授权 PostgreSQL 和收紧路由转发仍是方案，尚未为任何 VPS 新增数据库访问权限。

## P1-5b 家庭主机的 SSH 入站限制

| 连接方式 | 收紧 VPS 到家庭 SSH 的影响 | 处理方式 |
| --- | --- | --- |
| VPS 应用通过 ZeroTier 直连 Server 的 PostgreSQL | 单独限制 SSH 不改变数据库端口的规则 | 有实际需求时按下节授权 |
| VPS 主动 SSH 到家庭主机，再转发数据库连接 | 隧道断线后可能无法重连 | 先验证替代连接能重建，再收紧对应入口 |
| VM 主动管理 VPS 或家庭主机 | 保留管理及回包路径 | 分别实测日常密钥、备用密钥和部署检查账号 |

部署前核对服务、定时任务和手工隧道。数据库会话快照不能排除间歇访问，
经 SSH 转发的连接也可能只显示为回环地址。未确认的依赖先保留原路径。

### 2026-12-28 的只读核对

九台主机均使用 OpenSSH 端口 22，Tailscale 自带的 SSH 功能均已关闭。
ZeroTier 控制器已授权的九个成员与清单相符，双栈接口地址也与主机索引相符。
六台 VPS 的服务、定时任务、SSH 转发配置和活动连接中未发现依赖家庭 SSH 的任务，
检查时没有到 TCP 22 或 5432 的活动出站连接。

家庭三台保留的 SSH 日志只覆盖约 3 到 10 天。检查时的 477 条成功登录记录中，
没有来源匹配六台 VPS 当前的 ZeroTier 或 Tailscale 地址。VM 管理连接走家庭 LAN。
另一个私网来源的当前回程经过家庭网关，历史日志不记录它当时的入接口。

### 生效范围

本节说明[家庭清单](../vars/networking.nix)中的 Test、Server、VM。
[SSH 防火墙模块](../modules/nixos/base/remote/ssh-ingress.nix)生成 [nftables 的 `earlyInputRules`](../modules/nixos/base/firewall.nix)，在通用端口放行前，
分别检查 IPv4 和 IPv6。只对 `ct state new` 且目标为本机 `sshPort` 的 TCP 流量增加限制。

| 入接口 | 新增的丢弃条件 | 保持原有处理的流量 |
| --- | --- | --- |
| `zt-slk0` | 来源不在另外两台家庭主机的 SLK 单机地址中 | 另外两台家庭主机 |
| `tailscale0` | 来源匹配六台 VPS 的 Tailscale 单机地址之一 | 手机、笔记本等其他客户端 |
| 家庭网卡及其他接口 | 无 | 全部沿用现有规则 |

两条管理网络的成员范围不同。新增 ZeroTier 成员默认不能 SSH 回家。
Tailscale 双栈地址记录在各 VPS 的 `host.nix` 中，使用 `networks.tailscale.IPv4` 和 `networks.tailscale.IPv6`。
它们只用于来源匹配，不负责分配地址。部署前、节点重新注册或[地址变更](https://tailscale.com/docs/concepts/ip-and-dns-addresses)时，
从 VM 执行 `just tailscale-ssh-sources` 和 `just zerotier-members`。前者比较当前仓库与本机可见的 Tailscale 节点，
后者比较 OVH 已部署的清单与控制器。名称重复或地址变化时，先核实设备，再更新元数据。
新增、移除或更换 VPS 的 Tailscale 地址后，重新部署使用该来源清单的家庭主机及其他 VPS。
旧清单可能漏拦新地址或误拦复用旧地址的设备。源地址检查不能替代节点身份校验。

已有 SSH 连接不主动断开。P1-5b 首次部署时保持六台 VPS 的防火墙、公网 SSH、BIRD 转发、
PostgreSQL 认证及监听端口不变。通过公网或其他未覆盖路径的访问仍受原规则约束。

### 离线验证与上线顺序

运行 `just eval-test host-metadata forward-firewall public-ssh-port` 检查清单、规则和公网 SSH，
运行 `just check network-boundaries test-lan-isolation` 验证代表性网络路径。
首次部署前还以 `251ab5e` 为基线，对比九台机器的过滤表。六台 VPS 与基线一致。
以下为断网 NixOS 虚拟机中用模拟接口及 TCP 服务进行的完整双栈验证结果。

| 情况 | 结果 |
| --- | --- |
| 6 台 VPS × 3 台家庭主机 × 2 个管理网络 × 2 个地址族 | 72 次新建 TCP 22 连接均被阻止 |
| 未列入家庭清单的其他 ZeroTier 来源 | 6 次新连接均被阻止 |
| 家庭 ZeroTier、其他 Tailscale 客户端、局域网和经家庭网关路由的来源 | 30 次新连接均成功 |
| 加载规则前已建立的 TCP 22 连接 | 108 条均可继续收发 |
| Server 其他端口 | 443 的 8 项保持可达，5432 的 6 项保持阻止 |

这些结果只验证防火墙行为。正式实施时先切换 Test，保留回滚连接，使用真实管理网络
核验被阻止的路径和规则计数，再从 VM 新建日常、备用和健康检查连接。
验收通过后依次切换 Server、VM，任一节点异常即停止并恢复该节点上一代配置。

## P1-5c 按应用授权 PostgreSQL

当前 [Server 的 PostgreSQL 配置](../hosts/server-nixos/services/postgresql.nix)启用了 TCP 和 TLS。
防火墙未对管理网络开放 5432。现有 IPv4 `sameuser` 规则在库名和用户名相同时允许尝试密码认证，
且未强制 TLS。首次开放前核对依赖，将实际需要的授权改为明确的规则，去掉宽泛的兜底。

以下是拟议的 VPS `host.nix` 写法，尚未在[主机选项](../lib/host-options.nix)中实现。
默认不声明授权。示例仅允许一个应用读取指定库。

```nix
access.postgresql = {
  enable = true;
  database = "reports";
  user = "reports_reader";
  readOnly = true;
};
```

同一份声明用于生成以下限制，避免在 VPS 和 Server 两边重复维护地址。

1. Server 仅允许指定 VPS 从 `zt-slk0` 访问 Server 的 SLK 地址和实际 PostgreSQL 端口。
   只匹配所需的单机地址，IPv4 用 `/32`，IPv6 用 `/128`。不全局开放 5432，也不连带放行 SSH 或 Redis。
2. 在 [pg_hba.conf](https://www.postgresql.org/docs/18/auth-pg-hba-conf.html) 中限定源地址、库名和角色，
   使用 `hostssl` 和 `scram-sha-256`。拒绝其余远程连接，保留本机 socket、回环及 Sub2API 原有约束。
   客户端配置受信任的 CA，用匹配证书的内部域名和 [`sslmode=verify-full`](https://www.postgresql.org/docs/18/libpq-ssl.html) 校验 Server。
3. 每台 VPS 的每个应用使用独立登录角色。只读角色仅获所需的连接、模式使用和表读取权限，
   同时核对[继承、公共权限和新表默认权限](https://www.postgresql.org/docs/18/ddl-priv.html)。
   读写角色按需增加写权限，不授予库所有权或管理员权限。VPS 失陷后，该角色可访问的数据仍有风险。
4. 用 SOPS 分开管理客户端口令和 Server 端所需的认证材料，仅分发给对应主机及必要的恢复身份。
   主机清单和 Nix store 不存放明文口令。

另行保留 [OVH 到 Server 的三项 HTTPS 探测](../outputs/x86_64-linux/src/ovh-ca-east-bhs.nix)，
包括 Gitea、VictoriaMetrics 和 Alertmanager。网络层限定 443 的来源和目标，具体域名、方法和路径由 Caddy 限制。

## P1-5d VPS 之间的 SSH 入站限制

在每台 VPS 的 `input` 链检查发往本机 SSH 端口的新连接，IPv4 和 IPv6 应用相同条件。
规则不影响已建立的 SSH 连接、BIRD 路由转发、Web、代理或监控。

| 入接口 | 新建 SSH 连接的处理 |
| --- | --- |
| `zt-slk0` | 仅 VM、Server、Test 的 SLK 单机地址继续按原规则处理 |
| `tailscale0` | 丢弃其他已登记 VPS 的来源，保留个人设备及家庭主机 |
| 公网及其他接口 | 原规则不变。其他 VPS 仍可尝试公网 SSH，登录需要有效凭据 |

来源清单取自主机元数据，排除接收端自身。在 VM 上先核对两个管理网络的清单。
运行 `just eval-test forward-firewall public-ssh-port` 和 `just check network-boundaries`。
回归测试同时验证 VPS 和家庭接收端的双栈 SSH 拒绝、可信来源放行、已有连接保持和 HTTPS 可用。

先在普通 VPS 上保留回滚会话并切换。从 VM 以日常、备用和健康检查身份分别新建连接，
核对两条管理网络、原有公网入口、BIRD 邻居和监控。从其他 VPS 确认目标 SSH 端口的新连接
被阻止，并核对目标机四条规则的计数。逐台验收后再继续，控制器和边界路由节点放在后面。

路由转发另行评估。ZeroTier 控制器还发布各节点子网和单机路由。
如需调整 `forward`，先按方向和用途统计拟拦截流量，确认子网、DN42 和 Loki-Net 的依赖。

## 验收和撤权

- SSH 按目标组选择首台，保留现有会话并用独立连接检查允许和拒绝的路径。按[部署流程](deployment-rollout.md)分批继续。
- 数据库先在隔离环境验证无授权、正确授权、错误来源、错误库或角色、非 TLS 和只读写入。再验证 Gitea、Sub2API、监控和备份。上线时先收紧认证和权限，最后放行指定来源。
- 撤权时先阻止新连接，撤销对应登录和凭据，检查并结束该应用残留的会话。验证无法重连，保留业务数据。
- P1-5e 再评估 ZeroTier 身份校验，现阶段不把来源 IP 当作节点身份的唯一证明。
