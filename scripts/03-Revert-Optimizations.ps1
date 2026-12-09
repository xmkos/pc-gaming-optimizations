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
    Write-Host "Loaded exact rollback snapshot from backup-state.json ($($b.CreatedAt))" -ForegroundColor Gray

    # 1. Restore Ethernet adapter properties
    if ($b.EthernetAdapter) {
        Write-Host "`n[1/7] Restoring Ethernet adapter '$($b.EthernetAdapter)'..." -ForegroundColor Yellow
        foreach ($p in $b.EthernetProps) {
            Set-NetAdapterAdvancedProperty -Name $b.EthernetAdapter -DisplayName $p.DisplayName -DisplayValue $p.OldValue -NoRestart -ErrorAction SilentlyContinue
            Write-Host "  Restored '$($p.DisplayName)' -> $($p.OldValue)" -ForegroundColor Green
        }
        Enable-NetAdapterPowerManagement -Name $b.EthernetAdapter -ErrorAction SilentlyContinue
        Restart-NetAdapter -Name $b.EthernetAdapter -ErrorAction SilentlyContinue
    }

    # 2. Re-enable Wi-Fi if script disabled it
    if ($b.DisabledWifiAdapter) {
        Write-Host "`n[2/7] Re-enabling Wi-Fi '$($b.DisabledWifiAdapter)'..." -ForegroundColor Yellow
        Enable-NetAdapter -Name $b.DisabledWifiAdapter -Confirm:$false -ErrorAction SilentlyContinue
        Write-Host "  Re-enabled '$($b.DisabledWifiAdapter)'." -ForegroundColor Green
    }

    # 3. Restore Registry values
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

    # 4. Restore Services
    Write-Host "`n[4/7] Restoring Services..." -ForegroundColor Yellow
    foreach ($s in $b.DisabledServices) {
        $mode = switch ($s.OldStartMode) {
            'Auto'   { 'Automatic' }
            'Manual' { 'Manual' }
            default  { 'Manual' }
        }
        Set-Service -Name $s.Name -StartupType $mode -ErrorAction SilentlyContinue
        Write-Host "  Restored service '$($s.Name)' -> $mode" -ForegroundColor Green
    }

    # 5. Remove Defender exclusions added by script
    Write-Host "`n[5/7] Removing script-added Defender exclusions..." -ForegroundColor Yellow
    foreach ($d in $b.AddedDefenderPaths) {
        Remove-MpPreference -ExclusionPath $d -ErrorAction SilentlyContinue
        Write-Host "  Removed exclusion: $d" -ForegroundColor Green
    }

    # 6. Re-enable Vulkan layers disabled by script
    Write-Host "`n[6/7] Restoring Vulkan Implicit Layers..." -ForegroundColor Yellow
    foreach ($v in $b.DisabledVulkanLayers) {
        Set-ItemProperty -Path $v.Key -Name $v.Name -Value 0 -Type DWord -ErrorAction SilentlyContinue
        Write-Host "  Restored Vulkan layer: $($v.Name)" -ForegroundColor Green
    }

    # 7. Restore UWP startup tasks
    foreach ($u in $b.DisabledUwpStartup) {
        Set-ItemProperty -Path $u -Name 'State' -Value 2 -ErrorAction SilentlyContinue
        Write-Host "  Restored UWP startup task." -ForegroundColor Green
    }

    Remove-Item $backupPath -Force -ErrorAction SilentlyContinue
} else {
    Write-Host "No backup-state.json found — restoring standard Windows defaults..." -ForegroundColor DarkYellow
    $eth = Get-NetAdapter | Where-Object { $_.Status -eq 'Up' -and $_.InterfaceDescription -notmatch 'TAP|VPN|Virtual|Hyper-V|Loopback|Wi-Fi|Wireless' } | Select-Object -First 1
    if ($eth) {
        foreach ($prop in @('Energy-Efficient Ethernet', 'Green Ethernet', 'Power Saving Mode', 'Gigabit Lite')) {
            if (Get-NetAdapterAdvancedProperty -Name $eth.Name -DisplayName $prop -ErrorAction SilentlyContinue) {
                Set-NetAdapterAdvancedProperty -Name $eth.Name -DisplayName $prop -DisplayValue 'Enabled' -NoRestart -ErrorAction SilentlyContinue
            }
        }
        Enable-NetAdapterPowerManagement -Name $eth.Name -ErrorAction SilentlyContinue
        Restart-NetAdapter -Name $eth.Name -ErrorAction SilentlyContinue
    }
    Set-ItemProperty -Path 'HKLM:\SOFTWARE\Microsoft\FTH' -Name 'Enabled' -Value 1 -Type DWord -ErrorAction SilentlyContinue
    Set-ItemProperty -Path 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Multimedia\SystemProfile' -Name 'SystemResponsiveness' -Value 20 -Type DWord -ErrorAction SilentlyContinue
    Set-ItemProperty -Path 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Multimedia\SystemProfile' -Name 'NetworkThrottlingIndex' -Value 10 -Type DWord -ErrorAction SilentlyContinue
    Set-ItemProperty -Path 'HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager\Power' -Name 'HiberbootEnabled' -Value 1 -Type DWord -ErrorAction SilentlyContinue
}

# Always restore default IPv4 dynamic port ranges & AC power plan defaults
Write-Host "`n[7/7] Restoring default IPv4 port ranges & AC power settings..." -ForegroundColor Yellow
netsh int ipv4 set dynamicport tcp start=49152 num=16384 | Out-Null
netsh int ipv4 set dynamicport udp start=49152 num=16384 | Out-Null
powercfg /setacvalueindex SCHEME_CURRENT SUB_PCIEXPRESS ASPM 1 2>$null
powercfg /setacvalueindex SCHEME_CURRENT 2a737441-1930-4402-8d77-b2bebba308a3 48e6b7a6-50f5-4782-a5d4-53bb8f07e226 1 2>$null
powercfg /setactive SCHEME_CURRENT 2>$null
Write-Host "  Restored TCP/UDP dynamic ports (49152-65535) and AC PCIe/USB power defaults." -ForegroundColor Green

Write-Host "`nRevert complete! Reboot your PC to apply cleanly." -ForegroundColor Cyan
if (-not $NoPause) { Read-Host "Press Enter to close" }
