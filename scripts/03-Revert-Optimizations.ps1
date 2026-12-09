<#
.SYNOPSIS
    Reverts changes made by 02-Apply-Optimizations.ps1 back to Windows defaults.
#>

if (-not ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
    Write-Host "Requesting Administrator privileges..." -ForegroundColor Yellow
    Start-Process powershell.exe -Verb RunAs -ArgumentList "-NoProfile -ExecutionPolicy Bypass -File `"$PSCommandPath`""
    exit
}

$ErrorActionPreference = 'Continue'

Write-Host "============================================================" -ForegroundColor Cyan
Write-Host " Reverting Optimizations to Windows Defaults" -ForegroundColor Cyan
Write-Host "============================================================" -ForegroundColor Cyan

# 1. Restore Ethernet adapter power-saving properties to Enabled
Write-Host "`n[1/3] Restoring Ethernet adapter defaults..." -ForegroundColor Yellow
$eth = Get-NetAdapter | Where-Object {
    $_.Status -eq 'Up' -and $_.InterfaceDescription -notmatch 'TAP|VPN|Virtual|Hyper-V|Loopback|Wi-Fi|Wireless'
} | Select-Object -First 1

if ($eth) {
    foreach ($prop in @('Energy-Efficient Ethernet', 'Green Ethernet', 'Power Saving Mode', 'Gigabit Lite')) {
        $existing = Get-NetAdapterAdvancedProperty -Name $eth.Name -DisplayName $prop -ErrorAction SilentlyContinue
        if ($existing) {
            Set-NetAdapterAdvancedProperty -Name $eth.Name -DisplayName $prop -DisplayValue 'Enabled' -NoRestart -ErrorAction SilentlyContinue
            Write-Host "  Restored '$prop' -> Enabled" -ForegroundColor Green
        }
    }
    Enable-NetAdapterPowerManagement -Name $eth.Name -ErrorAction SilentlyContinue
    Restart-NetAdapter -Name $eth.Name -ErrorAction SilentlyContinue
}

# 2. Re-enable Wi-Fi if disabled
Write-Host "`n[2/3] Checking Wi-Fi adapter..." -ForegroundColor Yellow
$wifi = Get-NetAdapter | Where-Object { $_.Name -match 'Wi-Fi' -or $_.InterfaceDescription -match 'Wi-Fi|Wireless' } | Select-Object -First 1
if ($wifi -and $wifi.Status -eq 'Disabled') {
    Enable-NetAdapter -Name $wifi.Name -Confirm:$false -ErrorAction SilentlyContinue
    Write-Host "  Re-enabled '$($wifi.Name)'." -ForegroundColor Green
}

# 3. Restore default Windows IPv4 dynamic port range (49152-65535, 16,384 ports)
Write-Host "`n[3/3] Restoring default IPv4 dynamic port ranges..." -ForegroundColor Yellow
netsh int ipv4 set dynamicport tcp start=49152 num=16384 | Out-Null
netsh int ipv4 set dynamicport udp start=49152 num=16384 | Out-Null
Write-Host "  Restored TCP & UDP dynamic ports to 49152-65535 (16,384 ports)." -ForegroundColor Green

Write-Host "`nRevert complete! Reboot to apply cleanly." -ForegroundColor Cyan
Read-Host "Press Enter to close"
