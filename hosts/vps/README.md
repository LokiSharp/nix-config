# VPS 安装说明

这些步骤适用于采用仓库 VPS Disko 与 impermanence 布局的新节点。执行前必须确认目标
磁盘设备，Disko 会重建分区和文件系统。

## 1. 部署基础系统

使用 `nixos-bootstrap` 生成并部署基础镜像。首次启动后确认：

- 主机能够通过 SSH 登录；
- `/persistent`、`/snapshots` 和 `/swap` 正确挂载；
- 实际磁盘设备与 `hosts/vps/disko-config/` 一致。

## 2. 创建 swapfile

扩容完成后，在 Btrfs `/swap` 子卷创建 swapfile。容量应不小于根目录 tmpfs 的预期峰值：

```console
sudo btrfs filesystem mkswapfile --size 4G /swap/swapfile
sudo swapon /swap/swapfile
```

## 3. 首次部署

启用 Tailscale 的 VPS 需要在 `host.nix` 填写该设备已获分配的[双栈地址](../../docs/host-metadata-and-tags.md#一致性约束)。
新设备尚未注册时，可以先不启用该功能。通过控制台或公网 SSH 保留管理入口，
在初始系统上注册 Tailscale 并持久化设备状态后，填入地址并启用服务。
在 VM 上用 `just tailscale-ssh-sources` 核对，再更新家庭主机和其他 VPS 的[SSH 入站规则](../../docs/vps-access-plan.md)。

启用 sing-box 的节点需要先按[代理出口说明](../../docs/security-baseline.md#本机-ipv6-前缀文件)
准备本机前缀文件。使用 impermanence 时确认文件已经写入持久化的 `/var/lib`，
并验证目标系统可在 `/var/lib/sing-box-egress/home-v6.nft` 读取它。

在管理 VM 上先通过提供商控制台核对初始化镜像的 SSH 主机指纹，将验证过的主机密钥记入对应部署域名的 `known_hosts`。镜像主机名必须是 `bootstrap`。新机的管理员公钥和所需 SOPS 解密授权应在切换前就绪。

```console
just ssh-add git
just ssh-add vps
just ssh-add vps-ed25519
just deploy-bootstrap <HostName>
ssh root@<HostName> hostname
ssh root@rescue-<HostName> hostname
```

`deploy-bootstrap` 只接受单台 VPS 的准确名称。预检和 Colmena 使用 [初始化 SSH 配置](../../nixos-bootstrap/ssh_config) 指定 `id_ed25519`，继续执行主机密钥校验和重启预检。首次切换后保留控制台，分别用默认的 `id_mldsa44_ed25519_vps` 和备用的 `id_ed25519_vps` 新建连接，确认两者都可用再关闭旧会话。之后使用常规的 `just <HostName>`。

部署后重启一次，使节点生成最终的 machine-id 和 SSH host keys。

## 4. 初始化持久化目录

确认 `/persistent` 已挂载后保存 machine-id、SSH host keys 和用户目录：

```console
sudo install -d -m 0755 /persistent/etc
sudo mv /etc/machine-id /persistent/etc/machine-id
sudo install -d -m 0755 /persistent/etc/ssh
sudo cp -a /etc/ssh/. /persistent/etc/ssh/
sudo install -d -o loki-sharp -g loki-sharp -m 0700 /persistent/home/loki-sharp
```

执行前如果目标文件已经存在，应先核对内容，不要覆盖已有 machine-id 或 host keys。

## 5. 配置 secrets

将节点的 `/etc/ssh/ssh_host_ed25519_key.pub` 加入私有 `nix-secrets` 仓库，并按该节点
需要的 SOPS recipients 重新加密 secrets。推送私有仓库后，在本仓库更新 input：

```console
just upp mysecrets
```

不要把私钥、解密内容或真实凭据提交到本仓库。

## 6. 最终部署与检查

重新部署并重启节点：

```console
just <HostName>
ssh root@<HostName> systemctl reboot
```

节点恢复后执行配置派生的健康检查：

```console
just deploy-health <HostName>
```

至少确认：

- systemd 无失败 unit；
- 当前内核与系统闭包一致；
- audit、ZeroTier、BIRD 和 DNS 检查通过；
- `/persistent` 与 `/snapshots` 挂载正确；
- Btrfs 快照和磁盘健康定时器正常；
- 最近部署窗口没有意外的 priority 0–3 日志。

快照保留、Btrfs scrub 和日常排查命令参见
[存储、快照与磁盘健康](../../docs/storage-and-snapshots.md)。
