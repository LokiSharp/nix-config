# 金丝雀部署与健康检查

仓库使用 `utils.nu` 中的 Nushell 函数统一执行远程部署和验收。部署清单没有手写节点地址：SSH 目标来自 Colmena，角色、功能、网络地址和必检服务来自 NixOS 配置与 `host.nix` 元数据。

## 按修改类型选择检查

先找出受影响的主机和服务，再按下表选择检查。多类改动一起发布时合并相关检查，按风险最高的一项安排部署。
例如，`flake.lock` 只更新 `mysecrets` 时按密钥分发检查，更新基础包集影响多种角色时扩大求值和构建范围。
耗时按缓存正常的情况估算。首次构建和虚拟机测试可能更久，验收通过才能继续。

| 修改类型 | 部署前检查 | 部署范围与验收 | 参考耗时 |
| --- | --- | --- | --- |
| 纯文档，未被构建引用 | `git diff --check HEAD`，核对链接、锚点和命令 | 无需手动跑 Nix 测试或部署 | — |
| 普通配置，如单机日志保留天数 | 跑对应求值测试，如 `just eval-test log-retention`。缺少测试时直接求值目标配置项 | 只切换受影响主机，检查健康状态和配置是否生效 | 1–3 分钟 |
| 单机服务，如中心告警规则 | 跑相关求值测试和服务专用检查，部署命令负责构建系统 | 只部署该节点，检查健康状态并验证实际功能，如规则加载和求值 | 2–5 分钟 |
| 多机共享模块，如节点 exporter | 按受影响角色选测试，每种角色核对一台代表机的配置 | 先验收一台，再分批部署其余受影响节点 | 5–10 分钟 |
| 公共基础模块、跨平台输出或大范围依赖升级 | 跑 `just test` 和 `just flake-check`，构建受影响平台的代表配置 | 按实际影响范围发布，NixOS 全网变更用 `just deploy-all`，Darwin 单独验证 | 视构建量而定 |
| SSH、sudo、防火墙、路由、密钥、内核或启动配置 | 跑完整的相关专项检查，记录部署前状态，确认备用管理入口和回滚方案 | 单台先行，每批验证管理连接和变更目标后再继续 | 10–15 分钟 |

### 选择专项检查

`just eval-test` 列出本机平台的求值测试，`just check` 列出构建检查。带名称时只执行选中的项目。
例如[修改主机告警规则](monitoring-runbook.md#修改告警规则)后，在 Linux 部署端运行以下两条命令。

```console
just eval-test node-exporter-alerts
just check monitoring-rules
```

同类项目用空格分隔，一次交给 Nix 执行。例如 `just check secrets-schema secrets-manifests`。
求值测试结果为 `false`、名称不存在或构建失败都会返回非零退出码。构建检查使用 `--no-link`，保留现有的 `result` 链接。

- 改**部署顺序**时跑 `deployment-rollout`，改 **SSH 重试**时跑 `deployment-ssh-resilience`。只改客户端逻辑且目标系统未变时，无需切换节点。
- 改**健康检查命令**时跑 `deployment-health-ssh`。改 **SSH 或 sudo 策略**时同时跑 `deployment-health-ssh` 和 `deployment-health-vm`。调整管理端选钥时加跑 `deployment-ssh-identities`。保留现有会话，用新连接分别验证管理员和健康检查账号。
- 改**网络策略**时，按范围选择 `network-boundaries`、`test-lan-isolation`、`proxy-egress` 或 `loki-net-ibgp-export`。按[安全基线](security-baseline.md)验证应放行和应拒绝的流量，涉及路由时核对邻接与导出前缀。
- 改**密钥分发**时，用锁定的私库输入检查密文和安装清单。路由凭据另跑 `just eval-test routing-secrets`，按[路由凭据变更验收](security-baseline.md#路由凭据变更验收)确认授权节点能使用凭据，撤权节点不再保留旧文件。

### 控制部署范围和重复检查

代码、输入和目标配置相同时，**部署前的同一项测试只手动跑一次**。提交前后内容一致时无需重复全套测试。每批切换后仍需验收实际运行状态。
输入或配置改变、检查失败或结果不确定时重跑相关项。保留 Git hooks 和部署命令自带的检查，已覆盖的项目无需提前手动再跑。
[GitHub Actions](../.github/workflows/flake_evaltests.yml) 负责公共样例回归，无法验证私库的实际授权。

- **单机发布**用 `just --list` 查对应命令。例如 `just Server-NixOS` 自带重启预检和构建，切换后需另跑 `just deploy-health Server-NixOS` 和服务功能检查。
- **部分节点发布**优先选能覆盖改动的 `Test-NixOS`，否则选一台受影响的代表机。首台通过后，每批建议并行部署至多两台相互独立的节点，再用 `just deploy-health` 加该批主机名验收。
- **全网发布**直接用 `just deploy-all`，无需提前跑 `just deploy-test`。Test 通过后，其余节点默认并行度为 2，全部切换后统一验收。需要逐批验收时，使用单机命令分批执行。
- **高风险变更**在切换前用 `just deploy-health` 指定目标机记录基线。涉及内核或启动配置时，先用 `just deploy-plan` 汇总所有目标，告知需要重启的节点并确认后再切换。检查失败、管理连接异常或出现意外变化时停止扩大发布，对照基线排查，必要时按[回滚说明](security-baseline.md#回滚)恢复。

## 部署前查看重启需求

在工作区有未提交改动时也能预览。省略主机名会检查全部节点。

```console
just deploy-plan
just deploy-plan Test-NixOS VM-NixOS
```

预览只求值目标配置并读取节点状态，不构建系统、不切换配置、不重启。
能判断所有节点时返回 0，包含需要重启的情况。无法判断时返回非零。
部署命令会重新检查，无需事先运行预览。

`deploy-all` 在切换 Test 之前检查全部节点，`deploy-test` 只检查 Test。
终端会列出受影响的节点、当前和目标内核版本、原因。示例输出如下。

```text
[WARN] 部署后需要重启 2/9 台，其中本次变更 1 台，已有待重启 1 台。
  [本次变更] Server-NixOS  6.18.66 → 6.18.70  ·  内核版本、initrd
  [已有待重启] VM-NixOS  6.18.70 → 6.18.70  ·  内核启动参数
```

- **本次变更**会暂停一次。输入 `y` 或 `yes` 后继续部署，直接回车取消。确认只适用于本次部署，所有命令都不会自动重启。
- **已有待重启**表示节点已切换到目标启动配置，但当前仍在运行旧配置。只有这类提示时继续部署。
- **无法判断**时停止部署，包括 SSH 失败、主机名不符和启动信息缺失。确认选项无法跳过这些错误。

非交互环境默认在需要确认时退出。查看预览并确认后，可为单次命令设置环境变量。

```console
NIX_REBOOT_ACK=1 just deploy-all
```

判断依据与 `node_reboot_required` 一致。使用 `uname -r` 和 `/run/booted-system/boot.json`，
比较目标内核版本、内核镜像的 Nix store 路径、按顺序排列的启动参数和 initrd 路径。
再用 `/run/current-system/boot.json` 区分已有待重启项。即使内核版本号不变，
内核重新构建也会提示。仅更新用户空间不会触发。部署后的监控和邮件规则保持不变。

预览和金丝雀流程使用只读 healthcheck 账号。单机及 `NodeSet-*` 快捷命令使用原有
Colmena 部署账号读取状态，`*-local` 直接读取本机状态。直接执行底层
`colmena apply` 或 `nixos-rebuild switch` 会绕过仓库的预检。

## 常用命令

从 VM 管理时可用 `just ssh-add` 加载三把日常密钥。VPS 的 Ed25519 备用密钥可用 `just ssh-add vps-ed25519` 单独加载，也可用 `just ssh-add all` 加载[全部四把密钥](security-baseline.md#ssh)。仅当目标仍在运行初始化镜像时，使用 [`just deploy-bootstrap <HostName>`](../hosts/vps/README.md#3-首次部署)。

只执行健康检查，不修改远端配置：

```console
just deploy-health
just deploy-health Test-NixOS Server-NixOS
```

只部署 Test 金丝雀：

```console
just deploy-test
```

完整发布：

```console
just deploy-all
```

`deploy-test` 和 `deploy-all` 默认先做全平台求值，再构建四项 Linux 检查
`eval-tests`、`deployment-rollout`、`deployment-ssh-resilience` 和 `deployment-health-ssh`。
需要单独排查求值问题时可运行以下命令。

```console
just flake-check
```

部署前应保持 Git 工作区干净。提交本次改动，用 `git stash` 收起无关修改。`deploy-test` 和 `deploy-all` 会强制检查工作区，只读的 `deploy-health` 不受此限制。

`deploy-all` 随后的顺序固定为：

1. 汇总全部节点的重启需求，必要时等待确认。
2. 部署 `Test-NixOS`。
3. 验证 Test 的系统、服务、路由、DNS 和日志。
4. 只有 Test 完全通过才部署其余节点。
5. 对所有节点执行最终健康检查。

Colmena 默认并行度为 2，可以在网络和构建资源允许时调整：

```console
just deploy-test 4
just deploy-all 4
```

## 健康检查内容

通用检查包括：

- SSH 连接和远端主机名；
- `systemctl is-system-running` 与失败单元；
- 当前闭包内核与已启动内核是否一致；不一致时提示需要重启，但不单独阻断 switch 部署；
- 逐项核对必检 systemd 单元，所有单元都必须为 `active`，返回状态数量不符也会阻止发布；
- audit lost/backlog 计数；
- ZeroTier `ONLINE` 状态；
- 在运行 BIRD 的节点上，逐项核对 `requiredBirdProtocols` 中的 Loki-Net iBGP 会话和 SLK OSPF 协议，清单为空、缺少协议、协议重复或类型不符均会阻止发布。已加载的 iBGP 会话未达到 `up / Established` 时仅打印警告。OSPF 必须达到 `up / Running`，不检查邻居是否达到 `Full`；
- DN42 anycast DNS 节点的本地 SOA 查询；
- PostgreSQL 查询，以及 Gitea、Grafana、VictoriaMetrics、Alertmanager 和 Homepage 的本地 HTTP 探测；
- 当前启动中、部署时间窗口内 priority 0..3 的 journal 日志。

部署验收不执行跨节点 ping 或丢包率测试。涉及网络配置变更时，应另外执行针对性的连通性检查。SSH 会复用连接并自动重试，减少公网瞬时握手失败导致的误报。

重启预览只用一次独立连接。切换后的健康检查重新认证，确保验收使用新的 sshd 配置和程序路径。
同轮检查使用进程独立的 SSH control socket。发生 mux/control-master 错误时，检查会自动改用全新非复用连接重试一次。认证、网络和远端命令的真实错误不会触发该降级。

当前已知的 D-Bus `Ignoring duplicate name` 和公网 SSH pre-auth 连接重置会从日志失败条件中排除。
AppArmor、audit、内核或服务产生的其他高优先级日志仍会阻止发布通过。
更新后的目标机只返回日志检查结果。排障时用管理员身份在目标机执行
`journalctl -b --since '-15 minutes' --priority=0..3 --no-pager` 查看原文。

## 普通用户与 root 检查

健康检查通过专用普通用户 `healthcheck` 建立 SSH 连接。该用户只允许公钥登录，不属于 `wheel`，也不是 Nix trusted user。Colmena 仍使用各节点配置的 `targetUser` 完成构建切换。

目标机通过 [OpenSSH 的 `Match User` 和 `ForceCommand`](https://man.openbsd.org/sshd_config#ForceCommand)
将该账号的请求交给专用登录程序。它逐字匹配 `utils.nu` 发出的请求，按本机配置选择固定程序和参数。
服务清单、探针地址、DNS 查询和特权动作均由目标机决定。SSH 客户端不能传入其他命令、
任意 URL 或自选服务名。交互式 shell、文件传输、终端分配和转发均禁用。

以下检查不提权。

- 主机名、systemd 状态和必检单元；
- 重启预览所需的内核版本、启动描述及内核路径；
- 已启用的本地 DNS 检查和已登记的回环 HTTP 探针。HTTP 只检查成功状态，不回传响应正文。

只有确实需要特权的操作通过 `sudo -n deployment-health-root` 执行：

- audit 状态；
- 当前启动的高优先级 journal；
- BIRD 控制套接字；
- ZeroTier 控制套接字；
- 以 `postgres` 用户执行只读的 `SELECT 1`。

`deployment-health-root` 由 Nix 生成到不可变 store 路径，只接受上述固定动作和 1–1440 分钟的日志窗口。sudoers 仅允许 `healthcheck` 执行该 helper，不允许它执行任意 root 命令。所有提权调用都使用 `sudo -n`，配置错误时立即失败，不会询问或保存密码。

修改健康检查命令时同步更新 `modules/nixos/base/health/ssh-command.nix` 和 `utils.nu`。
发布前执行 `just check deployment-health-ssh`，
它会逐机检查 sshd 生效设置，模拟现有发布客户端，并验证未登记的请求被拒绝。
修改 SSH 或 sudo 策略时，另运行 `just check deployment-health-vm`。
该测试只在临时虚拟机内生成密钥，通过真实 SSH 验证管理员登录、健康检查、日志脱敏及拒绝场景。
切换后用新连接执行 `just deploy-plan Test-NixOS` 和 `just deploy-health Test-NixOS`。
若本地清单与目标系统的服务或 URL 已不同，先确认双方部署版本，再检查限制程序。

## 数据来源

flake 输出 `deploymentHostMetadata`，包含健康检查所需的结构化数据：

```console
nix eval .#deploymentHostMetadata --json
```

SSH 的 `targetHost`、`targetPort` 和部署用 `targetUser` 在运行时通过 `colmena eval` 获取；端口来自主机元数据的 `sshPort`，健康检查用户来自 `myvars.healthcheckUsername`。服务模块通过 `deployment.healthChecks.requiredUnits` 声明必检 systemd unit，通过 `deployment.healthChecks.httpProbes` 声明本地 HTTP 探针。这些声明会一起导出到 `deploymentHostMetadata`，因此新增服务时不需要再修改 Nushell 中的集中式服务或 URL 清单。

## 直接使用 Nushell

需要调试参数时可以直接加载函数：

```console
nu -c 'use ./utils.nu *; deployment-health --since "-1 hour" Test-NixOS'
nu -c 'use ./utils.nu *; deployment-test --skip-check --parallel 2'
```

`--skip-check` 会同时跳过全平台求值和上述四项 Linux 检查。仅在同一版本和输入已单独通过全部这些检查时使用。完整发布时应优先保留默认预检。

## 首次启用专用健康检查密钥

VM-NixOS 和 MacbookAir 各使用一把 Ed25519 私钥。SOPS 将当前版本安装为
`/run/secrets/healthcheck-ssh`，仅供日常用户读取（0400）。所有 NixOS 节点的
`healthcheck` 账号只接受 `vars/healthcheck.nix` 列出的公钥。sshd 只读取系统生成的
`/etc/ssh/authorized_keys.d/healthcheck`，忽略个人目录里的公钥和 SSH 启动脚本。
所有公钥保留 `restrict`。root 部署密钥不变。

首次迁移需先让部署端拿到密钥。提交配置后，在原有管理员 SSH 连接仍可用时，
用 Colmena 单独更新 VM-NixOS（`colmena apply --on VM-NixOS`），在 VM 上执行
`just deploy-health VM-NixOS`，确认专用密钥可用。随后从 VM 执行
`just deploy-all`，由 Test-NixOS 先验收，再更新其他节点。MacbookAir 另行切换
Darwin 配置。未迁移的目标不会接受新密钥，旧客户端也无法检查已迁移的目标。

两端的首次连接和重试都使用 `ssh -F /etc/ssh/healthcheck.conf`，不读取个人 SSH
配置或使用 agent。需要额外的跳板或主机别名时，在 `secrets/healthcheck-client.nix`
中声明。保留 SSH 主机验证。Mac 上可直接验证登录，例如
`ssh -F /etc/ssh/healthcheck.conf -o BatchMode=yes healthcheck@Test-NixOS hostname`。

## 健康检查密钥轮换

每次轮换一个客户端。以 VM 从 v1 切换到 v2 为例，Mac 使用 `MacbookAir` 替换主机名。
在受信任的机器上准备好 `sops`、`jq` 和 `ssh-keygen`，从主仓库执行

```console
scripts/new-healthcheck-key ~/codes/nix-secrets VM-NixOS v2
```

脚本只新增带版本号的密文、公钥和 CI 占位文件。临时私钥用完即清理，Linux 可将
`TMPDIR` 设为 `/dev/shm`。版本号不得重用。发布每个阶段前均需提交主仓库变更。

1. 在私有仓库提交并推送新密文，再执行 `just upp mysecrets`。将 `vars/healthcheck.nix`
   中的 VM 版本改为 `[ "v1" "v2" ]`，连同公钥、CI 占位文件及锁文件提交。
   执行 `just deploy-all`，确保所有目标接受两把公钥。列表首项仍是客户端使用的版本。
2. 改为 `[ "v2" "v1" ]`，更新对应客户端。VM 执行 `just deploy-all` 后重新运行
   `just deploy-health`，Mac 切换后用专用配置逐台验证。旧公钥仍有效，验证失败时可切回 v1。
3. 全部验证通过后只保留 `[ "v2" ]`，重新发布到所有节点，撤销旧公钥。
   删除退役密文时同步更新锁文件并清理对应公钥和 CI 占位文件。
   若旧私钥疑似泄露，应尽快撤销旧公钥，并避免回滚到仍授权该密钥的系统代。
