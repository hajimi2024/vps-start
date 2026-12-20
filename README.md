# VPS Start v1.0

用于新装的 Ubuntu / Debian VPS。先在服务商后台配置 SSH 公钥，确认防火墙允许当前 SSH 端口和 TCP 5522，再用 root 登录。VPS 需能访问 GitHub，并已安装 `curl`。

## 一键运行

1. **运行调优**。在原 SSH 窗口执行：

   ```bash
   bash <(curl -fsSL https://raw.githubusercontent.com/hajimi2024/vps-start/v1.0/install.sh)
   ```

   等到出现 `一条龙系统调优已完成`。保留这个窗口。

2. **确认 5522**。按屏幕显示的剩余时间，用 5522 新开一个 SSH 窗口，在**新窗口**执行：

   ```bash
   bash <(curl -fsSL https://raw.githubusercontent.com/hajimi2024/vps-start/v1.0/install.sh) --confirm-ssh "$(cat /var/lib/vps-start/pending)"
   ```

   看到 `[OK] SSH 5522 已确认` 和 `[CLOSE] SSH 22`，表示端口迁移成功。检查结果中，右侧绿色表示符合预期。

3. **重启**。出现 `现在重启 VPS？[y/n]` 时，按回车或输入 `y`。重启后用 5522 重新登录。

4. **验收**。在重连的 SSH 窗口复制执行：

   ```bash
   echo "$SSH_CONNECTION"
   sshd -T -C "user=root,host=$(hostname),addr=${SSH_CONNECTION%% *}" | grep -E '^(port|permitrootlogin|passwordauthentication|kbdinteractiveauthentication) '
   action=$(fail2ban-client get sshd actions | awk 'NR==2 {print $1}')
   fail2ban-client get sshd action "$action" port
   uname -r
   sysctl net.ipv4.tcp_congestion_control net.core.default_qdisc
   cat /etc/resolv.conf
   docker compose version
   ```

   预期：SSH 和 Fail2ban 端口为 `5522`；密钥登录时 `permitrootlogin without-password` 或 `prohibit-password`、`passwordauthentication no`；网络算法为 `bbr`、`fq`；DNS 为 `1.1.1.1`、`8.8.8.8`；Docker Compose 显示版本。

**如果出现 `[FAIL]`：保留原 SSH 窗口，不要重启。**SSH 确认超时后，脚本会尝试自动恢复原端口。若运行前已使用 5522，且脚本提示没有待确认的迁移，则跳过第 2 步；确认 5522 能登录后，手动执行 `reboot`。

本脚本基于[科技 Lion 一键脚本 v4.5.24](https://github.com/kejilion/sh/tree/c0d0bfb64bcc40b287e44ff3f4ca80dceeb338bb)；请参阅[上游用户许可协议](https://blog.kejilion.pro/user-license-agreement/)。
