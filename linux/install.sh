#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-3.0-only
# Copyright (C) 2026 Linux-to-Windows Dual Boot Guardian contributors
set -euo pipefail
if [[ $EUID -ne 0 || $# -lt 1 || $# -gt 2 || ( $# -eq 2 && $2 != --enable ) ]]; then
    echo 'Usage: sudo bash linux/install.sh CONFIG.json [--enable]' >&2; exit 2
fi
here=$(cd -- "$(dirname -- "$0")" && pwd)
config=$(realpath -- "$1")
command -v python3 >/dev/null
command -v efibootmgr >/dev/null
command -v systemctl >/dev/null
[[ -d /sys/firmware/efi/efivars ]] || { echo 'UEFI variables unavailable' >&2; exit 1; }
for p in /etc/dual-boot-guardian /usr/local/lib/dual-boot-guardian /etc/systemd/system/dual-boot-guardian.service; do
    [[ ! -e $p && ! -L $p ]] || { echo "Already exists: $p; uninstall first" >&2; exit 1; }
done
python3 "$here/guardian.py" check --config "$config"
install -d -m 0755 /usr/local/lib/dual-boot-guardian
install -d -m 0700 /etc/dual-boot-guardian
install -m 0755 "$here/guardian.py" /usr/local/lib/dual-boot-guardian/guardian.py
install -m 0600 "$config" /etc/dual-boot-guardian/config.json
install -m 0644 "$here/dual-boot-guardian.service" /etc/systemd/system/dual-boot-guardian.service
systemctl daemon-reload
if [[ ${2:-} == --enable ]]; then
    systemctl enable --now dual-boot-guardian.service
else
    echo 'Installed, not enabled. Run: sudo systemctl enable --now dual-boot-guardian.service'
fi
