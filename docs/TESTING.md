# Testing and recovery

Guardian is experimental. The earlier, machine-specific prototype was tested on one physical system with separate Manjaro and Windows 11 EFI partitions: a deliberately changed firmware order was restored by Windows at startup, it then restarted before login, and the Linux service reported that the correct order was already in place. The generalized implementation must still be validated on other hardware. The automated tests are synthetic and do not write firmware.

## Safe baseline

1. Save your data and obtain any BitLocker recovery key.
2. Record `sudo efibootmgr -v` on Linux and `bcdedit /enum firmware /v` in administrator Windows PowerShell. These commands read firmware information. Keep the records privately.
3. Test both EFI entries from your UEFI firmware menu, and verify that the Linux menu (if used) boots Windows. Do not select an untested fallback.
4. Configure and run Guardian in dry-run mode from both OSes. Check that the selected entries and desired order are correct. Stop if anything is ambiguous.
5. Enable only repair mode first. Verify both startup services and logs, including a deliberate direct Windows boot while Linux remains first. There should be no restart or write if the order is already correct.

## Optional controlled recovery test

Only attempt this after the baseline works and you know how to reach your firmware boot menu. In administrator Windows PowerShell, save open work and temporarily promote Windows:

```powershell
bcdedit /set '{fwbootmgr}' displayorder '{bootmgr}' /addfirst
```

Test restoration without rebooting:

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "$env:ProgramData\LinuxToWindowsDualBootGuardian\guardian.ps1" -Apply
```

The expected log is `Boot order successfully restored`. Verify `bcdedit /enum firmware /v`. If repair fails, **do not proceed to a stress test**; manually restore the recorded order using firmware setup or a supported OS tool.

For an actual startup recovery test, temporarily promote Windows again, restart, and do not sign in until the watchdog has had time to run. With repair-only mode, Windows should stay running but its permanent order should be restored. With optional `-AllowReboot` enabled and no safety check triggered, Windows should request a non-forced restart into the preferred Linux entry. If the restart is skipped, inspect the Windows log and restart manually when ready.

On Linux, `sudo journalctl -b -u dual-boot-guardian.service --no-pager` shows the service's result. `Boot order already correct` plus the Windows log reporting restoration and restart is evidence that Windows performed the repair before Linux started.

## Recovery when Guardian can't help

Use the firmware menu to select a working bootloader or trusted rescue medium. If you can boot Linux, `sudo efibootmgr -v` shows current entries. Compare them with your recorded order; only set an order with `efibootmgr -o ...` after checking every number. If you can boot Windows, inspect `bcdedit /enum firmware /v` and consult your firmware/OS documentation. Neither script can reinstall the bootloader, recover Secure Boot keys, or restore removed partitions. Do not turn off BitLocker or Secure Boot just to run Guardian.

## Reporting a test

Include OS/distribution versions, system firmware make/version if comfortable, whether ESPs are shared or separate, Guardian version, reproduction steps, expected result and actual result. Remove personal usernames, raw machine-specific partition UUIDs if desired, disk serials, recovery keys, and any sensitive command lines before sharing logs. Please do not attach private configuration files unredacted.
