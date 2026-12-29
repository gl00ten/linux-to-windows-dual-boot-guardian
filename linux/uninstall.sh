#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-3.0-only
# Copyright (C) 2026 Linux-to-Windows Dual Boot Guardian contributors
set -euo pipefail
[[ $EUID -eq 0 ]] || { echo 'Run as root' >&2; exit 1; }
if [[ -f /etc/systemd/system/dual-boot-guardian.service ]]; then
    systemctl disable dual-boot-guardian.service
    state=$(systemctl show -p ActiveState --value dual-boot-guardian.service)
    if [[ $state == active || $state == activating || $state == deactivating ]]; then
        echo "Guardian is still running; wait for its current check to finish, then rerun uninstall." >&2
        exit 1
    fi
    rm -f /etc/systemd/system/dual-boot-guardian.service
fi
rm -f /usr/local/lib/dual-boot-guardian/guardian.py
rmdir /usr/local/lib/dual-boot-guardian 2>/dev/null || true
systemctl daemon-reload
echo 'Guardian removed. Configuration is retained in /etc/dual-boot-guardian; remove it manually if no longer needed. BootOrder was not changed.'
