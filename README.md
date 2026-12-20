# vps-start

当前版本：`v0.4.6`（基线提交 `fc1c71a`，Kejilion v4.5.24）。本分支保留固定版本的 Kejilion 一条龙调优，并在调用边界增加 SSH、Swap、日志和恢复保护。

适用于新装 Ubuntu 或 Debian 的 VPS。用 root 登录后，在 Bash 终端中复制命令即可运行，无需手动上传文件。需要安装 `curl`，并能访问 GitHub。

## 一键运行

1. **准备**：在服务商后台配置 SSH 公钥，放行 TCP 22 和 5522；用初始端口登录 VPS。确认当前是 root，且能运行 `curl`。
2. **运行**：在 SSH 窗口执行一次：

   ```bash
   bash <(curl -fsSL https://raw.githubusercontent.com/hajimi2024/vps-start/v0.4.6/install.sh)
   ```

   等待“一条龙系统调优已完成”；若出现 `[FAIL]`，保留当前 SSH 窗口，不要重启。

3. **确认新端口**：如果本次从 22 迁移到 5522，流程结束时会显示实际剩余时间和青色确认命令。保留原窗口，用 Termius 新开 **5522** 连接，并在**新窗口**执行：

   ```bash
   bash <(curl -fsSL https://raw.githubusercontent.com/hajimi2024/vps-start/v0.4.6/install.sh) --confirm-ssh "$(cat /var/lib/vps-start/pending)"
   ```

   命令会自动读取本次操作编号，不用手填。看到 `[OK] SSH 5522 已确认` 和 `[CLOSE] SSH 22` 才算成功；下方会直接显示 SSH 与 Fail2ban 检查：左侧字段名固定红色，右侧绿色表示符合预期、红色表示需要检查。看到 `[FAIL]` 就保留旧窗口，不要重启。**10 分钟从第 4 步启动回滚计时器时开始计算**；超时会恢复原 SSH 配置。若运行前 SSH 已是 5522，本次没有待确认操作，跳过这一步。
4. **重启验收**：确认命令会询问 `现在重启 VPS？[y/n]`。输入 `y` 或直接回车会重启，其他输入取消。选重启前，先确认没有需要持续运行的容器；若确认过早，脚本不会提供重启选项。重启后重新登录 5522，运行以下检查；无需安装 Kejilion 的 `k` 命令。

   ```bash
   echo "$SSH_CONNECTION"
   sshd -T -C user=root,host=localhost,addr=127.0.0.1 | grep -E '^(port|permitrootlogin|passwordauthentication|kbdinteractiveauthentication) '
   action=$(fail2ban-client get sshd actions | awk 'NR==2 {print $1}'); fail2ban-client get sshd action "$action" port
   uname -r
   sysctl net.ipv4.tcp_congestion_control net.core.default_qdisc
   cat /etc/resolv.conf
   docker compose version
   ```

   预期：连接端口、SSH 和 Fail2ban 端口均为 `5522`；root 密码认证为 `no`（密钥登录成功时）；拥塞算法为 `bbr`、队列为 `fq`；DNS 为 `1.1.1.1`、`8.8.8.8`；Docker Compose 显示版本。内核版本以重启后的 `uname -r` 为准。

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

- **版本识别**：运行脚本时会显示 VPS Start 版本、基线提交和 Kejilion 版本。
- **SSH 恢复**：迁移事务保存在 `/var/lib/vps-start`，运行日志保存在 `/var/log/vps-start`；脚本不删除 `sshd_config.d` 或 `ssh_config.d`。
- **Ubuntu SSH socket**：若 `ssh.socket` 正在接管监听，迁移时会使用 Kejilion 的服务切换函数启用 `ssh.service`；超时回滚会恢复原来的 socket 启动方式。
- **重复执行**：全局锁阻止并发运行；已有服务器会跳过已有 Swap，SSH 已是 5522 且监听正常时不重复迁移。DNS、时区和网络参数仍由固定 Kejilion 逻辑管理。
- **防火墙**：只在检测到活动 UFW 或 firewalld 时尝试增加 TCP 5522；没有本机防火墙时提醒你配置云防火墙，不自动开放其他端口。
- **每次在线运行**。上面的命令通过 Bash 进程替换执行，不在 VPS 上保存 `install.sh`。运行时会生成临时文件，并在正常退出时清理上游主脚本。系统配置和已安装的软件会保留。
- 脚本不部署 WordPress，不切换 LDNMP 优化模式。

## 上游

基于 [科技 Lion 一键脚本 v4.5.24](https://github.com/kejilion/sh/tree/c0d0bfb64bcc40b287e44ff3f4ca80dceeb338bb) 的系统调优流程。运行时下载并校验固定版本的主脚本，部分安装步骤还会联网获取依赖。请参阅[上游用户许可协议](https://blog.kejilion.pro/user-license-agreement/)。
