# Flake 输出

### 执行测试

求值测试比较配置的实际值和预期值，无需构建系统。`just eval-test` 列出本机平台的测试，带名称时只运行选中的测试。

```bash
just eval-test
just eval-test hostname home-manager
```

需要验证所有平台的求值测试时运行以下命令。

```bash
just test
```

只查看测试报告：

```bash
nix eval .#evalTestReportText --raw --show-trace
```

查看失败时的 actual/expected 细节：

```bash
nix eval .#evalTestFailureText --raw --show-trace
nix eval .#evalTestResults --show-trace
```

### 部署后 smoke test

在目标 NixOS 节点上运行：

```bash
just smoke
```

可以指定 journal 检查窗口：

```bash
just smoke "-2 minutes"
```

### 公网暴露面测试

从不在当前内网、VPN、ZeroTier、Tailscale 里的外部机器运行：

```bash
just public-exposure
```

这个命令会从 flake 的 `publicNixosHosts` 自动读取公网节点和预期开放 TCP 端口。不要在受信网络内部执行后直接当作公网结论；内部路径可能绕过公网防火墙策略，导致误报。

### 构建检查和 NixOS 虚拟机测试

在 Linux 部署端用 `just check` 列出可用检查。按[修改类型](../docs/deployment-rollout.md#按修改类型选择检查)选择相关项目。
例如改告警规则时检查规则文件，改网络隔离时用虚拟机验证流量策略。

```bash
just check
just check monitoring-rules
just check network-boundaries test-lan-isolation
```
