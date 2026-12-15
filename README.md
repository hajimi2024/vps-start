# vps-start

用于新建 Ubuntu 或 Debian VPS 的 Bash 初始化脚本。已做本地模拟测试，尚未在真实 VPS 完成整套验证。

## 运行前

完整执行会升级系统、调整软件源、DNS、网络与内核参数、安装 Docker 等工具，并将 SSH 端口改为 **TCP 5522**。脚本无需交互确认，不会自动重启。

请先在服务商防火墙放行 TCP 5522，确认能使用控制台救援，并为已有数据做好备份。保留原 SSH 会话，执行后另开窗口验证登录。脚本能检查本机监听，无法确认外网可达性。

## 使用

将 `install.sh` 上传到服务器，在文件所在目录执行。先预览，再以 root 身份运行完整流程。

```bash
bash install.sh --preview
bash install.sh
```

| 命令 | 用途 |
| --- | --- |
| `bash install.sh --update-only` | 只运行系统更新、依赖检查和内核核对，可能修改软件源 |
| `bash install.sh --check-kernel` | 只读核对运行内核和目标内核，无需加载上游脚本 |

系统更新使用当前 APT 候选版本。内存达到 16 GiB 或已有 Swap 时跳过 Swap 配置。脚本不执行 LDNMP 模式切换。重启前请确认能通过新端口登录。

## 上游

基于 [科技 Lion 一键脚本 v4.5.24](https://github.com/kejilion/sh/tree/c0d0bfb64bcc40b287e44ff3f4ca80dceeb338bb) 的系统调优流程。运行时下载并校验固定版本的主脚本，部分安装步骤还会联网获取依赖。请参阅[上游用户许可协议](https://blog.kejilion.pro/user-license-agreement/)。
