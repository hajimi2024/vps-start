# vps-start

适用于新装 Ubuntu 或 Debian 的 VPS。用 root 登录后，在 Bash 终端中复制命令即可运行，无需手动上传文件。需要安装 `curl`，并能访问 GitHub。

## 一键运行

> [!WARNING]
> 完整运行无需确认，会把 SSH 端口改为 **TCP 5522**。先在服务商防火墙或安全组中允许你的管理 IP 访问该端口，确认能使用网页控制台救援。请保留当前 SSH 窗口。

```bash
bash <(curl -fsSL https://raw.githubusercontent.com/hajimi2024/vps-start/main/install.sh)
```

这条命令每次都会下载并执行 `main` 分支当前的 [install.sh](./install.sh)。脚本不会自动重启。第一次使用建议先预览。

### 只预览菜单

```bash
bash <(curl -fsSL https://raw.githubusercontent.com/hajimi2024/vps-start/main/install.sh) --preview
```

### 只更新系统

执行第 1 步，可能更换软件源、修复依赖并升级软件包。不会执行 SSH 端口切换和后续调优。

```bash
bash <(curl -fsSL https://raw.githubusercontent.com/hajimi2024/vps-start/main/install.sh) --update-only
```

### 只更新 DNS

```bash
bash <(curl -fsSL https://raw.githubusercontent.com/hajimi2024/vps-start/main/install.sh) --dns-only
```

第 8 步根据地区选择预设 DNS。使用 systemd-resolved 的标准 stub 链接时，脚本保留持久配置，将 `/etc/resolv.conf` 指向 `/run/systemd/resolve/resolv.conf`。科技 Lion 的系统信息将显示系统维护的上游列表，可能包含网卡提供的 DNS。脚本验证域名解析，失败时尝试恢复原配置。

直接读取该文件的程序会绕过 systemd-resolved 的本地缓存和按接口选择 DNS 的机制。依赖 VPN 或内网分域解析的服务器请先评估影响。

### 只检查内核

只读核对当前内核与已安装的目标内核。重启后可用这条命令确认新内核是否生效。

```bash
bash <(curl -fsSL https://raw.githubusercontent.com/hajimi2024/vps-start/main/install.sh) --check-kernel
```

### 只设置命令行配色

已有服务器可单独执行下方命令，无需重复系统升级或修改 SSH 端口。完整流程会自动执行这一步。

```bash
bash <(curl -fsSL https://raw.githubusercontent.com/hajimi2024/vps-start/main/install.sh) --prompt-only
```

用 root 重新连接 SSH 后，在支持 ANSI 颜色的 Bash 终端中，用户名为紫色，主机名为青色，当前路径为黄色。脚本在 root 的 `.bashrc` 和 Bash 使用的登录配置文件末尾追加带有 `# vps-start: prompt-2` 标记的设置。重复运行不会重复追加。如需恢复原配色，删除这两处标记所在行并重新登录。

## 运行后如何登录

1. 保留原窗口，在 Termius 新建连接，沿用原 IP、用户名和登录凭据，将端口填为 `5522`。
2. 确认新窗口能进入命令行，再关闭旧窗口。脚本只能检查本机监听，无法确认外部网络是否放行。
3. 如果连接失败，保留旧窗口，不要重启。先检查服务商防火墙、系统防火墙和 SSH 监听状态。

## 完整流程

| 步骤 | 操作 |
| --- | --- |
| 1 | 优化软件源，检查依赖，升级软件包并核对内核 |
| 2 | 清理 APT 下载缓存，保留旧内核 |
| 3 | 内存低于 16 GiB 且没有已有 Swap 配置时，设置 1 GiB Swap |
| 4 | 设置 SSH 端口为 5522，验证配置和本机监听 |
| 5 | 启用 Fail2ban 的 SSH 防护 |
| 6 | 开启 BBR |
| 7 | 将时区设置为上海 |
| 8 | 根据网络环境设置 DNS |
| 9 | 设置 IPv4 优先 |
| 10 | 安装并检查 Docker、btop 等基础工具 |
| 11 | 自动调优 Linux 内核网络参数 |
| 12 | 命令行美化，使用科技 Lion「13 → 32 → 2」配色 |

## 使用边界

- **当前发布版**只处理 SSH 端口和监听检查，不包含自动禁用 SSH 密码登录的功能，也不支持 `--key-only`。
- **重复执行**会从头开始，不支持断点续跑。已有服务器的 SSH 端口、DNS、时区和网络参数可能被改写。已有业务请先备份，并在测试环境验证。
- **每次在线运行**。上面的命令通过 Bash 进程替换执行，不在 VPS 上保存 `install.sh`。运行时会生成临时文件，并在正常退出时清理上游主脚本。系统配置和已安装的软件会保留。
- 脚本不部署 WordPress，不切换 LDNMP 优化模式。完整流程尚未完成实机验证。

## 上游

基于 [科技 Lion 一键脚本 v4.5.24](https://github.com/kejilion/sh/tree/c0d0bfb64bcc40b287e44ff3f4ca80dceeb338bb) 的系统调优流程。运行时下载并校验固定版本的主脚本，部分安装步骤还会联网获取依赖。请参阅[上游用户许可协议](https://blog.kejilion.pro/user-license-agreement/)。
