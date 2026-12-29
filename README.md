<p align="center">
  <img src="assets/logo.svg" alt="Dual Boot Guardian shield" width="160">
</p>

# Linux-to-Windows Dual Boot Guardian

**Keep Linux first. Keep Windows independent. Recover the boot order automatically.**

Guardian is a small, experimental UEFI boot-order watchdog for dual-boot computers. It is not a new bootloader: it protects a working GRUB, systemd-boot, rEFInd, or other explicitly selected EFI loader by monitoring the motherboard's `BootOrder` variable from both Linux and Windows.

Windows updates, OS installations and some firmware implementations may reorder the UEFI entries. If Windows becomes the default, Guardian can put your preferred Linux loader back first. Its optional Windows restart feature returns you to the preferred Linux bootloader when a direct Windows boot coincides with a repaired boot order, provided its safety checks permit it.

> **v0.1.0 — experimental.** The original machine-specific prototype was tested end-to-end on one Manjaro / Windows 11 dual-boot PC. The portable version has Linux fixture tests and a Windows fixture-test workflow; the generalized Windows installer and firmware-changing paths still require testing on real hardware. Review the dry run carefully. Keep a working firmware recovery route and backups before enabling repairs.

## What it does

- Identifies configured EFI entries using **GPT partition GUID + EFI executable path**, not just `Boot0002` or a display label.
- Supports an ordered list of preferred Linux entries (e.g. the distribution's loader, then a fallback loader), plus Windows Boot Manager.
- Preserves unrelated entries and their relative order; avoids writes when the desired order already matches.
- Checks and restores the priority on Linux startup (systemd) and Windows startup (Task Scheduler).
- Detects direct Windows boots using `BootCurrent` and the selected entry's firmware device path.
- Offers **optional** automatic Windows restart only after a changed `BootOrder` has been repaired and verified. Existing `BootNext`, detected update-pending markers, a detected interactive session, or a six-hour cooldown suppress the restart.
- Has read-only discovery, a dry run, a persistent Windows log, Linux journal logging, installers and uninstallers.

## How it works

```mermaid
flowchart TD
  A[System starts] --> B[Read configured EFI entries and BootOrder]
  B --> C{Valid Linux entry found?}
  C -->|No| D[Log error; do not write]
  C -->|Yes| E{Order already desired?}
  E -->|Yes| F[Continue normally]
  E -->|No| G[Restore configured priority; verify]
  G --> H{Windows booted directly and restart enabled?}
  H -->|No| F
  H -->|Yes| I{Restart safety checks pass?}
  I -->|No| F
  I -->|Yes| J[Restart into preferred loader]
```

A deliberate direct Windows boot with an already-correct permanent `BootOrder` is **not** a reason to reboot. The Linux service never requests a restart. Guardian writes `BootOrder`, not `BootNext`, `Boot####` definitions, EFI executables, Secure Boot keys, partitions or the Windows OS boot configuration.

## Requirements and precautions

- A UEFI/GPT dual-boot installation with both operating systems already bootable; EFI loaders can share an ESP or use separate ESPs.
- Linux with systemd, Python **3.10+**, `efibootmgr`, and root privileges.
- Windows 10/11 with Windows PowerShell **5.1** (`powershell.exe`), Task Scheduler, and Administrator privileges. Windows support is experimental, and the prototype was tested on Windows 11 only.
- Known-good UEFI entries for Linux and Windows. The installer does **not** create or reinstall GRUB.
- If BitLocker/device encryption is on, obtain the recovery key before changing EFI boot priority. Changes can trigger a recovery prompt. Guardian does not disable Secure Boot or BitLocker.

Record the original boot order and confirm that you can select both OSes with the motherboard's own boot menu. Back up your EFI partition(s) using an appropriate tool. Test the desired Linux entry and Windows entry individually before enabling Guardian.

## Quick start

### 1 — Discover and configure in Linux

Extract or clone the repository. Open a terminal in its root directory:

```bash
sudo python3 linux/guardian.py discover
```

Example output (illustrative, **do not copy these boot numbers blindly**):

```text
BootOrder: 0000,0002,0001
Boot0000* Windows Boot Manager
Boot0001* UEFI OS
Boot0002* ExampleLinux
```

Select the already-tested Linux entry, optional tested fallback(s), and the actual Windows Boot Manager entry. The order of `--linux` arguments is the desired priority. Using the example above:

```bash
sudo python3 linux/guardian.py configure --linux 0002 0001 --windows 0000 --output guardian.json
```

If you have only one Linux entry, pass just that number. The tool produces `guardian.json` containing the selected GPT partition GUIDs, EFI paths, and optional discovery hints. It doesn't write EFI variables. Inspect the file and copy it to Windows privately; don't commit it to a public repository. `config.example.json` uses fictitious values and is not an installable configuration.

### 2 — Linux: dry run, install, enable

```bash
sudo python3 linux/guardian.py check --config guardian.json
```

Check the current and desired order. No firmware changes occur without `--apply`. When satisfied:

```bash
sudo bash linux/install.sh guardian.json
```

The installer installs the files and a disabled/not-enabled systemd service. Explicitly enable and run it (this permits firmware writes):

```bash
sudo systemctl enable --now dual-boot-guardian.service
sudo journalctl -u dual-boot-guardian.service -n 20 --no-pager
```

A manual check uses `/usr/local/lib/dual-boot-guardian/guardian.py` and `/etc/dual-boot-guardian/config.json`. Add `--apply` only if you intend to change the boot order.

### 3 — Windows: dry run, install, enable

Copy the repository and **the same generated `guardian.json`** to Windows, in the repository root. Start **Windows PowerShell 5.1 as Administrator**, and navigate to that directory. Run the read-only firmware check:

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\windows\guardian.ps1 -ConfigPath .\guardian.json
```

Review the reported order. Then install the task, initially disabled:

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\windows\install.ps1 -ConfigPath .\guardian.json
```

To enable repair-only mode:

```powershell
Enable-ScheduledTask -TaskName 'Linux-to-Windows Dual Boot Guardian'
Start-ScheduledTask -TaskName 'Linux-to-Windows Dual Boot Guardian'
```

Alternatively, **instead of the preceding install command**, install with repair enabled at startup and the opt-in automatic reboot policy:

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\windows\install.ps1 -ConfigPath .\guardian.json -Enable -AllowReboot
```

If already installed in repair-only mode, uninstall with `-Purge` (back up your log/config first) then reinstall with the chosen options. The files are installed in an Administrator/SYSTEM-only directory under `ProgramData`. The scheduled task uses Windows PowerShell as SYSTEM. The execution policy override applies only to the launched PowerShell process; it does not change your machine's policy.

### 4 — Verify normal operation

Linux:

```bash
sudo efibootmgr -v
sudo journalctl -b -u dual-boot-guardian.service --no-pager
```

Windows (Administrator PowerShell):

```powershell
Get-ScheduledTaskInfo -TaskName 'Linux-to-Windows Dual Boot Guardian'
Get-Content "$env:ProgramData\LinuxToWindowsDualBootGuardian\watchdog.log" -Tail 20
```

Typical output (illustrative):

```text
BootCurrent: 0002
Direct Windows boot: False
Current order: 0002,0001,0000
Desired order: 0002,0001,0000
Boot order already correct
```

Test normal Linux and Windows boots first; only then consider a controlled recovery test. See [testing and recovery](docs/TESTING.md).

## Pause, uninstall, recover

Pause repair on Linux (let any in-progress check finish; do not interrupt a firmware write):

```bash
sudo systemctl disable dual-boot-guardian.service
```

Pause repair on Windows:

```powershell
Disable-ScheduledTask -TaskName 'Linux-to-Windows Dual Boot Guardian'
```

Uninstall scripts:

```bash
sudo bash linux/uninstall.sh
```

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\windows\uninstall.ps1
```

Linux leaves `/etc/dual-boot-guardian/config.json`; Windows leaves its config and log files. Remove the retained Linux directory yourself after backup, or use `-Purge` with the Windows uninstaller to remove Guardian's known files and logs. A future install requires the previous installation directory to be removed after backup. Uninstalling will **not** restore an earlier firmware boot order; use your firmware's boot menu or its supported configuration tool. Keep your original `efibootmgr -v` / `bcdedit /enum firmware /v` output on hand.

If testing a system that already has the earlier prototype installed, disable its `uefi-order-watchdog.service` / `UEFI Boot Watchdog` scheduled task before enabling these new services. Avoid competing boot-order automation.

## Limitations

- This is a **boot-order** guardian, not a UEFI repair utility. It cannot verify that EFI executables actually run, recreate missing firmware records, recover a corrupted EFI partition, repair GRUB, or restore a deleted loader. If no configured active Linux entry is found, it fails closed. Linux can locate matching existing entries absent from `BootOrder`; Windows scans the current order, current entry and stored boot-number hints, so an absent and renumbered entry outside that set may not be found.
- Firmware may ignore, reorder or remove entries after a restart. Automatic repair is only possible if at least one configured loader still exists and boots an installed watchdog.
- Automatic restart is optional, never forced with `/f`, and uses best-effort checks; the checks cannot detect every update, restart condition or user session. On a suppressed restart, the order may already have been repaired; the user can restart normally when ready. The six-hour cooldown limits repeated watchdog restart requests, not every possible firmware failure.
- Windows can modify boot priority after the startup task has already run. This version checks at startup, not continuously.
- No telemetry, support for legacy BIOS/MBR, Secure Boot modification, or general bootloader management.

## Development

See [publishing instructions](docs/PUBLISHING.md) for how to publish a new GitHub repository and announce the release.

```bash
python3 -m unittest discover -s tests -v
```

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\windows\guardian.ps1 -SelfTest
```

These tests use synthetic entries and never access or modify real firmware. The CI workflow is provided for Linux and Windows fixture checks. See [testing and recovery](docs/TESTING.md) and [contributing](CONTRIBUTING.md).

## References

- [UEFI Boot Manager specification](https://uefi.org/specs/UEFI/2.11/03_Boot_Manager.html)
- [ArchWiki: Windows changes boot order](https://wiki.archlinux.org/title/Unified_Extensible_Firmware_Interface#Windows_changes_boot_order)
- [efibootmgr](https://github.com/rhboot/efibootmgr)
- [Microsoft GetFirmwareEnvironmentVariableExW](https://learn.microsoft.com/en-us/windows/win32/api/winbase/nf-winbase-getfirmwareenvironmentvariableexw)
- [Microsoft SetFirmwareEnvironmentVariableExW](https://learn.microsoft.com/en-us/windows/win32/api/winbase/nf-winbase-setfirmwareenvironmentvariableexw)

Related projects include [bcdedit-revert-uefi-gpt-boot-order](https://github.com/mmseng/bcdedit-revert-uefi-gpt-boot-order), [boot-switcher](https://github.com/windystrife/boot-switcher), and [uefi-boot-manager](https://github.com/nauman73/uefi-boot-manager). Guardian is a separate, independently developed implementation.

## License

GNU General Public License, version 3 only (GPL-3.0-only). See [LICENSE](LICENSE). The original project logo is included under the same license.
