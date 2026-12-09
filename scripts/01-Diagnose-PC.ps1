<#
.SYNOPSIS
    Read-only Windows 10/11 gaming & performance health check.
.DESCRIPTION
    Checks SSD free space, top CPU-consuming processes, recent GPU/NIC/TCP/Disk Event Log errors,
    Ethernet power-saving settings, ephemeral port ranges, Windows Graphics settings, and ping jitter.
    Makes ZERO changes to your system.
#>

param([switch]$NoPause)

$ErrorActionPreference = 'SilentlyContinue'

function Write-Section($Title) {
    Write-Host "`n============================================================" -ForegroundColor Cyan
    Write-Host " $Title" -ForegroundColor Cyan
    Write-Host "============================================================" -ForegroundColor Cyan
}

function Write-Status($Level, $Text) {
    $color = switch ($Level) {
        'OK'   { 'Green' }
        'WARN' { 'Yellow' }
        'FAIL' { 'Red' }
        default { 'White' }
    }
    Write-Host ("[{0,-4}] {1}" -f $Level, $Text) -ForegroundColor $color
}

# 1. System & Hardware Overview
Write-Section "1. SYSTEM & HARDWARE"
$os  = Get-CimInstance Win32_OperatingSystem
$cpu = Get-CimInstance Win32_Processor | Select-Object -First 1
$gpu = Get-CimInstance Win32_VideoController | Where-Object { $_.Name -notmatch 'Microsoft Basic|Virtual|Parsec' } | Select-Object -First 1
$uptimeHrs = ((Get-Date) - $os.LastBootUpTime).TotalHours

Write-Host ("OS     : {0} (Build {1}) | Uptime: {2:N1} hrs" -f $os.Caption, $os.BuildNumber, $uptimeHrs)
Write-Host ("CPU    : {0} ({1}C/{2}T)" -f $cpu.Name.Trim(), $cpu.NumberOfCores, $cpu.NumberOfLogicalProcessors)
Write-Host ("GPU    : {0} | Driver {1} ({2})" -f $gpu.Name, $gpu.DriverVersion, $gpu.DriverDate.ToString('yyyy-MM-dd'))
Write-Host ("RAM    : {0:N1} GB Free / {1:N1} GB Total" -f ($os.FreePhysicalMemory/1MB), ($os.TotalVisibleMemorySize/1MB))
$plan = (powercfg /getactivescheme) -replace 'Power Scheme GUID:\s*',''
Write-Host ("Power  : $plan")

# 2. Disk Free Space (NVMe SLC Cache Check)
Write-Section "2. DISK FREE SPACE (Target: >= 15% free on SSDs)"
Get-Volume | Where-Object { $_.DriveLetter -and $_.DriveType -eq 'Fixed' -and $_.Size -gt 0 } | Sort-Object DriveLetter | ForEach-Object {
    $freeGB  = [math]::Round($_.SizeRemaining / 1GB, 1)
    $sizeGB  = [math]::Round($_.Size / 1GB, 1)
    $freePct = [math]::Round(($_.SizeRemaining / $_.Size) * 100, 1)
    $lvl = if ($freePct -lt 10) { 'FAIL' } elseif ($freePct -lt 15) { 'WARN' } else { 'OK' }
    Write-Status $lvl ("Drive {0}: {1,6:N1} GB free / {2,6:N1} GB ({3:N1}% free)" -f $_.DriveLetter, $freeGB, $sizeGB, $freePct)
}

# 3. Top CPU Consumers & Known Peripheral Bloat
Write-Section "3. TOP CPU PROCESSES (Cumulative since boot)"
$knownBloat = 'NGenuity|ArmouryCrate|iCUE|LGHUB|RazerCentral|GameManagerService|Wallpaper'
Get-Process | Sort-Object CPU -Descending | Select-Object -First 10 | ForEach-Object {
    $cpuS = [math]::Round($_.CPU, 1)
    $ramM = [math]::Round($_.WorkingSet64 / 1MB, 0)
    $flag = if ($_.Name -match $knownBloat -and $cpuS -gt 300) { '  <-- High CPU peripheral/overlay app!' } else { '' }
    Write-Host ("  {0,-28} CPU: {1,8:N1}s | RAM: {2,5} MB{3}" -f $_.Name, $cpuS, $ramM, $flag) -ForegroundColor $(if ($flag) { 'Yellow' } else { 'Gray' })
}

# 4. Network Adapter Power Saving & Port Ranges
Write-Section "4. NETWORK ADAPTERS, POWER SAVING & EPHEMERAL PORTS"
$eth = Get-NetAdapter | Where-Object { $_.Status -eq 'Up' -and $_.InterfaceDescription -notmatch 'TAP|VPN|Virtual|Hyper-V|Loopback|Wi-Fi|Wireless' } | Select-Object -First 1
if ($eth) {
    Write-Status 'OK' ("Active Ethernet: {0} ({1}) @ {2}" -f $eth.Name, $eth.InterfaceDescription, $eth.LinkSpeed)
    $checkProps = @('Energy-Efficient Ethernet', 'Green Ethernet', 'Power Saving Mode', 'Gigabit Lite', 'Advanced EEE')
    $badProps = Get-NetAdapterAdvancedProperty -Name $eth.Name | Where-Object { $_.DisplayName -in $checkProps -and $_.DisplayValue -ne 'Disabled' }
    if ($badProps) {
        foreach ($p in $badProps) {
            Write-Status 'WARN' ("NIC power-saving enabled: '{0}' = {1} (can cause ping spikes)" -f $p.DisplayName, $p.DisplayValue)
        }
    } else {
        Write-Status 'OK' "All checked Ethernet power-saving features are Disabled."
    }
} else {
    Write-Status 'WARN' "No active physical Ethernet adapter detected."
}

$wifi = Get-NetAdapter | Where-Object { $_.Name -match 'Wi-Fi' -or $_.InterfaceDescription -match 'Wi-Fi|Wireless' } | Select-Object -First 1
if ($wifi) {
    if ($eth -and $wifi.Status -eq 'Disconnected') {
        Write-Status 'WARN' ("Unused Wi-Fi adapter '{0}' is enabled but disconnected (consider disabling if using Ethernet)." -f $wifi.Name)
    } else {
        Write-Status 'OK' ("Wi-Fi adapter '{0}': {1}" -f $wifi.Name, $wifi.Status)
    }
}

$tcpPorts = (netsh int ipv4 show dynamicport tcp | Select-String 'Number of Ports').ToString().Split(':')[-1].Trim()
$udpPorts = (netsh int ipv4 show dynamicport udp | Select-String 'Number of Ports').ToString().Split(':')[-1].Trim()
$portLvl = if ([int]$tcpPorts -ge 30000 -and [int]$udpPorts -ge 30000) { 'OK' } else { 'WARN' }
Write-Status $portLvl ("IPv4 Dynamic Port Range: TCP={0} ports, UDP={1} ports (default=16384, recommended=49151)" -f $tcpPorts, $udpPorts)

# 5. Windows Graphics Settings
Write-Section "5. WINDOWS GRAPHICS & LOW-LATENCY SETTINGS"
$hags = (Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Control\GraphicsDrivers').HwSchMode
$vrr  = (Get-ItemProperty 'HKCU:\Software\Microsoft\DirectX\UserGpuPreferences').DirectXUserGlobalSettings
Write-Status $(if ($hags -eq 2) { 'OK' } else { 'WARN' }) ("HAGS (HwSchMode): {0} (2=On [required for RTX 40/50 Frame Gen], 1=Off)" -f $hags)
Write-Status $(if ($vrr -match 'SwapEffectUpgradeEnable=1') { 'OK' } else { 'WARN' }) ("Windowed Game Optimizations & VRR: {0}" -f $vrr)

# 6. Recent Event Log Red Flags (Last 7 Days)
Write-Section "6. RECENT EVENT LOG RED FLAGS (Last 7 Days)"
$since = (Get-Date).AddDays(-7)
$events = Get-WinEvent -FilterHashtable @{LogName='System'; StartTime=$since; Level=1,2,3}
$checks = @(
    @{ Name='GPU Driver Resets (nvlddmkm / amdwddmg)'; Match='nvlddmkm|amdwddmg|Display'; Ids=@(14,153,4101) },
    @{ Name='NIC Hardware I/O Errors (rt25cx21 / e2f)'; Match='rt25cx21|rt640|e2f|e1d|NDIS'; Ids=@(2,27,10400) },
    @{ Name='TCP/UDP Port Exhaustion (Tcpip 4231/4266)'; Match='^Tcpip$'; Ids=@(4231,4266) },
    @{ Name='Disk / Shadow Copy Errors (Volsnap/disk/stornvme)'; Match='Volsnap|disk|stornvme|Ntfs'; Ids=@(7,11,36,51,129,153) }
)
foreach ($c in $checks) {
    $hits = $events | Where-Object { $_.ProviderName -match $c.Match -and $_.Id -in $c.Ids }
    if ($hits) {
        Write-Status 'FAIL' ("{0}: {1} event(s) (latest: {2})" -f $c.Name, $hits.Count, ($hits | Select-Object -First 1).TimeCreated)
    } else {
        Write-Status 'OK' ("{0}: 0 events" -f $c.Name)
    }
}

# 7. Quick Ping Stability Test
Write-Section "7. PING STABILITY TEST (10 packets to 1.1.1.1)"
$pingOut = ping -n 10 1.1.1.1 | Select-String -Pattern 'Lost|Minimum'
$pingOut | ForEach-Object { Write-Host ("  " + $_.Line.Trim()) }

Write-Host "`nDiagnostics complete." -ForegroundColor Cyan
if (-not $NoPause) { Read-Host "Press Enter to close" }
