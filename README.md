# vps-start

当前版本：`v0.3`（基线提交 `fc1c71a`，Kejilion v4.5.24）。本分支保留固定版本的 Kejilion 一条龙调优，并在调用边界增加 SSH、Swap、日志和恢复保护。

适用于新装 Ubuntu 或 Debian 的 VPS。用 root 登录后，在 Bash 终端中复制命令即可运行，无需手动上传文件。需要安装 `curl`，并能访问 GitHub。

## 一键运行

> [!WARNING]
> 完整运行会先增加 **TCP 5522**，旧端口暂时保留。请在服务商防火墙或安全组中允许你的管理 IP 访问该端口，并保留旧 SSH 窗口和网页控制台救援入口。

```bash
bash <(curl -fsSL https://raw.githubusercontent.com/hajimi2024/vps-start/v0.3/install.sh)
```

这条命令执行完整的 12 步调优，不会自动重启。

## 运行后如何登录

1. 保留原窗口，在 Termius 新建连接，沿用原 IP、用户名和登录凭据，将端口填为 `5522`。
2. 新窗口进入命令行后，在该窗口执行脚本输出的完整 `curl ... --confirm-ssh <操作编号>` 命令（不要直接输入不存在的 `install.sh` 文件）。

   例如，某次运行可能显示：

   ```bash
   bash <(curl -fsSL https://raw.githubusercontent.com/hajimi2024/vps-start/v0.3/install.sh) --confirm-ssh 20261219T100525-29260
   ```

   `20261219T100525-29260` 只是上次测试的编号；每次运行都会生成新编号。请复制**本次脚本显示的整条命令**，在新开的 5522 窗口执行。只有看到 `[OK] SSH 5522 已确认，旧端口已关闭` 才算确认成功；出现 `[FAIL]` 则不要关闭旧窗口或重启。
3. 确认命令会关闭旧端口；若 10 分钟内没有确认，systemd 定时器自动恢复原 SSH 配置。
4. 当前新会话确认为 root 公钥登录且 `/root/.ssh/authorized_keys` 有效时，才会关闭 root 密码登录；否则只关闭旧端口并保留密码认证。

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
- 脚本不部署 WordPress，不切换 LDNMP 优化模式。

## 上游

基于 [科技 Lion 一键脚本 v4.5.24](https://github.com/kejilion/sh/tree/c0d0bfb64bcc40b287e44ff3f4ca80dceeb338bb) 的系统调优流程。运行时下载并校验固定版本的主脚本，部分安装步骤还会联网获取依赖。请参阅[上游用户许可协议](https://blog.kejilion.pro/user-license-agreement/)。
