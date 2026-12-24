# 金丝雀部署与健康检查

仓库使用 `utils.nu` 中的 Nushell 函数统一执行远程部署和验收。部署清单没有手写节点地址：SSH 目标来自 Colmena，角色、功能、网络地址和必检服务来自 NixOS 配置与 `host.nix` 元数据。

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

`deploy-test` 和 `deploy-all` 默认先执行：

```console
nix flake check --all-systems --no-build --show-trace
```

实际部署要求 Git 工作区干净。请先提交或暂存修改，避免 Colmena 部署一个无法追溯的工作树快照。只读的 `deploy-health` 不受此限制。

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

每次健康检查使用进程独立的 SSH control socket，避免复用上次运行遗留的失效连接。如果当前复用连接仍发生 mux/control-master 错误，检查会自动改用全新非复用连接重试一次；认证、网络和远端命令的真实错误不会触发该降级。

当前已知的 D-Bus `Ignoring duplicate name` 和公网 SSH pre-auth 连接重置会从日志失败条件中排除。
AppArmor、audit、内核或服务产生的其他高优先级日志仍会阻止发布通过。

## 普通用户与 root 检查

健康检查通过专用普通用户 `healthcheck` 建立 SSH 连接。该用户只允许 SSH key 登录，不属于 `wheel`，也不是 Nix trusted user。该账户不负责部署，Colmena 仍使用各节点配置的 `targetUser` 完成构建切换。以下检查不提权：

- 主机名、systemd 状态和必检单元；
- 当前与已启动内核比较；
- 本地 DNS 和 HTTP 探针。

只有确实需要特权的操作通过 `sudo -n deployment-health-root` 执行：

- audit 状态；
- 当前启动的高优先级 journal；
- BIRD 控制套接字；
- ZeroTier 控制套接字；
- 以 `postgres` 用户执行只读的 `SELECT 1`。

`deployment-health-root` 由 Nix 生成到不可变 store 路径，只接受上述固定动作和 1–1440 分钟的日志窗口。sudoers 仅允许 `healthcheck` 执行该 helper，不允许它执行任意 root 命令。所有提权调用都使用 `sudo -n`，配置错误时立即失败，不会询问或保存密码。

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

`--skip-check` 只适合已经单独执行过完整 flake 检查的情况。完整发布时应优先保留默认预检。

## 首次启用专用健康检查密钥

VM-NixOS 和 MacbookAir 各使用一把 Ed25519 私钥。SOPS 将当前版本安装为
`/run/secrets/healthcheck-ssh`，仅供日常用户读取（0400）。所有 NixOS 节点的
`healthcheck` 账号只接受 `vars/healthcheck.nix` 列出的公钥。公钥带有 `restrict`，
禁止转发和分配终端，仍允许以该普通用户执行非交互命令。root 部署密钥不变。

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
