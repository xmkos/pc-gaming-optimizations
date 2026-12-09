param([switch]$NoPause)

<#
.SYNOPSIS
    Reverts all changes made by 02-Apply-Optimizations.ps1 using backup-state.json
    (or restores standard Windows defaults if no backup file is present).
#>

if (-not ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
    Write-Host "Requesting Administrator privileges..." -ForegroundColor Yellow
    $argList = "-NoProfile -ExecutionPolicy Bypass -File `"$PSCommandPath`""
    if ($NoPause) { $argList += " -NoPause" }
    Start-Process powershell.exe -Verb RunAs -ArgumentList $argList
    exit
}

$ErrorActionPreference = 'Continue'
$repoRoot   = Split-Path -Parent $PSScriptRoot
$backupPath = Join-Path $repoRoot 'backup-state.json'

Write-Host "============================================================" -ForegroundColor Cyan
Write-Host " Reverting Windows Gaming Optimizations" -ForegroundColor Cyan
Write-Host "============================================================" -ForegroundColor Cyan

if (Test-Path $backupPath) {
    $b = Get-Content $backupPath -Raw | ConvertFrom-Json
    Write-Host "Loaded rollback snapshot from backup-state.json ($($b.CreatedAt))" -ForegroundColor Gray

    if ($b.EthernetAdapter) {
        Write-Host "`n[1/7] Restoring Ethernet adapter '$($b.EthernetAdapter)'..." -ForegroundColor Yellow
        foreach ($p in $b.EthernetProps) {
            Set-NetAdapterAdvancedProperty -Name $b.EthernetAdapter -DisplayName $p.DisplayName -DisplayValue $p.OldValue -NoRestart -ErrorAction SilentlyContinue
            Write-Host "  Restored '$($p.DisplayName)' -> $($p.OldValue)" -ForegroundColor Green
        }
        Enable-NetAdapterPowerManagement -Name $b.EthernetAdapter -ErrorAction SilentlyContinue
        Restart-NetAdapter -Name $b.EthernetAdapter -ErrorAction SilentlyContinue
    }

    if ($b.WifiAdapter) {
        Enable-NetAdapterPowerManagement -Name $b.WifiAdapter -ErrorAction SilentlyContinue
    }

    if ($b.DisabledWifiAdapter) {
        Write-Host "`n[2/7] Re-enabling Wi-Fi '$($b.DisabledWifiAdapter)'..." -ForegroundColor Yellow
        Enable-NetAdapter -Name $b.DisabledWifiAdapter -Confirm:$false -ErrorAction SilentlyContinue
        Write-Host "  Re-enabled '$($b.DisabledWifiAdapter)'." -ForegroundColor Green
    }

    Write-Host "`n[3/7] Restoring Registry settings..." -ForegroundColor Yellow
    foreach ($r in $b.RegistryBackup) {
        if ($r.Existed) {
            Set-ItemProperty -Path $r.Path -Name $r.Name -Value $r.OldValue -Type $r.Type -ErrorAction SilentlyContinue
            Write-Host "  Restored $($r.Name) -> $($r.OldValue)" -ForegroundColor Green
        } else {
            Remove-ItemProperty -Path $r.Path -Name $r.Name -ErrorAction SilentlyContinue
            Write-Host "  Removed added value $($r.Name)" -ForegroundColor Green
        }
    }

    Write-Host "`n[4/7] Restoring Services..." -ForegroundColor Yellow
    foreach ($s in $b.DisabledServices) {
        $mode = if ($s.OldStartMode -eq 'Auto') { 'Automatic' } else { 'Manual' }
        Set-Service -Name $s.Name -StartupType $mode -ErrorAction SilentlyContinue
        Write-Host "  Restored service '$($s.Name)' -> $mode" -ForegroundColor Green
    }

    Write-Host "`n[5/7] Removing script-added Defender exclusions..." -ForegroundColor Yellow
    foreach ($d in $b.AddedDefenderPaths) {
        Remove-MpPreference -ExclusionPath $d -ErrorAction SilentlyContinue
        Write-Host "  Removed exclusion: $d" -ForegroundColor Green
    }

    Write-Host "`n[6/7] Removing Auto-Guard task & restoring Overlay DLLs, Vulkan Layers & UWP startups..." -ForegroundColor Yellow
    $tName = if ($b.ScheduledTaskName) { $b.ScheduledTaskName } else { 'PCGamingOpt-OverlayGuard' }
    if (Get-ScheduledTask -TaskName $tName -ErrorAction SilentlyContinue) {
        Unregister-ScheduledTask -TaskName $tName -Confirm:$false -ErrorAction SilentlyContinue
        Write-Host "  Removed sign-in task '$tName'." -ForegroundColor Green
    }
    $everyoneSid = New-Object System.Security.Principal.SecurityIdentifier('S-1-1-0')
    $denyRxRule  = New-Object System.Security.AccessControl.FileSystemAccessRule(
        $everyoneSid,
        [System.Security.AccessControl.FileSystemRights]::ReadAndExecute,
        [System.Security.AccessControl.AccessControlType]::Deny
    )
    if ($b.PSObject.Properties['AclBlockedDlls']) {
        foreach ($item in $b.AclBlockedDlls) {
            if (Test-Path -LiteralPath $item.Path) {
                try {
                    $acl = Get-Acl -LiteralPath $item.Path -ErrorAction Stop
                    $acl.RemoveAccessRuleAll($denyRxRule)
                    Set-Acl -LiteralPath $item.Path -AclObject $acl -ErrorAction Stop
                    Write-Host ("  Unblocked ACL [{0}]: {1}" -f $item.Label, (Split-Path $item.Path -Leaf)) -ForegroundColor Green
                } catch {}
            }
        }
    }
    foreach ($dll in $b.DisabledOverlayDlls) {
        if (Test-Path -LiteralPath $dll.DisabledPath) {
            Rename-Item -LiteralPath $dll.DisabledPath -NewName (Split-Path $dll.OriginalPath -Leaf) -ErrorAction SilentlyContinue
            Write-Host ("  Restored [{0}]: {1}" -f $dll.Label, (Split-Path $dll.OriginalPath -Leaf)) -ForegroundColor Green
        }
    }
    foreach ($v in $b.DisabledVulkanLayers) {
        Set-ItemProperty -Path $v.Key -Name $v.Name -Value 0 -Type DWord -ErrorAction SilentlyContinue
        Write-Host "  Restored Vulkan layer: $($v.Name)" -ForegroundColor Green
    }
    foreach ($u in $b.DisabledUwpStartup) {
        Set-ItemProperty -Path $u -Name 'State' -Value 2 -ErrorAction SilentlyContinue
        Write-Host "  Restored UWP startup task." -ForegroundColor Green
    }

    if ($b.PSObject.Properties['UsbPowerBackup'] -and $b.UsbPowerBackup.Count -gt 0) {
        $restoredUsb = 0
        Get-CimInstance -Namespace root\wmi -ClassName MSPower_DeviceEnable -ErrorAction SilentlyContinue | Where-Object {
            $b.UsbPowerBackup -contains $_.InstanceName
        } | ForEach-Object {
            try { Set-CimInstance -InputObject $_ -Property @{ Enable = $true } -ErrorAction Stop; $restoredUsb++ } catch {}
        }
        Write-Host ("  Restored USB hub/device power management ({0} device(s))." -f $restoredUsb) -ForegroundColor Green
    }

    if ($b.PSObject.Properties['OldDisableLastAccess'] -and $null -ne $b.OldDisableLastAccess) {
        fsutil behavior set disablelastaccess $b.OldDisableLastAccess | Out-Null
        Write-Host ("  Restored NTFS DisableLastAccess -> {0}." -f $b.OldDisableLastAccess) -ForegroundColor Green
    }

    Remove-Item $backupPath -Force -ErrorAction SilentlyContinue
} else {
    Write-Host "No backup-state.json found — restoring standard Windows defaults..." -ForegroundColor DarkYellow
    Set-ItemProperty -Path 'HKLM:\SOFTWARE\Microsoft\FTH' -Name 'Enabled' -Value 1 -Type DWord -ErrorAction SilentlyContinue
    Set-ItemProperty -Path 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Multimedia\SystemProfile' -Name 'SystemResponsiveness' -Value 20 -Type DWord -ErrorAction SilentlyContinue
    Set-ItemProperty -Path 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Multimedia\SystemProfile' -Name 'NetworkThrottlingIndex' -Value 10 -Type DWord -ErrorAction SilentlyContinue
    Set-ItemProperty -Path 'HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager\Power' -Name 'HiberbootEnabled' -Value 1 -Type DWord -ErrorAction SilentlyContinue
    Remove-ItemProperty -Path 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\DeliveryOptimization' -Name 'DODownloadMode' -ErrorAction SilentlyContinue
    if (Get-ScheduledTask -TaskName 'PCGamingOpt-OverlayGuard' -ErrorAction SilentlyContinue) {
        Unregister-ScheduledTask -TaskName 'PCGamingOpt-OverlayGuard' -Confirm:$false -ErrorAction SilentlyContinue
    }
}

Write-Host "`n[7/7] Restoring default IPv4 port ranges & AC power defaults..." -ForegroundColor Yellow
netsh int ipv4 set dynamicport tcp start=49152 num=16384 | Out-Null
netsh int ipv4 set dynamicport udp start=49152 num=16384 | Out-Null
powercfg /setacvalueindex SCHEME_CURRENT SUB_PCIEXPRESS ASPM 1 2>$null
powercfg /setacvalueindex SCHEME_CURRENT 2a737441-1930-4402-8d77-b2bebba308a3 48e6b7a6-50f5-4782-a5d4-53bb8f07e226 1 2>$null
powercfg /setacvalueindex SCHEME_CURRENT 2a737441-1930-4402-8d77-b2bebba308a3 d4e98f31-5ffe-4ce1-be31-1b38b384c009 1 2>$null
powercfg /setacvalueindex SCHEME_CURRENT 19cbb8fa-5279-450e-9fac-8a3d5fedd0c1 12bbebe6-58d6-4636-95bb-3217ef867c1a 1 2>$null
powercfg /setactive SCHEME_CURRENT 2>$null
Write-Host "  Restored defaults." -ForegroundColor Green

Write-Host "`nRevert complete! Reboot your PC to apply cleanly." -ForegroundColor Cyan
if (-not $NoPause) { Read-Host "Press Enter to close" }
