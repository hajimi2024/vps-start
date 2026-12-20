#!/usr/bin/env bash
# vps-start · 改自 https://github.com/kejilion/sh 的 13 → 66（v4.5.24）
# 上游用户许可协议 https://blog.kejilion.pro/user-license-agreement/
# bash install.sh --preview 仅显示菜单，不联网、不执行调优。
VPS_START_VERSION='v0.4.6'
VPS_START_BASE_COMMIT='fc1c71a'
VPS_START_RAW_URL='https://raw.githubusercontent.com/hajimi2024/vps-start/v0.4.6/install.sh'
VPS_START_STATE='/var/lib/vps-start'
VPS_START_LOG='/var/log/vps-start'
gl_hong='\033[31m'
gl_lv='\033[32m'
gl_huang='\033[33m'
gl_bai='\033[0m'
gl_qing='\033[1;36m'

vps_start_fail() { echo "[FAIL] $*" >&2; return 1; }

vps_start_lock() {
	mkdir -p "$VPS_START_STATE" "$VPS_START_LOG" || return 1
	chmod 700 "$VPS_START_STATE" "$VPS_START_LOG" || return 1
	exec 9>"$VPS_START_STATE/run.lock" || return 1
	flock -n 9 || { echo '[FAIL] 已有 VPS Start 任务正在运行' >&2; return 1; }
	exec > >(tee -a "$VPS_START_LOG/$(date -u +%Y%m%dT%H%M%S)-$$.log") 2>&1
}

vps_start_restart_ssh() {
	/usr/bin/systemctl restart ssh.service 2>/dev/null || /usr/bin/systemctl restart sshd.service
}

vps_start_ensure_sshd_runtime_dir() {
	[[ ! -L /run/sshd ]] || { echo '[FAIL] /run/sshd 是符号链接' >&2; return 1; }
	mkdir -p /run/sshd && chown root:root /run/sshd && chmod 0755 /run/sshd
}

vps_start_ssh_ready() {
	sshd -t && sshd -T | grep -qx 'port 5522' &&
		ss -H -ltnp 'sport = :5522' | awk '
			/"sshd"/ && $4 !~ /^(127\.|\[::1\]:|\[::ffff:127\.)/ {ok=1}
			END {exit !ok}'
}

vps_start_close_old_ssh_listener() {
	local port=$1 listeners line pid mainpid seen=''
	[[ $port =~ ^[0-9]+$ && $port != 5522 ]] || return 1
	listeners=$(ss -H -ltnp "sport = :$port") || return 1
	[[ -n $listeners ]] || return 0
	if /usr/bin/systemctl is-active --quiet ssh.socket; then
		echo "[FAIL] ssh.socket 仍占用旧端口 $port" >&2
		return 1
	fi
	mainpid=$(/usr/bin/systemctl show -p MainPID --value ssh.service) || return 1
	[[ $mainpid =~ ^[1-9][0-9]*$ ]] || return 1
	while IFS= read -r line; do
		[[ $line == *'"sshd"'* && $line =~ pid=([0-9]+) ]] || return 1
		pid=${BASH_REMATCH[1]}
		[[ " $seen " != *" $pid "* ]] || continue
		seen+=" $pid"
		[[ $pid != "$mainpid" ]] || return 1
		ps -o args= -p "$pid" | grep -q '^sshd: .*\[listener\]' || return 1
		kill -TERM "$pid" || return 1
	done <<<"$listeners"
	sleep 1
	[[ -z $(ss -H -ltnp "sport = :$port") ]] || { echo "[FAIL] 旧端口 $port 仍在监听" >&2; return 1; }
}

vps_start_ssh_session_publickey() {
	local peer sport addr port
	read -r peer sport addr port <<<"${SSH_CONNECTION:-}"
	[[ -n $peer && $sport =~ ^[0-9]+$ && -n $addr && $port =~ ^[0-9]+$ ]] || return 1
	journalctl -b --no-pager -o cat 2>/dev/null |
		awk -v ip="$peer" -v p="$sport" '
		$1=="Accepted" && $2=="publickey" && $4=="root" && $6==ip && $8==p {found=1}
		END {exit !found}'
}

vps_start_root_key_available() {
	[[ -s /root/.ssh/authorized_keys ]] || return 1
	ssh-keygen -lf /root/.ssh/authorized_keys >/dev/null 2>&1
}

vps_start_recover_stale_ssh() {
	local id tx
	[[ -f "$VPS_START_STATE/pending" ]] || return 0
	id=$(cat "$VPS_START_STATE/pending" 2>/dev/null) || return 0
	[[ $id =~ ^[0-9]{8}T[0-9]{6}-[0-9]+$ ]] || return 0
	tx="$VPS_START_STATE/$id"
	if [[ -f "$tx/sshd_config" ]] && grep -q '# vps-start: ' /etc/ssh/sshd_config 2>/dev/null; then
		cp -p "$tx/sshd_config" /etc/ssh/sshd_config || return 1
		rm -f "$VPS_START_STATE/pending" "/etc/systemd/system/vps-start-$id.timer" "/etc/systemd/system/vps-start-$id.service"
		/usr/bin/systemctl daemon-reload >/dev/null 2>&1 || :
		echo "[WARN] 已恢复上次未完成的 SSH 事务：$id"
	fi
}

vps_start_arm_ssh_rollback() {
	local id=$1 tx=$2 deadline
	deadline=$(date -u -d '+10 minutes' '+%Y-%m-%d %H:%M:%S UTC') || return 1
	date -u -d "$deadline" +%s >"$tx/deadline-epoch" || return 1
	echo "[SSH] 回滚期限：$deadline"
	{
		printf '%s\n' '#!/usr/bin/env bash' 'set -u'
		printf '%s\n' 'state=/var/lib/vps-start' 'id=${1:?}' 'tx="$state/$id"'
		printf '%s\n' '[[ -f "$state/pending" && $(cat "$state/pending") == "$id" ]] || exit 0'
		printf '%s\n' '[[ -f "$tx/sshd_config" ]] && cp -p "$tx/sshd_config" /etc/ssh/sshd_config'
		printf '%s\n' '[[ ! -L /run/sshd ]] && mkdir -p /run/sshd && chown root:root /run/sshd && chmod 0755 /run/sshd || exit 1'
		printf '%s\n' 'if [[ -f "$tx/ufw-added" ]] && command -v ufw >/dev/null; then ufw --force delete allow 5522/tcp >/dev/null 2>&1 || :; fi'
		printf '%s\n' 'if [[ -f "$tx/firewalld-added" ]] && command -v firewall-cmd >/dev/null; then firewall-cmd --quiet --permanent --remove-port=5522/tcp || :; firewall-cmd --quiet --reload || :; fi'
		printf '%s\n' 'if sshd -t; then'
		printf '%s\n' '  if [[ -f "$tx/socket-was-active" ]]; then systemctl enable ssh.socket >/dev/null 2>&1 || :; systemctl restart ssh.socket ssh.service; else systemctl restart ssh.service || systemctl restart sshd.service; fi'
		printf '%s\n' 'fi'
		printf '%s\n' 'rm -f "$state/pending" "/etc/systemd/system/vps-start-$id.timer" "/etc/systemd/system/vps-start-$id.service"'
		printf '%s\n' 'systemctl daemon-reload'
	} >"$tx/rollback.sh" || return 1
	chmod 700 "$tx/rollback.sh" || return 1
	printf '[Unit]\nDescription=VPS Start SSH recovery %s\n[Service]\nType=oneshot\nExecStart=/bin/bash %s/rollback.sh %s\n' "$id" "$tx" "$id" >"/etc/systemd/system/vps-start-$id.service" || return 1
	printf '[Unit]\nDescription=VPS Start SSH recovery deadline %s\n[Timer]\nOnCalendar=%s\nPersistent=true\nAccuracySec=1s\n[Install]\nWantedBy=timers.target\n' "$id" "$deadline" >"/etc/systemd/system/vps-start-$id.timer" || return 1
	printf '%s\n' "$id" >"$VPS_START_STATE/pending" || return 1
	cp -p "/etc/systemd/system/vps-start-$id.timer" "$tx/timer.unit" || return 1
	echo '[SSH] 加载回滚服务单元'
	/usr/bin/systemctl daemon-reload || { echo '[FAIL] systemd 加载回滚单元失败' >&2; return 1; }
	echo '[SSH] 启动回滚计时器'
	if /usr/bin/systemctl enable --now "vps-start-$id.timer"; then
		return 0
	fi
	"$tx/rollback.sh" "$id" >/dev/null 2>&1 || :
	return 1
}

vps_start_allow_tcp_5522() {
	local tx=$1
	if command -v ufw >/dev/null && ufw status 2>/dev/null | grep -q '^Status: active'; then
		if ! ufw status 2>/dev/null | grep -Eq '(^|[[:space:]])5522/tcp([[:space:]]|$)'; then
			ufw allow 5522/tcp >/dev/null || return 1
			: >"$tx/ufw-added"
		fi
		return 0
	fi
	if command -v firewall-cmd >/dev/null && firewall-cmd --state >/dev/null 2>&1; then
		if ! firewall-cmd --quiet --query-port=5522/tcp; then
			firewall-cmd --quiet --permanent --add-port=5522/tcp || return 1
			firewall-cmd --quiet --add-port=5522/tcp || return 1
			firewall-cmd --quiet --reload || return 1
			: >"$tx/firewalld-added"
		fi
		return 0
	fi
	echo '[WARN] 未检测到本机防火墙，请在云防火墙放行 TCP 5522；不自动开放其他端口'
}

vps_start_confirm_ssh() {
	local id=$1 tx="$VPS_START_STATE/$1" peer sport addr port old_port effective action f2b_port
	[[ $id =~ ^[0-9]{8}T[0-9]{6}-[0-9]+$ ]] || { echo '[FAIL] 无效的 SSH 操作编号' >&2; return 1; }
	[[ -f "$VPS_START_STATE/pending" && $(cat "$VPS_START_STATE/pending") == "$id" ]] || return 1
	[[ -d $tx && -f "$tx/connection" && -f "$tx/sshd_config" ]] || return 1
	read -r peer sport addr port <<<"${SSH_CONNECTION:-}"
	[[ $port == 5522 ]] || { echo '[FAIL] 请从新的 5522 SSH 会话运行确认命令' >&2; return 1; }
	[[ "${SSH_CONNECTION:-}" != "$(cat "$tx/connection")" ]] || { echo '[FAIL] 需要新的 SSH 会话' >&2; return 1; }
	old_port=$(awk '$0=="# vps-start: temporary-old-port" {getline; print $2}' /etc/ssh/sshd_config)
	sed -i '/# vps-start: temporary-old-port/{N;d;}' /etc/ssh/sshd_config || return 1
	if vps_start_ssh_session_publickey && vps_start_root_key_available; then
		if ! grep -q '# vps-start: root-key-only' /etc/ssh/sshd_config; then
			printf '\n# vps-start: root-key-only\nMatch User root\n    PermitRootLogin prohibit-password\n    PasswordAuthentication no\n    KbdInteractiveAuthentication no\n' >>/etc/ssh/sshd_config || return 1
		fi
		echo '[OK] 当前新会话使用公钥认证，已准备关闭 root 密码登录'
	else
		echo '[SKIP] 未确认当前新会话使用公钥认证，保留密码登录'
	fi
	vps_start_ensure_sshd_runtime_dir || return 1
	sshd -t || return 1
	vps_start_restart_ssh || return 1
	vps_start_ssh_ready || { echo '[FAIL] SSH 5522 确认后未正常监听，等待自动回滚' >&2; return 1; }
	if [[ -n $old_port && $old_port != 5522 ]] && sshd -T | grep -qx "port $old_port"; then
		echo "[FAIL] SSH 旧端口 $old_port 仍在有效配置中，等待自动回滚" >&2
		return 1
	fi
	if [[ -n $old_port ]]; then
		vps_start_close_old_ssh_listener "$old_port" || { echo '[FAIL] 旧 SSH 监听未安全关闭，等待自动回滚' >&2; return 1; }
	fi
	rm -f "$VPS_START_STATE/pending" "/etc/systemd/system/vps-start-$id.timer" "/etc/systemd/system/vps-start-$id.service"
	/usr/bin/systemctl daemon-reload
	echo "[OK] SSH 5522 已确认，旧端口已关闭，操作编号 $id"
	[[ -n $old_port ]] && echo "[CLOSE] SSH $old_port"
	echo '最终检查（左侧字段名固定红色；右侧绿色符合预期，红色需检查）：'
	if effective=$(sshd -T -C "user=root,host=$(hostname),addr=$peer"); then
		awk '$1 ~ /^(port|permitrootlogin|passwordauthentication|kbdinteractiveauthentication)$/ {
			ok = ($1 == "port" && $2 == "5522") ||
				($1 == "permitrootlogin" && ($2 == "without-password" || $2 == "prohibit-password")) ||
				(($1 == "passwordauthentication" || $1 == "kbdinteractiveauthentication") && $2 == "no")
			color = ok ? "32" : "31"
			printf "\033[1;31m%s\033[0m \033[1;%sm%s\033[0m\n", $1, color, $2
		}' <<<"$effective"
	else
		echo '[WARN] 无法读取 root SSH 有效配置'
	fi
	action=$(fail2ban-client get sshd actions 2>/dev/null | awk 'NR==2 {print $1}')
	if [[ -n $action ]] && f2b_port=$(fail2ban-client get sshd action "$action" port 2>/dev/null); then
		if [[ $f2b_port == 5522 ]]; then
			printf '\033[1;31mfail2ban\033[0m \033[1;32m%s\033[0m\n' "$f2b_port"
		else
			printf '\033[1;31mfail2ban\033[0m \033[1;31m%s\033[0m\n' "$f2b_port"
		fi
	else
		echo '[WARN] Fail2ban SSH 动作暂不可读取'
	fi
	if [[ ! -f $tx/full-run-ok ]]; then
		echo '[WARN] 一条龙流程尚未确认完成，本次不提示重启；请等待原窗口结束并检查结果。'
		return 0
	fi
	if [[ ! -t 0 ]]; then
		echo '[WARN] 当前没有交互终端，未重启；需要时请手动运行 reboot。'
		return 0
	fi
	local answer
	read -r -p '现在重启 VPS？[y/n]（y 或回车确认，其他输入取消）：' answer </dev/tty || { echo '[SKIP] 已取消重启'; return 0; }
	if [[ -z $answer || $answer == y ]]; then
		echo '[OK] 正在重启 VPS'
		/usr/bin/systemctl reboot || { echo '[FAIL] 重启命令执行失败' >&2; return 1; }
	else
		echo '[SKIP] 已取消重启'
	fi
}

vps_kernel_check() {
	local status os arch running metas meta installed deps policy candidate image target
	local -a matches=()
	vs_kernel_verified=0
	os=$( . /etc/os-release && printf '%s' "${ID:-}" ) || return 1
	arch=$(dpkg --print-architecture) || return 1
	running=$(uname -r) || return 1
	[[ ${1:-} == --verbose ]] && echo "系统：$os / $arch    运行内核：$running"
	case "$os:$arch" in
		debian:amd64|debian:arm64|ubuntu:amd64|ubuntu:arm64) ;;
		*) echo "[SKIP] 未适配的系统或架构，跳过内核检查"; return 0 ;;
	esac
	if command -v systemd-detect-virt >/dev/null && systemd-detect-virt --container --quiet; then
		echo "[SKIP] 容器共享宿主机内核"
		return 0
	fi
	# 只跟踪当前已安装的元包，避免把不同内核系列混在一起排序。
	metas=$(dpkg-query -W -f='${db:Status-Status} ${Package} ${Version} ${Depends}\n' 'linux-image-*' 2>/dev/null) || {
		echo "[WARN] 无法读取内核软件包，无法确认升级结果"
		return 1
	}
	while read -r status meta installed deps; do
		[[ $status == installed ]] || continue
		case "$os:$meta" in
			debian:linux-image-"$arch"|debian:linux-image-cloud-"$arch"|\
			ubuntu:linux-image-generic|ubuntu:linux-image-virtual|\
			ubuntu:linux-image-generic-hwe-*|ubuntu:linux-image-virtual-hwe-*)
				matches+=("$meta $installed $deps") ;;
		esac
	done <<<"$metas"
	if (( ${#matches[@]} != 1 )); then
		echo "[WARN] 匹配到 ${#matches[@]} 个内核元包，无法确认唯一分支，未自动切换。"
		return 0
	fi
	read -r meta installed deps <<<"${matches[0]}"
	policy=$(LC_ALL=C apt-cache policy "$meta") || return 1
	candidate=$(awk '$1=="Candidate:" {print $2}' <<<"$policy")
	[[ ${1:-} == --verbose ]] && echo "$meta 已安装：$installed    APT 候选：$candidate"
	[[ $installed == "$candidate" ]] || { echo "[WARN] 请检查锁定或分阶段更新。"; return 1; }
	# Debian 13 版本名可包含 +deb13，不能靠分割连字符推断。
	if [[ ! $deps =~ (^|[[:space:],])linux-image-([0-9][a-zA-Z0-9.+~-]*) ]]; then
		echo "[WARN] 无法识别元包依赖的内核镜像"
		return 1
	fi
	target=${BASH_REMATCH[2]}
	image=$(dpkg-query -W -f='${db:Status-Status}' "linux-image-$target") || return 1
	if [[ $image != installed || ! -s /boot/vmlinuz-$target ]]; then
		echo "[WARN] 内核镜像 $target 不完整，请检查 /boot"
		return 1
	fi
	[[ ${1:-} == --verbose ]] && echo "已安装目标内核：$target"
	vs_kernel_verified=1
	if [[ $target != "$running" ]]; then
		vs_reboot=1
		if [[ ${1:-} == --verbose ]]; then echo "[提示] 运行内核与目标不同，请核对启动项。"; fi
	elif [[ ${1:-} == --verbose && -f /run/reboot-required ]]; then
		echo "[提示] 系统请求重启。"
	fi
}

# 重启后可单独核对，不加载上游脚本，不更新软件源。
if [[ $# == 1 && $1 == --version ]]; then
	echo "VPS Start $VPS_START_VERSION (base $VPS_START_BASE_COMMIT, Kejilion v4.5.24)"
	exit 0
fi
if [[ $# == 2 && $1 == --confirm-ssh ]]; then
	vps_start_confirm_ssh "$2" || exit 1
	exit 0
fi
if [[ $# == 1 && $1 == --check-kernel ]]; then
	vs_reboot=0
	vps_kernel_check --verbose || exit 1
	[[ $vs_kernel_verified == 1 && $vs_reboot == 0 ]] || exit 2
	echo "[OK] 当前运行内核与已安装的目标内核一致"
	exit 0
fi

# 科技 Lion 13 → 32 → 2。只追加交互式 Bash 的提示符，不执行现有启动文件。
vps_prompt() (
	umask 077
	local home=~root login file line
	login="$home/.profile"
	for file in "$home/.bash_profile" "$home/.bash_login"; do
		if [[ -f $file && -r $file ]]; then login=$file; break; fi
	done
	IFS= read -r line <<'VPS_PROMPT'
case "$-" in *i*) if [ -n "${BASH_VERSION:-}" ]; then PS1='\[\033[1;35m\]\u\[\033[0m\]@\[\033[1;36m\]\h\[\033[0m\] \[\033[1;33m\]\w\[\033[0m\] # '; fi ;; esac # vps-start: prompt-2
VPS_PROMPT
	for file in "$home/.bashrc" "$login"; do
		[[ ! -L $file && ( ! -e $file || -f $file ) ]] || return 1
		if [[ -f $file ]]; then bash -n "$file" || return 1; fi
	done
	for file in "$home/.bashrc" "$login"; do
		if [[ -f $file ]] && grep -Fqx -- "$line" "$file"; then continue; fi
		printf '\n%s\n' "$line" >> "$file" || return 1
	done
)

if [[ $# == 1 && $1 == --prompt-only ]]; then
	[[ $EUID == 0 && $OSTYPE == linux* ]] || { echo '请在 Linux 上以 root 运行。' >&2; exit 1; }
	vps_prompt || { echo "[FAIL] 请检查 root 的 Bash 启动文件"; exit 1; }
	echo "[OK] 命令行美化已完成，重新连接 SSH 后生效"
	exit 0
fi

echo "一条龙系统调优"
echo "------------------------------------------------"
echo "VPS Start ${VPS_START_VERSION}（基线 ${VPS_START_BASE_COMMIT}，Kejilion v4.5.24）"
echo "将对以下内容进行操作与优化"
echo "1. 优化更新源、检查并修复依赖、升级系统及核对内核"
echo "2. 清理系统垃圾文件"
echo -e "3. 设置虚拟内存${gl_huang}1G${gl_bai}（内存 ≥ 16 GiB 或已有 Swap 时跳过）"
echo -e "4. 设置 SSH 端口为 ${gl_huang}5522${gl_bai}，自动检查配置及监听"
echo -e "5. 启动fail2ban防御SSH暴力破解"
echo -e "6. 开启${gl_huang}BBR${gl_bai}加速"
echo -e "7. 设置时区到${gl_huang}上海${gl_bai}"
echo -e "8. 设置 DNS 地址为 ${gl_huang}1.1.1.1 8.8.8.8${gl_bai}"
echo -e "9. 设置网络为${gl_huang}ipv4优先${gl_bai}"
echo -e "10. 安装基础工具${gl_huang}docker wget sudo tar unzip socat btop nano vim${gl_bai}"
echo -e "11. Linux系统内核参数优化${gl_huang}自动根据网络环境调优${gl_bai}"
echo "12. 命令行美化（科技 Lion 第 2 套配色）"
echo "------------------------------------------------"
[[ ${1:-} == --preview ]] && exit 0
[[ $# == 0 || ( $# == 1 && ( $1 == --update-only || $1 == --dns-only || $1 == --ssh-only || $1 == --fail2ban-only ) ) ]] || exit 2
[[ $EUID == 0 && $OSTYPE == linux* ]] || { echo '请在 Linux 上以 root 运行。' >&2; exit 1; }
vps_start_lock || exit 1
if [[ ${1:-} == --dns-only ]]; then
	echo "仅执行第 8 步，更新并验证 DNS。"
elif [[ ${1:-} == --ssh-only ]]; then
	echo "仅执行第 4 步，处理 SSH 5522。"
elif [[ ${1:-} == --fail2ban-only ]]; then
	echo "仅执行第 5 步，检查 Fail2ban 的 SSH 端口。"
elif [[ ${1:-} == --update-only ]]; then
	echo "仅执行第 1 步，更新软件源和系统，不修改 SSH 端口，不重启。"
else
	echo -e "${gl_huang}SSH 将切换到 5522，请确认该端口可达并保留控制台入口。${gl_bai}"
fi
export DEBIAN_FRONTEND=noninteractive

# 只载入固定版本的原版函数，跳过主菜单及 k 快捷键安装。
vs_file=$(mktemp) || exit 1
trap 'rm -f -- "$vs_file"' EXIT
curl -fsSL --max-time 90 'https://raw.githubusercontent.com/kejilion/sh/c0d0bfb64bcc40b287e44ff3f4ca80dceeb338bb/kejilion.sh' -o "$vs_file" || exit 1
echo 'a5903c96b44665a45f18d9a684f9b92fbb94be088e322aacf2bc6717ece70d3f  '"$vs_file" | sha256sum -c --status || { echo '科技 Lion 脚本校验失败' >&2; exit 1; }
vs_action=${1:-}
export KJ_SYSTEM_TUNING_NONINTERACTIVE=1
source <(sed '37111,$d' "$vs_file") </dev/null || exit 1
declare -F kpanel_system_tuning_run_item kpanel_system_tuning_item_ready f2b_status >/dev/null || exit 1

# 不调用原版 fix_dpkg，避免强杀正在运行的软件包管理器。
vps_apt_upgrade() (
	export DEBIAN_FRONTEND=noninteractive
	local audit
	local -a apt_cmd=(apt-get -o DPkg::Lock::Timeout=120 -o Dpkg::Options::=--force-confold)
	apt-get -o APT::Update::Error-Mode=any update || return 1
	audit=$(dpkg --audit) || return 1
	if [[ -n $audit ]]; then
		echo "[WARN] 检测到未完成的安装，尝试继续配置"
		dpkg --configure -a || echo "[WARN] 将继续检查依赖"
	fi
	if ! "${apt_cmd[@]}" check; then
		echo "[WARN] 软件包检查失败，尝试修复依赖（禁止卸载）"
		"${apt_cmd[@]}" -y --no-remove --fix-broken install || return 1
		"${apt_cmd[@]}" check || return 1
	fi
	"${apt_cmd[@]}" -y --no-remove dist-upgrade || return 1
	"${apt_cmd[@]}" check || return 1
	audit=$(dpkg --audit) || return 1
	[[ -z $audit ]] || { echo "$audit"; return 1; }
)

if command -v apt-get >/dev/null; then
	linux_update() { vps_apt_upgrade; }
	# 仅清理下载缓存，保留旧内核供回退。
	linux_clean() { apt-get clean; }
fi

# 改自 Kejilion 菜单「国外 DNS 优化」：直接写入 resolv.conf。
# 在 systemd-resolved 的 stub 链接上先生成普通文件，避免改写 /run 下的临时目标。
vps_dns_apply() (
	local link=/etc/resolv.conf target saved new host flags immutable=false
	local dns1=1.1.1.1 dns2=8.8.8.8
	for host in getent timeout ip; do command -v "$host" >/dev/null || exit 1; done
	ip -4 route get "$dns1" >/dev/null 2>&1 || { echo '[FAIL] 无可用 IPv4 路由，未切换到 IPv4 DNS' >&2; exit 1; }
	[[ -e $link || -L $link ]] || { echo '[FAIL] 缺少 /etc/resolv.conf' >&2; exit 1; }
	target=$(readlink -f "$link") || exit 1
	case "$target" in
		/run/systemd/resolve/stub-resolv.conf|/run/systemd/resolve/resolv.conf)
			[[ -L $link ]] || exit 1 ;;
		"$link") [[ -f $link && ! -L $link ]] || exit 1 ;;
		*) echo '[FAIL] DNS 由其他服务管理，未修改' >&2; exit 1 ;;
	esac
	if [[ ! -L $link ]] && [[ $(awk '$1=="nameserver" {print $2}' "$link" | paste -sd ' ' -) == "$dns1 $dns2" ]]; then
		for host in github.com ubuntu.com; do
			if timeout 8 getent -s dns ahostsv4 "$host" >/dev/null 2>&1; then
				echo "DNS地址: $dns1 $dns2（已配置）"
				exit 0
			fi
		done
		echo '[FAIL] DNS 地址已配置，但域名解析失败' >&2
		exit 1
	fi
	saved=$(mktemp -d "$VPS_START_STATE/dns.XXXXXXXX") || exit 1
	cp -Pp "$link" "$saved/original" || exit 1
	if [[ ! -L $link ]]; then
		flags=$(lsattr -d "$link" 2>/dev/null | awk '{print $1}')
		[[ $flags == *i* ]] && immutable=true
	fi
	new=$(mktemp /etc/.vps-start-resolv.XXXXXXXX) || exit 1
	printf 'nameserver %s\nnameserver %s\n' "$dns1" "$dns2" >"$new" || exit 1
	chmod 644 "$new" || exit 1
	trap 'exit 1' INT TERM HUP
	trap 'rc=$?
		if (( rc != 0 )); then
			echo "[WARN] DNS 验证失败，正在恢复原配置（备份：$saved/original）" >&2
			if [[ -e $link && ! -L $link ]]; then chattr -i "$link" 2>/dev/null || :; fi
			cp -Pp "$saved/original" "$saved/restore" && mv -Tf "$saved/restore" "$link" || echo "[FAIL] 自动恢复失败，请使用备份：$saved/original" >&2
			if [[ $immutable == true && -f $link ]]; then chattr +i "$link" || :; fi
		fi
		rm -f -- "$new" "$saved/restore"' EXIT
	if [[ $immutable == true ]]; then chattr -i "$link" || exit 1; fi
	mv -Tf "$new" "$link" || exit 1
	for host in github.com ubuntu.com; do
		if timeout 8 getent -s dns ahostsv4 "$host" >/dev/null 2>&1; then
			echo "DNS地址: $dns1 $dns2（原配置备份：$saved/original）"
			exit 0
		fi
	done
	exit 1
)

vps_run_item() {
	if [[ $1 == dns-auto ]]; then vps_dns_apply; else kpanel_system_tuning_run_item "$1"; fi
}

# 原版逐项状态输出。
kpanel_system_tuning_menu_item() {
	local item="$1" index="$2" label="$3"
	echo "------------------------------------------------"
	if ! vps_run_item "$item"; then
		echo -e "[${gl_hong}FAIL${gl_bai}] ${index}/12. ${label}，一条龙调优已停止"
		return 1
	fi
	# 上游的更新命令在子 shell 运行，回到主进程再记录是否需要重启。
	if [[ $item == system-update ]] && command -v apt-get >/dev/null && ! vps_kernel_check; then
		echo -e "[${gl_hong}FAIL${gl_bai}] 1/12. 内核检查未通过，停止后续调优"
		return 1
	fi
	if [[ $item == basic-tools ]]; then
		if kpanel_system_tuning_item_ready "$item" && btop --version >/dev/null 2>&1; then
			echo -e "[${gl_lv}OK${gl_bai}] ${index}/12. 默认系统工具已安装"
		else
			echo -e "[${gl_huang}WARN${gl_bai}] ${index}/12. 部分默认系统工具未安装或不可用，继续调优"
		fi
		return 0
	fi
	case "$item" in system-update|system-cleanup|dns-auto) ;; *)
		if ! kpanel_system_tuning_item_ready "$item"; then
			echo -e "[${gl_hong}FAIL${gl_bai}] ${index}/12. ${label}，完成态回读失败，一条龙调优已停止"
			return 1
		fi
	;; esac
	echo -e "[${gl_lv}OK${gl_bai}] ${index}/12. ${label}"
}

vps_memory() {
	local online
	read -r ram swap < <(awk '/^MemTotal:/ {m=$2} /^SwapTotal:/ {s=$2} END {print m,s}' /proc/meminfo)
	# 在线内存块包含内核预留的部分，避免把 16 GiB 机器误判为 15.x GiB。
	online=$(LC_ALL=C lsmem -b -n -r -o SIZE,STATE 2>/dev/null | awk '$2=="online" {n+=$1} END {printf "%.0f",n/1024}')
	[[ $ram =~ ^[1-9][0-9]*$ ]] || return 1
	if (( online > ram )); then ram=$online; fi
}

vps_swap() {
	local ram swap reason free_kb swapfile=/swapfile fstab_backup
	if ! vps_memory || [[ ! $ram =~ ^[1-9][0-9]*$ || ! $swap =~ ^[0-9]+$ ]]; then
		reason="无法读取内存信息"
	elif (( ram >= 16777216 )); then
		reason="内存 ≥ 16 GiB"
	elif (( swap > 0 )) || [[ -e /swapfile || -L /swapfile ]] || grep -Eq '^[[:space:]]*[^#[:space:]]+[[:space:]]+[^[:space:]]+[[:space:]]+swap[[:space:]]' /etc/fstab; then
		reason="保留已有 Swap 配置"
	else
		free_kb=$(df --output=avail / | awk 'NR==2 {print $1}')
		if [[ ! $free_kb =~ ^[0-9]+$ ]] || (( free_kb < 1572864 )); then
			reason="根分区可用空间不足 1.5 GiB"
		else
			fstab_backup="$VPS_START_STATE/fstab.$(date -u +%Y%m%dT%H%M%S).bak"
			cp -p /etc/fstab "$fstab_backup" || return 1
			if ! (set -e
				fallocate -l 1G "$swapfile"
				chmod 600 "$swapfile"
				mkswap "$swapfile" >/dev/null
				swapon "$swapfile"
				grep -qF "$swapfile none swap sw 0 0 # vps-start" /etc/fstab || printf '%s\n' "$swapfile none swap sw 0 0 # vps-start" >>/etc/fstab
				swapon --show=NAME | grep -qx "$swapfile"
			); then
				cp -p "$fstab_backup" /etc/fstab
				swapoff "$swapfile" >/dev/null 2>&1 || :
				rm -f -- "$swapfile"
				return 1
			fi
			echo -e "[${gl_lv}OK${gl_bai}] 3/12. 已创建并启用 1G Swap（未触碰已有 Swap）"
			return 0
		fi
	fi
	echo "------------------------------------------------"
	echo -e "[${gl_huang}SKIP${gl_bai}] 3/12. ${reason}，跳过虚拟内存配置"
}

vps_ssh_ready() {
	vps_start_ssh_ready
}

vps_ssh_verify() (
	local vs_config=/etc/ssh/sshd_config old_port ports id tx
	echo "------------------------------------------------"
	# 已安装 OpenSSH 时保留当前 socket/service 启动方式。
	if ! kpanel_system_tuning_ssh_server_ready; then
		kpanel_system_tuning_ensure_ssh_server || return 1
	fi
	# /run 是临时文件系统；切换 ssh.socket 后也可能重新清理此目录。
	vps_start_ensure_sshd_runtime_dir || return 1
	vps_start_recover_stale_ssh || return 1
	sshd -t || return 1
	ports=$(sshd -T | awk '$1=="port" {print $2}' | sort -nu)
	if [[ $ports == 5522 ]] && vps_ssh_ready; then
		echo -e "[${gl_lv}OK${gl_bai}] 4/12. SSH端口号已是：5522"
		return 0
	fi
	if [[ $(wc -l <<<"$ports") != 1 ]] || [[ ! $ports =~ ^[0-9]+$ ]]; then
		echo '[FAIL] 检测到多个或无明确 SSH 端口，未自动迁移，请手动确认' >&2
		return 1
	fi
	old_port=$ports
	if [[ -x /usr/bin/systemctl ]] &&
		! /usr/bin/systemctl is-active --quiet ssh.service &&
		! /usr/bin/systemctl is-active --quiet sshd.service &&
		! /usr/bin/systemctl is-active --quiet ssh.socket; then
		echo '[FAIL] SSH 服务与 socket 均未正常运行；先恢复 SSH 服务，再迁移端口' >&2
		return 1
	fi
	if [[ $old_port != 5522 ]] && [[ -n $(ss -H -ltnp 'sport = :5522') ]]; then
		echo '[FAIL] TCP 5522 已被占用；先确认占用进程，再迁移端口' >&2
		return 1
	fi
	if grep -RIsqE '^[[:space:]]*Port[[:space:]]+' /etc/ssh/sshd_config.d 2>/dev/null; then
		echo '[FAIL] sshd_config.d 中存在 Port 配置，未自动改写以避免冲突' >&2
		return 1
	fi
	id=$(date -u +%Y%m%dT%H%M%S)-$$
	tx="$VPS_START_STATE/$id"
	mkdir -p "$tx" || return 1
	chmod 700 "$tx" || return 1
	cp -p "$vs_config" "$tx/sshd_config" || return 1
	printf '%s\n' "${SSH_CONNECTION:-}" >"$tx/connection"
	echo '[SSH] 安装超时回滚计时器'
	vps_start_arm_ssh_rollback "$id" "$tx" || { echo '[FAIL] 回滚计时器安装失败' >&2; return 1; }
	if /usr/bin/systemctl is-active --quiet ssh.socket 2>/dev/null; then
		: >"$tx/socket-was-active" || return 1
		echo '[SSH] 按 Kejilion 逻辑准备 ssh.service'
		kpanel_system_tuning_prepare_ssh_service || { echo '[FAIL] SSH socket 切换为服务模式失败，等待自动回滚' >&2; return 1; }
	fi
	vps_start_ensure_sshd_runtime_dir || return 1
	echo '[SSH] 增加临时旧端口与 TCP 5522'
	printf '\n# vps-start: temporary-old-port\nPort %s\n# vps-start: target-port\nPort 5522\n' "$old_port" >>"$vs_config" || return 1
	vps_start_allow_tcp_5522 "$tx" || { echo '[FAIL] TCP 5522 防火墙检查失败' >&2; return 1; }
	sshd -t || { echo '[FAIL] 双端口 SSH 配置语法无效' >&2; return 1; }
	echo '[SSH] 按 Kejilion 逻辑重启 SSH 服务'
	restart_ssh_port service || { echo '[FAIL] SSH 服务重启失败' >&2; return 1; }
	if ! vps_ssh_ready; then
		echo '[FAIL] 5522 未监听，等待回滚或保留当前会话排查' >&2
		return 1
	fi
	echo "[WAIT] 已增加 SSH 5522，旧端口 $old_port 暂时保留。请从新窗口登录后运行："
	echo "       bash <(curl -fsSL $VPS_START_RAW_URL) --confirm-ssh $id"
)

vps_fail2ban_port() {
	local file=/etc/fail2ban/jail.d/90-vps-start.local action port attempt
	[[ -f $file && ! -L $file ]] && grep -qxF '# managed by vps-start' "$file" || {
		[[ ! -e $file && ! -L $file ]] || { echo '[FAIL] Fail2ban 配置文件已存在且不属于 VPS Start' >&2; return 1; }
		printf '# managed by vps-start\n[sshd]\nport = 5522\n' >"$file" || return 1
	}
	/usr/bin/systemctl restart fail2ban.service || return 1
	for attempt in {1..20}; do
		fail2ban-client ping >/dev/null 2>&1 && break
		sleep 0.5
	done
	fail2ban-client ping >/dev/null 2>&1 || { echo '[FAIL] Fail2ban 重启后未就绪' >&2; return 1; }
	action=$(fail2ban-client get sshd actions | awk 'NR==2 {print $1}') || return 1
	[[ -n $action ]] || return 1
	port=$(fail2ban-client get sshd action "$action" port) || return 1
	[[ $port == 5522 ]] || { echo "[FAIL] Fail2ban SSH 动作端口仍为 $port" >&2; return 1; }
	echo '[OK] Fail2ban SSH jail 已保护 TCP 5522'
}

# 只过滤已知提示。保留原始颜色、异常文本及未知的 KPANEL 状态。
vps_filter_output() {
	local line plain pending='' shown=0 skipped=0 blank=0 sponsors=0 section= ansi=$'\033''\[[0-9;]*m'
	local apt_notice='WARNING: apt does not have a stable CLI interface. Use with caution in scripts.'
	local f2b_notice="WARNING 'allowipv6' not defined in 'Definition'. Using default one: 'auto'"
	while IFS= read -r line || [[ -n $line ]]; do
		plain=$line
		while [[ $plain =~ $ansi ]]; do plain=${plain/"${BASH_REMATCH[0]}"/}; done
		if [[ -z $plain ]]; then
			if (( blank )); then continue; fi
			blank=1
		elif [[ $plain != "$apt_notice" ]]; then blank=0; fi
		if [[ -n $pending ]]; then
			# 上游 grep error 也会匹配正常赋值的 error_responses。
			if [[ $plain =~ ^[[:space:]]+net\.ipv4\.icmp_ignore_bogus_error_responses[[:space:]]*=[[:space:]]*1[[:space:]]*$ ]]; then
				skipped=1; continue
			fi
			if [[ $plain == '  '* ]]; then
				if (( !shown )); then printf '%s\n' "$pending"; shown=1; fi
			else
				if (( !shown && !skipped )); then printf '%s\n' "$pending"; fi
				pending=''
			fi
		fi
		# 只隐藏 LinuxMirrors 页脚和赞助商链接行，遇到其他输出立即恢复。
		case "$plain" in
			*'脚本运行完毕，更多使用教程详见官网'*'https://linuxmirrors.cn'*) continue ;;
			*'【赞助商广告】'*) sponsors=1; continue ;;
			'Powered by LinuxMirrors'*) sponsors=0; continue ;;
		esac
		if (( sponsors )) && [[ -n $plain ]]; then
			if [[ $plain =~ ^[[:space:]]+[^[:space:]]+[[:space:]]+.+[[:space:]]+https?://[^[:space:]]+[[:space:]]*$ &&
			      ! $plain =~ (错误|失败|WARN|ERROR|FAIL|[Ee]rror) ]]; then continue; fi
			sponsors=0
		fi
		case "$plain" in
			'━━━ 应用优化 ━━━') section=apply; continue ;;
			'━━━ 优化摘要 ━━━') section=summary; continue ;;
			'━━━ '*|'[OK] '*|'[FAIL] '*) section='' ;;
		esac
		case "$section:$plain" in
			'apply:[✓] '*|apply:|summary:|summary:┌*┐|summary:├*┤|summary:│*│|summary:└*┘|\
			'summary:网络优化完成！'|'summary:回滚命令: restore_network_defaults') continue ;;
		esac
		case "$plain" in
			"$apt_notice"|*'fail2ban.configreader '*' '"$f2b_notice") continue ;;
			'KPANEL_DNS_MANAGER systemd-resolved'|'KPANEL_DNS_MANAGER static'|'KPANEL_DNS_RESULT applied'|'KPANEL_DNS_RESULT unchanged') continue ;;
			KPANEL_F2B_MANAGER_STATUS=applied|KPANEL_F2B_MANAGER_STATUS=unchanged) continue ;;
			KPANEL_F2B_MANAGER_*=*)
				if [[ $plain =~ ^KPANEL_F2B_MANAGER_(VERSION|EVENT_HEX)=[0-9a-fA-F]+$ ||
				      $plain =~ ^KPANEL_F2B_MANAGER_(CURRENT_FAILED|TOTAL_FAILED|CURRENT_BANNED|TOTAL_BANNED|BANTIME|FINDTIME|MAXRETRY)=[0-9]+$ ||
				      $plain =~ ^KPANEL_F2B_MANAGER_(INSTALLED|RUNNING|ENABLED|AUTOSTART)=true$ ||
				      $plain =~ ^KPANEL_F2B_MANAGER_(BANS_TRUNCATED=false|JAIL=sshd|PROFILE=custom)$ ]]; then continue; fi ;;
			'[!] 部分参数不支持（已跳过）:') pending=$line; shown=0; skipped=0; continue ;;
		esac
		printf '%s\n' "$line"
	done
	if [[ -n $pending && $shown == 0 && $skipped == 0 ]]; then printf '%s\n' "$pending"; fi
}

{
if [[ $vs_action == --dns-only ]]; then
	kpanel_system_tuning_menu_item dns-auto 8 "自动优化DNS地址" || exit 1
	exit 0
fi
if [[ $vs_action == --ssh-only ]]; then
	vps_ssh_verify || exit 1
	exit 0
fi
if [[ $vs_action == --fail2ban-only ]]; then
	kpanel_system_tuning_menu_item ssh-defense 5 "启动fail2ban防御SSH暴力破解" || exit 1
	vps_fail2ban_port || exit 1
	exit 0
fi
vs_reboot=0
[[ -t 1 && -n ${TERM:-} ]] && clear
kpanel_system_tuning_menu_item system-update 1 "系统升级及依赖检查" || exit 1
if [[ $vs_action == --update-only ]]; then
	if [[ -f /run/reboot-required || $vs_reboot == 1 ]]; then echo "请手动重启服务器。"; fi
	exit 0
fi
kpanel_system_tuning_menu_item system-cleanup 2 "清理系统垃圾文件" || exit 1
vps_swap || exit 1
vps_ssh_verify || { echo -e "[${gl_hong}FAIL${gl_bai}] 4/12. SSH 5522 验证未通过，停止调优，请勿重启"; exit 1; }
kpanel_system_tuning_menu_item ssh-defense 5 "启动fail2ban防御SSH暴力破解" || exit 1
vps_fail2ban_port || exit 1
cd ~ || exit 1
f2b_status
kpanel_system_tuning_menu_item bbr 6 "开启${gl_huang}BBR${gl_bai}加速" || exit 1
kpanel_system_tuning_menu_item timezone-shanghai 7 "设置时区到${gl_huang}上海${gl_bai}" || exit 1
kpanel_system_tuning_menu_item dns-auto 8 "自动优化DNS地址" || exit 1
kpanel_system_tuning_menu_item ipv4-preferred 9 "设置网络为${gl_huang}IPv4优先${gl_bai}" || exit 1
kpanel_system_tuning_menu_item basic-tools 10 "安装默认系统工具" || exit 1
kpanel_system_tuning_menu_item kernel-auto 11 "Linux系统内核参数优化" || exit 1
echo "------------------------------------------------"
if vps_prompt; then
	echo -e "[${gl_lv}OK${gl_bai}] 12/12. 命令行美化已完成，重新连接 SSH 后生效"
else
	echo -e "[${gl_huang}WARN${gl_bai}] 12/12. 命令行美化未完成，请检查 root 的 Bash 启动文件"
fi
vps_ssh_ready || { echo "[FAIL] SSH 5522 最终检查未通过，请保留当前连接，暂勿重启"; exit 1; }
if [[ -f $VPS_START_STATE/pending ]]; then
	id=$(cat "$VPS_START_STATE/pending")
	: >"$VPS_START_STATE/$id/full-run-ok" || { echo '[FAIL] 无法记录一条龙流程完成状态，暂勿重启'; exit 1; }
fi
echo -e "${gl_lv}一条龙系统调优已完成${gl_bai}"
if [[ -f $VPS_START_STATE/pending ]]; then
	id=$(cat "$VPS_START_STATE/pending")
	if [[ -r $VPS_START_STATE/$id/deadline-epoch ]]; then
		deadline_epoch=$(cat "$VPS_START_STATE/$id/deadline-epoch")
		remaining=$((deadline_epoch - $(date -u +%s)))
		if (( remaining > 0 )); then
			printf '请保留旧窗口，在剩余 %d 分 %d 秒内用 5522 新开 SSH 连接，并在新窗口执行：\n' "$((remaining / 60))" "$((remaining % 60))"
			printf '%b%s%b\n' "$gl_qing" "bash <(curl -fsSL $VPS_START_RAW_URL) --confirm-ssh \"\$(cat $VPS_START_STATE/pending)\"" "$gl_bai"
		else
			echo '[WARN] SSH 确认期限已过，请先检查当前 SSH 端口及回滚状态，暂勿重启。'
		fi
	else
		echo '[WARN] 无法读取 SSH 确认期限，请保留当前连接，暂勿重启。'
	fi
else
	echo '[OK] 当前没有待确认的 SSH 端口迁移。'
fi
if [[ -f /run/reboot-required || $vs_reboot == 1 ]]; then echo "如需重启，请先确认 SSH 5522 可以登录。"; fi
} </dev/null 2>&1 | vps_filter_output
vs_result=("${PIPESTATUS[@]}")
if (( vs_result[0] != 0 )); then exit "${vs_result[0]}"; fi
exit "${vs_result[1]}"
