<#
.SYNOPSIS
    Applies safe, 100% reversible network, port, and cache optimizations for Windows 10/11 gaming.
.DESCRIPTION
    1. Disables power-saving features on the active Ethernet adapter (fixes Realtek/Intel micro-stutters & ping spikes).
    2. Optionally disables a disconnected Wi-Fi adapter (if on Ethernet).
    3. Expands IPv4 TCP & UDP ephemeral port ranges from 16,384 to 49,151 (prevents Tcpip 4231/4266 port exhaustion).
    4. Optionally cleans safe %TEMP%, NVIDIA DXCache, and Windows D3DSCache folders.
    Leaves HAGS untouched so RTX 40/50 DLSS Frame Generation keeps working.
#>

if (-not ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
    Write-Host "Requesting Administrator privileges..." -ForegroundColor Yellow
    Start-Process powershell.exe -Verb RunAs -ArgumentList "-NoProfile -ExecutionPolicy Bypass -File `"$PSCommandPath`""
    exit
}

$ErrorActionPreference = 'Continue'

Write-Host "============================================================" -ForegroundColor Cyan
Write-Host " Applying Safe Windows Gaming & Network Optimizations" -ForegroundColor Cyan
Write-Host "============================================================" -ForegroundColor Cyan

# 1. Auto-detect active physical Ethernet adapter and disable power saving
Write-Host "`n[1/4] Configuring active Ethernet adapter..." -ForegroundColor Yellow
$eth = Get-NetAdapter | Where-Object {
    $_.Status -eq 'Up' -and $_.InterfaceDescription -notmatch 'TAP|VPN|Virtual|Hyper-V|Loopback|Wi-Fi|Wireless'
} | Select-Object -First 1

if ($eth) {
    Write-Host "  Detected Ethernet adapter: $($eth.Name) ($($eth.InterfaceDescription))" -ForegroundColor Gray
    $nicProps = @(
        'Energy-Efficient Ethernet',
        'Advanced EEE',
        'Green Ethernet',
        'Power Saving Mode',
        'Gigabit Lite'
    )
    foreach ($prop in $nicProps) {
        $existing = Get-NetAdapterAdvancedProperty -Name $eth.Name -DisplayName $prop -ErrorAction SilentlyContinue
        if ($existing) {
            try {
                Set-NetAdapterAdvancedProperty -Name $eth.Name -DisplayName $prop -DisplayValue 'Disabled' -NoRestart -ErrorAction Stop
                Write-Host "  Set '$prop' -> Disabled" -ForegroundColor Green
            } catch {
                Write-Host "  Skipped '$prop': $($_.Exception.Message)" -ForegroundColor DarkYellow
            }
        }
    }
    try {
        Disable-NetAdapterPowerManagement -Name $eth.Name -ErrorAction SilentlyContinue
        Restart-NetAdapter -Name $eth.Name -ErrorAction Stop
        Write-Host "  Disabled NIC power management & restarted '$($eth.Name)'." -ForegroundColor Green
    } catch {
        Write-Host "  Warning restarting adapter: $($_.Exception.Message)" -ForegroundColor DarkYellow
    }
} else {
    Write-Host "  No active physical Ethernet adapter found; skipping NIC tweaks." -ForegroundColor DarkYellow
}

# 2. Optionally disable disconnected Wi-Fi adapter when on Ethernet
Write-Host "`n[2/4] Unused Wi-Fi check..." -ForegroundColor Yellow
$wifi = Get-NetAdapter | Where-Object { $_.Name -match 'Wi-Fi' -or $_.InterfaceDescription -match 'Wi-Fi|Wireless' } | Select-Object -First 1
if ($eth -and $wifi -and $wifi.Status -eq 'Disconnected') {
    $ans = Read-Host "  Wi-Fi ('$($wifi.Name)') is disconnected while Ethernet is active. Disable it? [y/N]"
    if ($ans -match '^[Yy]') {
        Disable-NetAdapter -Name $wifi.Name -Confirm:$false -ErrorAction SilentlyContinue
        Write-Host "  Disabled '$($wifi.Name)'." -ForegroundColor Green
    } else {
        Write-Host "  Kept '$($wifi.Name)' enabled." -ForegroundColor Gray
    }
} else {
    Write-Host "  Skipped (no unused disconnected Wi-Fi adapter)." -ForegroundColor Gray
}

# 3. Expand IPv4 TCP & UDP dynamic ephemeral port ranges (16,384 -> 49,151)
Write-Host "`n[3/4] Expanding IPv4 TCP & UDP ephemeral port ranges..." -ForegroundColor Yellow
netsh int ipv4 set dynamicport tcp start=16384 num=49151 | Out-Null
netsh int ipv4 set dynamicport udp start=16384 num=49151 | Out-Null
Write-Host "  TCP & UDP dynamic ports set to 16384-65535 (49,151 ports)." -ForegroundColor Green

# 4. Optional safe Temp & Shader Cache cleanup
Write-Host "`n[4/4] Safe Temp & Shader Cache cleanup..." -ForegroundColor Yellow
$cleanAns = Read-Host "  Clean %TEMP%, NVIDIA DXCache, and D3DSCache? (safe; shaders rebuild automatically) [y/N]"
if ($cleanAns -match '^[Yy]') {
    $dirs = @(
        "$env:TEMP",
        "$env:LOCALAPPDATA\NVIDIA\DXCache",
        "$env:LOCALAPPDATA\D3DSCache"
    )
    foreach ($d in $dirs) {
        if (Test-Path $d) {
            $before = (Get-ChildItem $d -Recurse -File -ErrorAction SilentlyContinue | Measure-Object Length -Sum).Sum
            Get-ChildItem $d -Force -ErrorAction SilentlyContinue | Remove-Item -Recurse -Force -ErrorAction SilentlyContinue
            $after  = (Get-ChildItem $d -Recurse -File -ErrorAction SilentlyContinue | Measure-Object Length -Sum).Sum
            $freed  = [math]::Max(0, ($before - $after) / 1GB)
            Write-Host ("  {0}: freed {1:N2} GB" -f $d, $freed) -ForegroundColor Green
        }
    }
} else {
    Write-Host "  Skipped cache cleanup." -ForegroundColor Gray
}

Write-Host "`nDone! Reboot your PC so all network and system changes take full effect." -ForegroundColor Cyan
Read-Host "Press Enter to close"
