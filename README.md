# vps-start

当前版本：`v0.3`（基线提交 `fc1c71a`，Kejilion v4.5.24）。本分支保留固定版本的 Kejilion 一条龙调优，并在调用边界增加 SSH、Swap、日志和恢复保护。

适用于新装 Ubuntu 或 Debian 的 VPS。用 root 登录后，在 Bash 终端中复制命令即可运行，无需手动上传文件。需要安装 `curl`，并能访问 GitHub。

## 一键运行

> [!WARNING]
> 完整运行会先增加 **TCP 5522**，旧端口暂时保留。请在服务商防火墙或安全组中允许你的管理 IP 访问该端口，并保留旧 SSH 窗口和网页控制台救援入口。

```bash
bash <(curl -fsSL https://raw.githubusercontent.com/hajimi2024/vps-start/v0.3/install.sh)
```

这条命令下载固定的 `v0.3` 标签版本。脚本不会自动重启。第一次使用建议先预览。

### 只预览菜单

```bash
bash <(curl -fsSL https://raw.githubusercontent.com/hajimi2024/vps-start/v0.3/install.sh) --preview
```

### 只更新系统

执行第 1 步，可能更换软件源、修复依赖并升级软件包。不会执行 SSH 端口切换和后续调优。

```bash
bash <(curl -fsSL https://raw.githubusercontent.com/hajimi2024/vps-start/v0.3/install.sh) --update-only
```

### 只更新 DNS

```bash
bash <(curl -fsSL https://raw.githubusercontent.com/hajimi2024/vps-start/v0.3/install.sh) --dns-only
```

第 8 步复用 Kejilion「国外 DNS 优化」的直接写入思路，将 `/etc/resolv.conf` 设置为普通文件，并写入 `1.1.1.1`、`8.8.8.8`。原配置备份在 `/var/lib/vps-start/dns.*/original`，解析验证失败时尝试自动恢复。没有可用 IPv4 路由或 DNS 由其他服务管理时会停止，不强行改写。

这一模式不再使用 systemd-resolved 的本地存根作为应用程序的 DNS 入口。依赖 VPN 或内网分域解析的服务器请先评估影响。

### 只测试 SSH 迁移

`--ssh-only` 仅执行第 4 步，不重复系统更新和其他调优。命令会先启动超时回滚计时器，再按 Kejilion 的逻辑准备 SSH 服务、添加 5522 并检查监听；在新窗口执行提示的确认命令后才关闭旧端口。

```bash
bash <(curl -fsSL https://raw.githubusercontent.com/hajimi2024/vps-start/v0.3/install.sh) --ssh-only
```

### 只检查 Fail2ban 的 SSH 端口

`--fail2ban-only` 使用 Kejilion 的 SSH 防护安装逻辑，并把 `sshd` jail 的动作端口设为 5522，回读验证后才报告成功。

### 只检查内核

只读核对当前内核与已安装的目标内核。重启后可用这条命令确认新内核是否生效。

```bash
bash <(curl -fsSL https://raw.githubusercontent.com/hajimi2024/vps-start/v0.3/install.sh) --check-kernel
```

### 只设置命令行配色

已有服务器可单独执行下方命令，无需重复系统升级或修改 SSH 端口。完整流程会自动执行这一步。

```bash
bash <(curl -fsSL https://raw.githubusercontent.com/hajimi2024/vps-start/v0.3/install.sh) --prompt-only
```

用 root 重新连接 SSH 后，在支持 ANSI 颜色的 Bash 终端中，用户名为紫色，主机名为青色，当前路径为黄色。脚本在 root 的 `.bashrc` 和 Bash 使用的登录配置文件末尾追加带有 `# vps-start: prompt-2` 标记的设置。重复运行不会重复追加。如需恢复原配色，删除这两处标记所在行并重新登录。

## 运行后如何登录

1. 保留原窗口，在 Termius 新建连接，沿用原 IP、用户名和登录凭据，将端口填为 `5522`。
2. 新窗口进入命令行后，在该窗口执行脚本输出的完整 `curl ... --confirm-ssh <操作编号>` 命令（不要直接输入不存在的 `install.sh` 文件）。
3. 确认命令会关闭旧端口；若 10 分钟内没有确认，systemd 定时器自动恢复原 SSH 配置。
4. 当前新会话确认为 root 公钥登录且 `/root/.ssh/authorized_keys` 有效时，才会关闭 root 密码登录；否则只关闭旧端口并保留密码认证。

## 全新 VPS 实测流程（v0.3）

1. 在服务商后台预先配置 SSH 公钥，放行 TCP 22 和 5522；用初始端口登录，运行 `sshd -T | grep '^port '` 确认当前端口。
2. 核对版本并执行完整调优：

   ```bash
   bash <(curl -fsSL https://raw.githubusercontent.com/hajimi2024/vps-start/v0.3/install.sh) --version
   bash <(curl -fsSL https://raw.githubusercontent.com/hajimi2024/vps-start/v0.3/install.sh)
   ```

3. 保留旧 SSH 窗口，在新窗口登录 5522，**在这个新窗口**执行脚本提示的 `--confirm-ssh` 命令。若需从服务器读取操作编号，可执行：

   ```bash
   bash <(curl -fsSL https://raw.githubusercontent.com/hajimi2024/vps-start/v0.3/install.sh) --confirm-ssh "$(cat /var/lib/vps-start/pending)"
   ```

   应在 10 分钟内确认；超时会自动恢复原 SSH 配置。确认后分别测试 5522 可登录、旧端口不可登录，再关闭服务商防火墙的旧端口放行规则。

4. 重启前先用 `docker ps` 检查是否已有运行中的容器。重启后重新登录 5522，并检查：

   ```bash
   sshd -T | grep '^port '
   fail2ban-client get sshd action nftables port
   docker compose version
   uname -r
   ```

   SSH 和 Fail2ban 应都显示 5522。再用 Kejilion 系统信息及 Docker 管理菜单核对 BBR、DNS 与 Docker 环境。网站部署后再检查 80、443 的连通性及实际网页、证书。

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

- **版本识别**：`bash install.sh --version` 会显示 VPS Start 版本、基线提交和 Kejilion 版本。
- **SSH 恢复**：迁移事务保存在 `/var/lib/vps-start`，运行日志保存在 `/var/log/vps-start`；脚本不删除 `sshd_config.d` 或 `ssh_config.d`。
- **Ubuntu SSH socket**：若 `ssh.socket` 正在接管监听，迁移时会使用 Kejilion 的服务切换函数启用 `ssh.service`；超时回滚会恢复原来的 socket 启动方式。
- **重复执行**：全局锁阻止并发运行；已有服务器会跳过已有 Swap，SSH 已是 5522 且监听正常时不重复迁移。DNS、时区和网络参数仍由固定 Kejilion 逻辑管理。
- **防火墙**：只在检测到活动 UFW 或 firewalld 时尝试增加 TCP 5522；没有本机防火墙时提醒你配置云防火墙，不自动开放其他端口。
- **每次在线运行**。上面的命令通过 Bash 进程替换执行，不在 VPS 上保存 `install.sh`。运行时会生成临时文件，并在正常退出时清理上游主脚本。系统配置和已安装的软件会保留。
- 脚本不部署 WordPress，不切换 LDNMP 优化模式。完整流程尚未完成实机验证。

## 上游

基于 [科技 Lion 一键脚本 v4.5.24](https://github.com/kejilion/sh/tree/c0d0bfb64bcc40b287e44ff3f4ca80dceeb338bb) 的系统调优流程。运行时下载并校验固定版本的主脚本，部分安装步骤还会联网获取依赖。请参阅[上游用户许可协议](https://blog.kejilion.pro/user-license-agreement/)。
