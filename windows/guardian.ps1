# SPDX-License-Identifier: GPL-3.0-only
# Copyright (C) 2026 Linux-to-Windows Dual Boot Guardian contributors
param(
    [string]$ConfigPath = (Join-Path $PSScriptRoot 'config.json'),
    [switch]$Apply,
    [switch]$AllowReboot,
    [switch]$SelfTest
)

$ErrorActionPreference = 'Stop'
$root = $PSScriptRoot

function Log([string]$Message) {
    $line = "$(Get-Date -Format 'yyyy-MM-dd HH:mm:ss') $Message"
    Add-Content -LiteralPath (Join-Path $root 'watchdog.log') -Value $line -Encoding UTF8
    Write-Host $line
}

function Validate-Selector($selector) {
    if ($null -eq $selector -or $selector.partition_guid -notmatch '^[a-fA-F0-9]{8}(-[a-fA-F0-9]{4}){3}-[a-fA-F0-9]{12}$' -or
        $selector.loader_path -notmatch '^\\EFI\\[^\r\n()]+\.efi$') {
        throw 'Invalid GPT partition GUID or EFI loader path'
    }
    if ($null -ne $selector.number_hint -and $selector.number_hint -notmatch '^[a-fA-F0-9]{4}$') {
        throw 'Invalid boot number hint'
    }
}

function Validate-Config($config) {
    if ($config.schema_version -ne 1 -or $config.linux -isnot [array] -or $config.linux.Count -eq 0) {
        throw 'Unsupported or incomplete configuration'
    }
    $targets = @($config.linux) + @($config.windows)
    $seen = @{}
    foreach ($s in $targets) {
        Validate-Selector $s
        $key = "$($s.partition_guid.ToLowerInvariant())|$($s.loader_path.ToLowerInvariant())"
        if ($seen.ContainsKey($key)) { throw 'Duplicate EFI selector' }
        $seen[$key] = $true
    }
    if ($config.windows.loader_path -ne '\EFI\Microsoft\Boot\bootmgfw.efi') {
        throw 'Windows selector must identify Windows Boot Manager'
    }
}

function Find-Entry($Entries, $Selector) {
    $Entries | Where-Object {
        $_.Active -and $_.Partition -eq $Selector.partition_guid -and $_.Path -eq $Selector.loader_path
    } | Select-Object -First 1
}

function Get-DesiredOrder($Entries, $Order, $Config) {
    $preferred = @(
        foreach ($target in $Config.linux) {
            $e = Find-Entry $Entries $target
            if ($null -ne $e) { [uint16]$e.Number }
        }
    )
    if ($preferred.Count -eq 0) { throw 'No active configured Linux EFI entry found; refusing to write' }
    $windows = Find-Entry $Entries $Config.windows
    if ($null -ne $windows) { $preferred += [uint16]$windows.Number }
    @((@($preferred) + @($Order)) | Select-Object -Unique)
}

function Format-Order($Values) {
    ($Values | ForEach-Object { '{0:X4}' -f $_ }) -join ','
}

if (-not ('UefiWatch' -as [type])) {
    Add-Type -Path (Join-Path $root 'UefiNative.cs')
}

if ($SelfTest) {
    [UefiWatch]::SelfTest()
    $cfg = [pscustomobject]@{
        schema_version = 1
        linux = @([pscustomobject]@{ partition_guid = '11111111-2222-3333-4444-555555555555'; loader_path = '\EFI\Example\grubx64.efi' })
        windows = [pscustomobject]@{ partition_guid = 'aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee'; loader_path = '\EFI\Microsoft\Boot\bootmgfw.efi' }
    }
    Validate-Config $cfg
    $entries = @(
        [pscustomobject]@{ Number = 7; Active = $true; Partition = $cfg.linux[0].partition_guid; Path = $cfg.linux[0].loader_path },
        [pscustomobject]@{ Number = 4; Active = $true; Partition = $cfg.windows.partition_guid; Path = $cfg.windows.loader_path }
    )
    $desired = @(Get-DesiredOrder $entries @(4,9,7) $cfg)
    if (($desired -join ',') -ne '7,4,9') { throw 'Boot-order planning test failed' }
    $rejected = $false
    try { Get-DesiredOrder @($entries[1]) @(4,9) $cfg } catch { $rejected = $true }
    if (-not $rejected) { throw 'Missing Linux target not rejected' }
    Write-Host 'PASS: native parser, order planner, and missing Linux guard (no firmware access)'
    return
}

try {
    if ($AllowReboot -and -not $Apply) { throw '-AllowReboot requires -Apply' }
    if (Test-Path -LiteralPath (Join-Path $root 'disabled')) {
        Log 'Watchdog disabled'
        return
    }
    $cfg = Get-Content -LiteralPath $ConfigPath -Raw | ConvertFrom-Json
    Validate-Config $cfg

    [UefiWatch]::Enable()
    [uint16[]]$order = @([UefiWatch]::Numbers('BootOrder'))
    $currentNumbers = @([UefiWatch]::Numbers('BootCurrent'))
    if ($currentNumbers.Count -ne 1 -or $order.Count -eq 0) { throw 'Invalid boot variable values' }
    $current = $currentNumbers[0]

    $hints = @(
        foreach ($s in (@($cfg.linux) + @($cfg.windows))) {
            if ($null -ne $s.number_hint) { [Convert]::ToUInt16($s.number_hint, 16) }
        }
    )
    $candidates = @((@($order) + @($current) + $hints) | Select-Object -Unique)
    $entries = @(
        foreach ($number in $candidates) {
            try {
                $entry = [UefiWatch]::Entry([uint16]$number)
                if ($null -ne $entry) { $entry }
            } catch {
                Log "Cannot inspect Boot$('{0:X4}' -f $number): $($_.Exception.Message)"
            }
        }
    )

    $currentEntry = $entries | Where-Object { $_.Number -eq $current } | Select-Object -First 1
    $direct = $null -ne $currentEntry -and $currentEntry.Partition -eq $cfg.windows.partition_guid -and $currentEntry.Path -eq $cfg.windows.loader_path
    [uint16[]]$desired = @(Get-DesiredOrder $entries $order $cfg)

    Log ("BootCurrent: {0:X4}" -f $current)
    Log "Direct Windows boot: $direct"
    Log ("Current order: " + (Format-Order $order))
    Log ("Desired order: " + (Format-Order $desired))
    if (($order -join ',') -eq ($desired -join ',')) {
        Log 'Boot order already correct'
        return
    }
    if (-not $Apply) {
        Log 'Dry run: no firmware changes made'
        return
    }

    [UefiWatch]::WriteOrder($order, $desired)
    if (([UefiWatch]::Numbers('BootOrder') -join ',') -ne ($desired -join ',')) {
        throw 'Boot order verification failed; inspect firmware manually'
    }
    Log 'Boot order successfully restored'

    if (-not $direct -or -not $AllowReboot) { return }
    if ([UefiWatch]::Exists('BootNext')) {
        Log 'Reboot skipped: pending BootNext override'
        return
    }
    if ((Test-Path 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Component Based Servicing\RebootPending') -or
        (Test-Path 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\WindowsUpdate\Auto Update\RebootRequired')) {
        Log 'Reboot skipped: pending Windows update'
        return
    }
    if ((Get-CimInstance Win32_ComputerSystem).UserName -or (Get-Process explorer -ErrorAction SilentlyContinue)) {
        Log 'Reboot skipped: interactive user or desktop session detected'
        return
    }
    $stamp = Join-Path $root 'last-reboot'
    if ((Test-Path -LiteralPath $stamp) -and
        (((Get-Date).ToUniversalTime() - (Get-Item -LiteralPath $stamp).LastWriteTimeUtc).TotalHours -lt 6)) {
        Log 'Reboot skipped: six-hour cooldown'
        return
    }
    Set-Content -LiteralPath $stamp -Value (Get-Date -Format o)
    Log 'Restarting into configured Linux bootloader'
    & "$env:SystemRoot\System32\shutdown.exe" /r /t 0
    if ($LASTEXITCODE -ne 0) { throw "Shutdown request failed: $LASTEXITCODE" }
} catch {
    Log "ERROR: $($_.Exception.Message)"
    exit 1
}
