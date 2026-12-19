#!/usr/bin/env bash
set -u
repo=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
cd "$repo" || exit 1

fail=0
run() {
	local name=$1; shift
	if "$@" >/tmp/vps-start-test.out 2>&1; then
		echo "[OK] $name"
	else
		echo "[FAIL] $name"
		cat /tmp/vps-start-test.out
		fail=1
	fi
}

run 'shell syntax' bash -n install.sh
run 'version file' test "$(<VERSION)" = 'v0.1.0-baseline'
run 'version output' bash install.sh --version
run 'preview' bash install.sh --preview
if grep -q 'kpanel_system_tuning_menu_item swap-1g' install.sh; then
	echo '[FAIL] swap wrapper still calls destructive upstream swap item'
	fail=1
else
	echo '[OK] swap wrapper boundary'
fi
if grep -qE '^[[:space:]]*(command )?install -d' install.sh; then
	echo '[FAIL] non-absolute install command may be shadowed by Kejilion'
	fail=1
else
	echo '[OK] system install command uses absolute path'
fi

rm -f /tmp/vps-start-test.out
exit "$fail"
