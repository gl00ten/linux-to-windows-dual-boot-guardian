# SPDX-License-Identifier: GPL-3.0-only
# Copyright (C) 2026 Linux-to-Windows Dual Boot Guardian contributors
#Requires -RunAsAdministrator
param(
    [Parameter(Mandatory=$true)][string]$ConfigPath,
    [switch]$Enable,
    [switch]$AllowReboot
)
$ErrorActionPreference = 'Stop'
if ($PSVersionTable.PSEdition -ne 'Desktop') { throw 'Use Windows PowerShell 5.1 (powershell.exe), not pwsh' }
if ($AllowReboot -and -not $Enable) { throw '-AllowReboot requires -Enable' }
$dest = Join-Path $env:ProgramData 'LinuxToWindowsDualBootGuardian'
$task = 'Linux-to-Windows Dual Boot Guardian'
if ((Test-Path -LiteralPath $dest) -or (Get-ScheduledTask -TaskName $task -ErrorAction SilentlyContinue)) {
    throw 'Existing Guardian installation found; uninstall it before reinstalling'
}
$config = (Resolve-Path -LiteralPath $ConfigPath).Path
$admin = [System.Security.Principal.SecurityIdentifier]::new('S-1-5-32-544')
$system = [System.Security.Principal.SecurityIdentifier]::new('S-1-5-18')
$acl = New-Object System.Security.AccessControl.DirectorySecurity
$acl.SetOwner($admin)
$acl.SetAccessRuleProtection($true, $false)
foreach ($identity in @($admin, $system)) {
    $rule = [System.Security.AccessControl.FileSystemAccessRule]::new($identity, [System.Security.AccessControl.FileSystemRights]::FullControl, ([System.Security.AccessControl.InheritanceFlags]::ContainerInherit -bor [System.Security.AccessControl.InheritanceFlags]::ObjectInherit), [System.Security.AccessControl.PropagationFlags]::None, [System.Security.AccessControl.AccessControlType]::Allow)
    $acl.AddAccessRule($rule)
}
[System.IO.Directory]::CreateDirectory($dest, $acl) | Out-Null
if ((Get-Item -LiteralPath $dest).Attributes -band [System.IO.FileAttributes]::ReparsePoint) { throw 'Unsafe install directory' }
$actualAcl = Get-Acl -LiteralPath $dest
if (-not $actualAcl.AreAccessRulesProtected -or $actualAcl.GetOwner([System.Security.Principal.SecurityIdentifier]).Value -notin @($admin.Value,$system.Value)) { throw 'Unexpected installation directory permissions' }
foreach ($rule in $actualAcl.GetAccessRules($true,$true,[System.Security.Principal.SecurityIdentifier])) {
    if ($rule.IdentityReference.Value -notin @($admin.Value,$system.Value)) { throw 'Unexpected access rule; refusing to install privileged task' }
}
if (Get-ChildItem -LiteralPath $dest -Force) { throw 'Install directory is not empty' }
Copy-Item -LiteralPath (Join-Path $PSScriptRoot 'guardian.ps1') -Destination $dest
Copy-Item -LiteralPath (Join-Path $PSScriptRoot 'UefiNative.cs') -Destination $dest
Copy-Item -LiteralPath $config -Destination (Join-Path $dest 'config.json')
$exe = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
$script = Join-Path $dest 'guardian.ps1'
& $exe -NoProfile -ExecutionPolicy Bypass -File $script
if ($LASTEXITCODE -ne 0) { throw 'Dry run failed; no task registered. Inspect the log.' }
$argsLine = '-NoProfile -NonInteractive -ExecutionPolicy Bypass -File "' + $script + '" -Apply'
if ($AllowReboot) { $argsLine += ' -AllowReboot' }
$action = New-ScheduledTaskAction -Execute $exe -Argument $argsLine
$trigger = New-ScheduledTaskTrigger -AtStartup
$principal = New-ScheduledTaskPrincipal -UserId 'SYSTEM' -LogonType ServiceAccount -RunLevel Highest
$settings = New-ScheduledTaskSettingsSet -MultipleInstances IgnoreNew -StartWhenAvailable -ExecutionTimeLimit (New-TimeSpan -Minutes 5) -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -Disable:(-not $Enable)
Register-ScheduledTask -TaskName $task -Action $action -Trigger $trigger -Principal $principal -Settings $settings -ErrorAction Stop | Out-Null
Write-Host 'Startup task registered. Task enabled:' ([bool]$Enable) 'Automatic reboot enabled:' ([bool]$AllowReboot)
if (-not $Enable) { Write-Host 'Enable later with: Enable-ScheduledTask -TaskName "Linux-to-Windows Dual Boot Guardian"' }
