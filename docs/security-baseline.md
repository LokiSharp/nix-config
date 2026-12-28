# 安全基线

这份文档记录当前 flake 已经落地的安全基线，以及部署后用于验证的命令。

## SSH

所有 NixOS 主机的 OpenSSH 应保持 key-only 管理方式：

- `PasswordAuthentication = false`
- `KbdInteractiveAuthentication = false`
- `PermitRootLogin = "prohibit-password"`
- `StrictModes = true`

root 和 `loki-sharp` 分别从 [管理员公钥配置](../vars/ssh/default.nix) 读取授权。两者都按主机类型分组。仅在 VM 普通账号添加的 `herdr-mobile` 没有 root 权限。

| 目标 | VM 默认密钥 | 其他保留的入口 |
| --- | --- | --- |
| Server、Test、VM 三台家庭主机 | `id_mldsa44_ed25519` | `id_ed25519` 可直连普通用户和 root |
| 正式 VPS，含 OVH | `id_mldsa44_ed25519_vps` | `id_ed25519_vps` 可直连普通用户和 root |
| GitHub、GitLab、Bitbucket | `id_ed25519` | 远端账户的授权由各平台管理 |
| VPS 初始化镜像 | `id_ed25519` | [首次部署](../hosts/vps/README.md#3-首次部署)后切换到 VPS 专用密钥 |

只支持 Ed25519 的客户端按目标选择密钥。家庭主机使用 `id_ed25519`，正式 VPS 使用独立的 `id_ed25519_vps`。两组公钥互不授权。公钥末尾的注释用 `-YYMM` 记录生成年月，例如 `ed25519-2301` 和 `id_ed25519_vps-2612`。文件名保持不变。私钥只保存在管理端，仓库仅存公钥。不要把 agent 转发到被管理主机。

在 VM 仓库目录执行 `just ssh-add` 默认加载日常三把密钥，等同于 `just ssh-add daily`。也可用 `home`、`vps` 分别加载两组默认密钥，或用 `git` 加载家庭、Git 和初始化共用的 Ed25519。`just ssh-add vps-ed25519` 单独加载 VPS 的 Ed25519，`just ssh-add all` 加载全部四把。新加载的密钥有效期为 8 小时，已加载的密钥保留原到期时间。

```console
ssh root@Server-NixOS
ssh root@rescue-Server-NixOS
ssh loki-sharp@rescue-Test-NixOS
ssh root@rescue-VM-NixOS
ssh root@Vultr-JP
ssh root@rescue-Vultr-JP
ssh loki-sharp@rescue-vultr-jp.slk.moe
```

`rescue-` 别名使用对应组的 Ed25519 管理密钥，地址和端口与正常连接一致，且不复用已有会话。VPS 短名和 Colmena 域名默认仍选用 VPS 专用的 ML-DSA 混合密钥。公网 SSH 端口不变。

家庭主机及 VPS 均在入站防火墙上限制来自管理网络的新 SSH 连接。ZeroTier 只保留家庭主机的 SLK 来源，
Tailscale 拒绝清单中的其他 VPS 来源。家庭 LAN、公网入口、已有连接、VM 主动管理所有节点的路径不变。
从 VM 使用 `just tailscale-ssh-sources` 核对 Tailscale 地址，使用 `just zerotier-members` 核对 SLK 成员。
参见[家庭主机](vps-access-plan.md#p1-5b-家庭主机的-ssh-入站限制)和 [VPS](vps-access-plan.md#p1-5d-vps-之间的-ssh-入站限制) 的访问规则和验证方法。

这组配置限制单把管理员密钥泄露时的影响范围。VM 仍能管理两组主机，若 VM 被控制，已解锁的 agent 仍可能被用来登录其他主机。轮换 VPS 密钥时先追加新公钥，逐台用独立连接验证普通用户和 root，再切换客户端并撤销旧授权。回滚至过渡版本会重新授予旧密钥访问权限。

部署检查账号使用[专用命令限制](deployment-rollout.md#普通用户与-root-检查)。
在目标机用 `sshd -T -C user=healthcheck,host=localhost,addr=127.0.0.1` 查看
`ForceCommand`、`AuthorizedKeysFile`、`DisableForwarding` 和 `PermitTTY` 的生效值。

修改 SSH 或 sudo 策略后，在 Linux 部署端运行[管理权限检查](deployment-rollout.md#普通用户与-root-检查)。

```bash
just eval-test openssh-hardening deployment-health-privilege
just check deployment-ssh-identities deployment-health-ssh deployment-health-vm
```

## Nix 守护进程权限

所有 NixOS 节点和 MacbookAir 仅将 `root` 列入 `nix.settings.trusted-users`。
Colmena 继续使用 root 部署，普通用户可以使用系统已配置的二进制缓存。
MacbookAir 使用 Determinate Nix，由 nix-darwin 管理 `/etc/nix/nix.custom.conf`。
首次切换如遇已有自定义文件冲突，请先备份并将需要保留的设置合并到
`modules/darwin/nix-core.nix`，避免丢失本机配置。

## PostgreSQL 本机认证

Server-NixOS 通过 Unix socket 和 `peer` 验证操作系统身份。root、postgres 和
loki-sharp 可用 `psql -U postgres` 管理数据库。Gitea 使用同名数据库角色，
监控服务使用独立的 `postgres-exporter` 角色，启动时由 PostgreSQL 授予 `pg_monitor`。
本机 IPv4 和 IPv6 TCP 连接需要 SCRAM 密码，未使用的物理复制连接被拒绝。

切换后检查 Gitea 的 `/api/healthz` 和本机 `http://127.0.0.1:9187/metrics`
中的 `pg_up 1`。已建立的数据库连接不会因认证规则变化重新认证。

计划从 VPS 访问数据库时，参见[PostgreSQL 按应用授权方案](vps-access-plan.md#p1-5c-按应用授权-postgresql)。数据库授权部分尚未实施。

## Audit

当前 audit 模型：

- kernel audit 通过 `audit=1` 启用
- `audit_backlog_limit` 默认 1024。RackNerd-US-NY 和 OVH-CA-EAST-BHS 使用 4096，给 auditd 启动前的记录留出空间。
- `auditd` 启用
- 本地 audit 规则通过 `audit-rules-local.service` 加载
- `security.audit.enable` 有意 `mkForce false`，因为规则加载由 auditd / local service 处理

通过 `modules.base.hardening."stage-1".auditd.backlogLimit` 按主机调整
[内核启动队列](https://docs.kernel.org/6.18/admin-guide/kernel-parameters.html)。
先用 `just deploy-plan <主机名>` 确认重启范围。切换系统后，新的上限要到下次引导才生效。
在重启前记录 `lost`、`backlog` 及变化时间，重启后比对 `/proc/cmdline` 和
`auditctl -s`，确认 `auditd` 接管后没有丢失，并等待[中央监控](monitoring-runbook.md#io审计和应用盘)收到新样本。
历史丢失无法通过重启恢复，部署和健康检查均不主动清零计数。

部署后运行时检查：

```bash
auditctl -s
systemctl status audit-rules-local.service -l --no-pager
journalctl -k -b --since '-5 minutes' --no-pager |
  grep -Ei 'apparmor="DENIED"|audit.*error|audit_log_subj_ctx' ||
  echo "OK: no AppArmor/audit kernel errors"
```

相关 eval test：

- `x86_64-linux/audit-hardening`

## AppArmor

AppArmor stage 2 通过 `modules.base.hardening.stage-2` 启用。

关键不变量：

- `security.lsm` 里包含 AppArmor
- AppArmor 在 LSM 顺序中排在 `bpf` 前面
- `modules.base.hardening.stage-2.enforceProfiles` 中的每个条目都存在对应 policy
- 每个 enforce profile 的实际状态都是 `enforce`

部署后运行时检查：

```bash
aa-status

for unit in bind bird zerotierone tailscaled sing-box caddy gitea grafana alertmanager victoriametrics vmalert postgresql; do
  pid=$(systemctl show "$unit.service" -p MainPID --value 2>/dev/null)
  if test "${pid:-0}" -gt 0; then
    printf '%-20s PID=%-8s ' "$unit" "$pid"
    cat "/proc/$pid/attr/apparmor/current"
  fi
done
```

相关 eval test：

- `x86_64-linux/apparmor-enforcement`
- `x86_64-linux/server-apparmor-profiles`

## 防火墙和公网暴露面

防火墙基线：

- `networking.nftables.enable = true`
- legacy `networking.firewall.enable = false`
- nftables 先检查入接口和来源限制，再放行主机元数据声明的 SSH TCP 端口
- input 和 forward 链先检查 DN42 与 Podman 的接口限制，再执行通用的已建立连接、端口和路由放行规则
- 其他转发流量默认计数并丢弃
- 公网节点只暴露 flake metadata 中声明的预期 TCP 端口

相关 eval test：

- `x86_64-linux/firewall-enabled`
- `x86_64-linux/forward-firewall`
- `x86_64-linux/public-ssh-port`
- `x86_64-linux/proxy-egress`

### DN42 隧道和容器网络

七台 DN42 节点都拒绝未声明的 `dn42-*` 接口进入本机或参与转发。当前只有 Vultr-JP
配置了外部隧道。新增邻居时更新其 `services.dn42` 条目，核对双方隧道地址和路由。
WireGuard 的 [AllowedIPs](https://www.wireguard.com/#cryptokey-routing) 保留动态路由所需的地址范围。
收到隧道内的包后，主机按以下条件处理。

- BGP 限定在对应接口、邻居地址和本机隧道地址之间，包含 IPv6 链路本地会话。
- 本机 DN42 地址和任播地址保留 DNS、ping 和必要回包。隧道内不能主动连接 SSH、代理或监控端口。
- 对等体间中转需要符合 DN42 地址范围。源地址的[反向路由](https://netfilter.org/projects/nftables/manpage.html)
  可以经过任一已声明的 DN42 隧道。管理地址、本站地址段和容器网段不能当作外部中转地址。
- 经 ZeroTier 仅允许清单中其他路由节点以各自的 DN42 地址发起访问，允许相应回包和对这些地址的 ping。
  不允许 DN42 对等体主动连接管理网、家庭网或公网。

Vultr-JP 的 Sunnet 设置 `peering.mpbgp = true`。一条 IPv6 链路本地 BGP 会话通过
[扩展下一跳](https://www.rfc-editor.org/rfc/rfc8950.html) 交换 IPv4 和 IPv6 路由。
WireGuard 保留 IPv4 点对点地址，防火墙只为这个邻居的 IPv6 会话放行 TCP 179。
Chimon 继续使用两条独立会话。用 `just eval-test dn42-peering forward-firewall` 和
`just check network-boundaries` 检查配置。在 Vultr-JP 上核对
`birdc show protocols all dn42_sunnet_v6` 中两个通道均为 UP，分别检查导入、导出数量，
再用 `ip -4 route show proto bird dev dn42-sunnet` 确认 IPv4 路由已进入内核。

Server-NixOS 只为声明的 Podman 客户端开放以下路径。两座网桥均使用 IPv4。

| 来源 | 可主动连接的目标 |
| --- | --- |
| Homepage | 本网桥 DNS，网关和 Server 本机 LAN 地址上的 HTTPS，公网 TCP 443 |
| Sub2API | 本网桥 DNS、网关的 PostgreSQL、同一网桥的 Redis、公网 TCP 443 |
| Redis | 不开放到宿主机和其他网络的主动连接 |

公网出口限于主网卡。私网、共享地址、链路本地、云元数据和其他保留地址先行丢弃，未开放 IPv6 转发。
宿主机仍能通过回环映射访问 Homepage 和 Sub2API。新增对外发布端口时需要单独声明入站路径，
单有 DNAT 映射不会放行转发。这里控制的是宿主机收包和路由转发。
[同桥二层通信](https://docs.kernel.org/networking/bridge.html#bridge-netfilter)不经过普通 inet 转发链，
新增不受信任的容器应分配到独立网桥。使用宿主机网络的容器也不受这些网桥规则约束。

运行 `just check network-boundaries test-lan-isolation`
可在隔离虚拟机中复测。部署后在日本节点核对 `birdc show protocols` 和两条隧道的邻接情况，
在 Server 核对 Homepage 的四项检查、Sub2API 健康页、Redis 与 PostgreSQL 连接。
通过 `sudo nft list table inet filter` 查看各条丢弃规则的计数，避免清空 Netavark 或流量统计的动态表。

### Test-NixOS 的家庭网隔离

Test 在 `networking.nftables.localOnlyInterfaces` 中声明家庭网卡 `ens18`。
任何经过这张网卡转发的 IPv4 和 IPv6 包都会在连接状态放行前丢弃，包括已有连接。
把 Test 设为子网路由器或上网网关的客户端将无法再经它转发。
Test 仍能用家庭网访问自己的网关，SSH、Factorio 等本机服务沿用各自的入站规则。

BIRD 的 SLK OSPF 导出过滤器按出接口拒绝家庭路由，防止家庭 IPv6 前缀落入 DN42 的地址范围时被发布。
换网卡时应同步核对主机清单中的 `iface` 和实际接口名。在 Test 上执行以下命令，
确认两条 `ens18` 丢弃规则先于 `established` 放行，两次 BIRD 查询都应没有路由条目。

```bash
sudo nft list chain inet filter forward
sudo birdc 'show route export slk_ospf_v4 where ifname = "ens18"'
sudo birdc 'show route export slk_ospf_v6 where ifname = "ens18"'
```

在仓库中运行 `just check test-lan-isolation` 可在隔离虚拟机中验证双向转发和路由发布。
本机进程发起的流量不经过 forward 链。如果 Test 本身失陷，保护同一局域网内的设备仍需在上游交换机或网关上分区并限制跨区访问。

### ZeroTier 成员授权

OVH 上的 SLK-NET 控制器按主机清单中的节点 ID 授权。主机退役或换钥时，先确认新身份
已上线，再按旧 ID 在控制器[撤销授权](https://docs.zerotier.com/controller/#deauthorize-member)。
名称和 IP 地址都可能复用。仅从 Git 删除节点不会撤销控制器里的历史授权。

在 VM 上执行 `just zerotier-members` 可用现有健康检查账号核对控制器，不需要加载
VPS 管理密钥。`just deploy-health OVH-CA-EAST-BHS` 的 ZeroTier 项也包含这项检查。
两条命令都以 OVH **已经部署**的清单为准。未授权的历史记录可保留。

- `extra` 表示仍获授权的清单外 ID，`missing` 表示清单内 ID 缺失或未获授权。
- `changed` 表示名称、分配地址、自动分配设置或桥接权限不符。地址顺序不影响结果。
- 检查只读，发现差异时返回失败。核查 ID 和用途后再处理，避免误撤换钥期间的管理入口。

修改检查逻辑时运行 `just check zerotier-controller-members deployment-health-ssh`，
修改主机清单时运行 `just eval-test zerotier-controller-routes host-metadata`。

### VPS 代理出口

六台 VPS 上的 sing-box 先解析域名，再按目的地址拒绝内网连接。独立的 nftables 表
`inet proxy_egress` 通过 [套接字的用户身份](https://netfilter.org/projects/nftables/manpage.html)
检查实际发包目的地，涵盖 TCP 和 UDP。规则适用于 `sing-box` 服务账号。
入站代理客户端的回包和指定的系统、Tailscale DNS 解析器有单独例外。

- 家庭私网、家庭公网 IPv6 前缀、回环、链路本地、常用云元数据地址、ZeroTier、Tailscale、DN42 和 Loki-Net 禁止主动访问。
- 主机清单中各 VPS 公网地址的 SSH 端口也被限制。SSH 客户端若通过这些代理管理 VPS，需要改为直连或通过已有 VPN 登录。
- 服务清空上游单元继承的[权限集合](https://man7.org/linux/man-pages/man5/systemd.exec.5.html)，只保留 `CAP_NET_BIND_SERVICE`。主机 root、其他账号和其他服务仍受各自策略约束。

#### 本机 IPv6 前缀文件

真实家庭公网前缀仅保存在各 VPS 的 `/var/lib/sing-box-egress/home-v6.nft`。
目录和文件均由 root 持有，权限分别为 `0700` 和 `0600`。该目录只放受信任的 nftables 集合内容，
不要在里面保存其他以 `.nft` 结尾的文件。缺少前缀文件或文件为空时，代理无法启动。

下面用文档保留地址示意文件格式。实际部署需替换为网关当前委派的 IPv6 网段。

```nft
elements = { 2001:db8:1234:5600::/56 };
```

运营商更换前缀后，更新每台 VPS 上的文件。过渡期可同时列出旧、新前缀，用逗号分隔。
先验证完整规则，再重载防火墙并在本机核对集合。不要将含真实地址的输出提交到 Git。

```bash
rules=$(sed -nE 's,^ExecReload=(.*/[^/]*-nftables-rules)$,\1,p' /etc/systemd/system/nftables.service)
sudo nft --check --file "$rules" && sudo systemctl reload nftables
sudo nft list set inet proxy_egress home6
sudo nft list chain inet proxy_egress proxy_out
systemctl show sing-box -p ActiveState -p NoNewPrivileges -p CapabilityBoundingSet
```

在仓库执行 `just check proxy-egress` 可在断网虚拟机中测试
VLESS、Hysteria2、系统权限和 IPv4、IPv6 访问限制。测试凭据仅在虚拟机内生成。

### 公网暴露面检查

```bash
just public-exposure
```

这个命令必须从不在当前 LAN、VPN、ZeroTier、Tailscale 内的外部机器运行。内部或受信路径扫描可能绕过真实公网防火墙路径，产生误报。

如果需要全端口扫描，可以直接调用 Nu 函数：

```bash
nu -c 'use ./utils.nu *; public-exposure --full'
```

## 部署后 smoke test

在已部署的目标节点上运行：

```bash
just smoke
```

也可以缩小 journal 检查窗口：

```bash
just smoke "-2 minutes"
```

这个检查会覆盖：

- `/run/current-system` 是否等于 `/run/booted-system`
- 是否存在 failed systemd units
- AppArmor LSM 是否启用
- 最近 AppArmor / audit kernel log 是否有异常
- 以 root 运行时 audit 状态是否健康
- 已知服务的 AppArmor label 是否可见
- BIRD、ZeroTier、Tailscale 服务启用时，对应 CLI 是否可用

## SOPS 接收者授权

私有 `nix-secrets` 仓库的 `.sops.yaml` 按文件授权：保留个人管理身份
`LokiSharp` 和 `recovery_key`，其他接收者只包含实际声明使用该文件的主机。

- LUKS 解锁密钥、Grafana 和服务端 TLS 私钥仅授权 Server。Factorio 的两份 RCON 密码仍按主机分开，VM 可以读取这两份。
- `server/cloudflare-api-token.yaml` 仅保留管理和恢复身份。所有主机都停止接收该 Token，Caddy 和 PostgreSQL 继续使用本地证书。
  `just check secrets-schema` 检查各主机的声明。使用私库输入时还会核对创建规则和密文接收者。
  轮换 SOPS 数据密钥后，旧版本中的 Token 仍可能有效。需要使旧值失效时，须在 Cloudflare 侧另行轮换或吊销。
- [监控入口](monitoring-runbook.md#监控入口和凭据)的密码只授权管理和恢复身份。Server 只接收 bcrypt 哈希，OVH 和 Homepage 无需凭据。
- SMTP 授权 Server 和 OVH；代理凭据授权使用代理服务的 VPS。
- 在路由节点中，只有 Vultr-JP 接收 `server/wg-priv.yaml` 和 `server/bird-bgp-password.yaml`。
  前者供日本的两条 DN42 隧道使用，后者供 Vultr 上游 BGP 使用。MoeDove-TPE 使用独立的
  `server/moedove-bgp.yaml`。Test 通过持久化主机身份读取自己的 Factorio RCON 密码。
- GPG 子密钥文件授权 MacbookAir；CA 私钥与已停用服务的归档文件仅保留管理和恢复身份。
- 每份 healthcheck SSH 私钥只授权对应的 VM-NixOS 或 MacbookAir，以及管理和恢复身份。轮换流程见[部署文档](deployment-rollout.md#健康检查密钥轮换)。

新增秘密消费者时，必须同时更新接收者规则和文件元数据，并验证目标节点可解密。
移除接收者时按 [SOPS 密钥管理说明](https://getsops.io/docs/usage/key-management/)轮换文件数据密钥。
旧 Git 提交和旧系统代仍可能含有原接收者能解密的密文。若需使旧凭据失效，还要和对等方协调更换实际的网络私钥或密码。

### 路由凭据变更验收

将新凭据声明放在使用它的主机模块中。新增外部隧道的机器应使用独立私钥和独立密文，
不要复用其他节点的 WireGuard 私钥。仅参与内部路由无需领取外部隧道或上游口令。

- `just eval-test routing-secrets` 检查两份文件的目标主机、BGP 模板和实际引用。
- 用私库输入运行 `just check secrets-schema secrets-manifests`，
  检查首条匹配的 SOPS 创建规则、现有密文接收者及安装清单。公共 CI 使用占位文件，无法代替私库授权检查。
- 部署后核对 `/run/secrets` 及 `/run/secrets.d` 各代中的文件名，确认闲置私钥、口令和渲染模板已移除。
  通过 `wg show interfaces`、`birdc show protocols` 和 `just deploy-health` 复查隧道、路由和服务。
  回退到变更前的系统代可能恢复旧分发范围。

## 回滚

如果部署后出现服务故障：

```bash
sudo nixos-rebuild switch --rollback
systemctl --failed --no-pager
just smoke
```

如果远程部署影响 SSH，需要通过控制台或带外管理入口切换回上一个已知可用 generation。

## 内部 BGP 与 Sub2API 上游

iBGP 入站规则使用与 BIRD 相同的邻居清单，仅允许从 `zt-slk0` 进入、源为已声明邻居、
目的为本机 SLK IPv6 的 TCP 179 流量。排查重连时同时检查两端的 `birdc show protocols`
和 `ss -ton6`，已有连接可能在缺失新连接规则的情况下保持正常。

Sub2API 在 Redis 返回 PONG 且持久化信息显示 `loading:0` 后启动。已启用 URL 白名单，
限制为当前 OpenAI 和 Grok 上游，并禁用私有地址和不安全 HTTP。新增供应商或自定义转发地址前，
先审查域名并更新 `hosts/server-nixos/services/sub2api.nix` 和对应回归测试。
