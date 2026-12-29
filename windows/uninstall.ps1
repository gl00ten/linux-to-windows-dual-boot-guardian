# SPDX-License-Identifier: GPL-3.0-only
# Copyright (C) 2026 Linux-to-Windows Dual Boot Guardian contributors
#Requires -RunAsAdministrator
param([switch]$Purge)
$ErrorActionPreference = 'Stop'
$task = 'Linux-to-Windows Dual Boot Guardian'
$dest = Join-Path $env:ProgramData 'LinuxToWindowsDualBootGuardian'
if (Get-ScheduledTask -TaskName $task -ErrorAction SilentlyContinue) {
    Disable-ScheduledTask -TaskName $task | Out-Null
    if ((Get-ScheduledTask -TaskName $task).State -eq 'Running') { throw 'Guardian is still running. Wait for the current check to finish and retry uninstall.' }
    Unregister-ScheduledTask -TaskName $task -Confirm:$false
}
if (Test-Path -LiteralPath $dest) {
    if ((Get-Item -LiteralPath $dest).Attributes -band [System.IO.FileAttributes]::ReparsePoint) { throw 'Unsafe install directory' }
    foreach ($name in @('guardian.ps1','UefiNative.cs')) {
        $p = Join-Path $dest $name
        if (Test-Path -LiteralPath $p) { Remove-Item -LiteralPath $p }
    }
    if ($Purge) {
        foreach ($name in @('config.json','watchdog.log','last-reboot','disabled')) {
            $p = Join-Path $dest $name
            if (Test-Path -LiteralPath $p) { Remove-Item -LiteralPath $p }
        }
        if (-not (Get-ChildItem -LiteralPath $dest -Force)) { Remove-Item -LiteralPath $dest }
    }
}
Write-Host 'Guardian removed. BootOrder was not changed. Logs/config retained unless -Purge used.'
