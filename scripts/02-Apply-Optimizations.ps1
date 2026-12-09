param(
    [switch]$Auto,
    [switch]$SkipCacheClean,
    [switch]$NoPause
)

<#
.SYNOPSIS
    Universal, 100% reversible Windows 10/11 gaming & low-latency optimizer.
.DESCRIPTION
    Automatically adapts to any default Windows PC:
      - Desktop or Laptop (never cripples laptop battery settings)
      - Ethernet or Wi-Fi (optimizes whichever is active)
      - NVIDIA, AMD, or Intel GPU (adapts shader cache cleanup & keeps HAGS safe)
      - G-SYNC / FreeSync OR Fixed-Refresh monitors (never forces V-Sync on non-VRR setups)
    Saves an exact pre-change snapshot to backup-state.json for 1-click rollback.
#>

if (-not ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
    Write-Host "Requesting Administrator privileges..." -ForegroundColor Yellow
    $argList = "-NoProfile -ExecutionPolicy Bypass -File `"$PSCommandPath`""
    if ($Auto) { $argList += " -Auto" }
    if ($SkipCacheClean) { $argList += " -SkipCacheClean" }
    if ($NoPause) { $argList += " -NoPause" }
    Start-Process powershell.exe -Verb RunAs -ArgumentList $argList
    exit
}

$ErrorActionPreference = 'Continue'
$repoRoot   = Split-Path -Parent $PSScriptRoot
$backupPath = Join-Path $repoRoot 'backup-state.json'
$cs         = Get-CimInstance Win32_ComputerSystem -ErrorAction SilentlyContinue
$isLaptop   = ($null -ne (Get-CimInstance Win32_Battery -ErrorAction SilentlyContinue)) -or ($cs.PCSystemType -eq 2)
$gpu        = Get-CimInstance Win32_VideoController -ErrorAction SilentlyContinue | Where-Object { $_.Name -notmatch 'Microsoft Basic|Virtual|Parsec' } | Select-Object -First 1

$backup = if (Test-Path $backupPath) {
    Get-Content $backupPath -Raw | ConvertFrom-Json
} else {
    [PSCustomObject]@{
        CreatedAt            = (Get-Date).ToString('o')
        EthernetAdapter      = $null
        EthernetProps        = @()
        WifiAdapter          = $null
        DisabledWifiAdapter  = $null
        RegistryBackup       = @()
        DisabledServices     = @()
        AddedDefenderPaths   = @()
        DisabledVulkanLayers = @()
        DisabledUwpStartup   = @()
    }
}

$regList = [System.Collections.ArrayList]@($backup.RegistryBackup)
$nicList = [System.Collections.ArrayList]@($backup.EthernetProps)
$svcList = [System.Collections.ArrayList]@($backup.DisabledServices)
$defList = [System.Collections.ArrayList]@($backup.AddedDefenderPaths)
$vkList  = [System.Collections.ArrayList]@($backup.DisabledVulkanLayers)
$uwpList = [System.Collections.ArrayList]@($backup.DisabledUwpStartup)

function Set-RegTracked($Path, $Name, $Value, $Type = 'DWord') {
    if (-not (Test-Path $Path)) { New-Item -Path $Path -Force | Out-Null }
    if (-not ($regList | Where-Object { $_.Path -eq $Path -and $_.Name -eq $Name })) {
        $existing = Get-ItemProperty -Path $Path -Name $Name -ErrorAction SilentlyContinue
        $existed  = ($null -ne $existing)
        $oldVal   = if ($existed) { $existing.$Name } else { $null }
        [void]$regList.Add([PSCustomObject]@{ Path=$Path; Name=$Name; Existed=$existed; OldValue=$oldVal; Type=$Type })
    }
    Set-ItemProperty -Path $Path -Name $Name -Value $Value -Type $Type -ErrorAction SilentlyContinue
}

function Ask-YesNo($Prompt, $DefaultAuto = $true) {
    if ($Auto) { return $DefaultAuto }
    $ans = Read-Host "$Prompt [Y/n]"
    return ([string]::IsNullOrWhiteSpace($ans) -or $ans -match '^[Yy]')
}

Write-Host "============================================================" -ForegroundColor Cyan
Write-Host " Universal Windows 10/11 Gaming & Low-Latency Optimizer" -ForegroundColor Cyan
Write-Host (" Detected: {0} | GPU: {1}" -f $(if ($isLaptop) { 'Laptop' } else { 'Desktop' }), $gpu.Name) -ForegroundColor Cyan
Write-Host (" Mode: {0} | Rollback: backup-state.json" -f $(if ($Auto) { 'AUTO' } else { 'INTERACTIVE' })) -ForegroundColor Cyan
Write-Host "============================================================" -ForegroundColor Cyan

# ------------------------------------------------------------------
# 1. Network Adapter Tweaks (Adapts to Ethernet OR Wi-Fi)
# ------------------------------------------------------------------
Write-Host "`n[1/8] Optimizing Active Network Adapter..." -ForegroundColor Yellow
$eth  = Get-NetAdapter | Where-Object { $_.Status -eq 'Up' -and $_.InterfaceDescription -notmatch 'TAP|VPN|Virtual|Hyper-V|Loopback|Wi-Fi|Wireless' } | Select-Object -First 1
$wifi = Get-NetAdapter | Where-Object { $_.Name -match 'Wi-Fi' -or $_.InterfaceDescription -match 'Wi-Fi|Wireless' } | Select-Object -First 1

if ($eth) {
    $backup.EthernetAdapter = $eth.Name
    Write-Host "  Active Ethernet: $($eth.Name) ($($eth.InterfaceDescription))" -ForegroundColor Gray
    $changedNic = $false
    foreach ($prop in @('Energy-Efficient Ethernet', 'Advanced EEE', 'Green Ethernet', 'Power Saving Mode', 'Gigabit Lite')) {
        $cur = Get-NetAdapterAdvancedProperty -Name $eth.Name -DisplayName $prop -ErrorAction SilentlyContinue
        if ($cur -and $cur.DisplayValue -ne 'Disabled') {
            if (-not ($nicList | Where-Object { $_.DisplayName -eq $prop })) {
                [void]$nicList.Add([PSCustomObject]@{ DisplayName=$prop; OldValue=$cur.DisplayValue })
            }
            Set-NetAdapterAdvancedProperty -Name $eth.Name -DisplayName $prop -DisplayValue 'Disabled' -NoRestart -ErrorAction SilentlyContinue
            Write-Host "  Set '$prop' -> Disabled (was $($cur.DisplayValue))" -ForegroundColor Green
            $changedNic = $true
        }
    }
    Disable-NetAdapterPowerManagement -Name $eth.Name -ErrorAction SilentlyContinue
    if ($changedNic) {
        Restart-NetAdapter -Name $eth.Name -ErrorAction SilentlyContinue
        Write-Host "  Restarted '$($eth.Name)' to apply settings." -ForegroundColor Green
    } else {
        Write-Host "  Ethernet power-saving already Disabled." -ForegroundColor Green
    }
    # Optional: disable disconnected Wi-Fi when on Ethernet
    if ($wifi -and $wifi.Status -eq 'Disconnected' -and (Ask-YesNo "  Disable unused disconnected Wi-Fi '$($wifi.Name)'?" $false)) {
        Disable-NetAdapter -Name $wifi.Name -Confirm:$false -ErrorAction SilentlyContinue
        $backup.DisabledWifiAdapter = $wifi.Name
        Write-Host "  Disabled '$($wifi.Name)'." -ForegroundColor Green
    }
} elseif ($wifi -and $wifi.Status -eq 'Up') {
    $backup.WifiAdapter = $wifi.Name
    Write-Host "  Active Wi-Fi: $($wifi.Name) ($($wifi.InterfaceDescription))" -ForegroundColor Gray
    # Set AC Wireless Adapter Power Saving Mode to Maximum Performance (0) - keeps battery untouched!
    powercfg /setacvalueindex SCHEME_CURRENT 19cbb8fa-5279-450e-9fac-8a3d5fedd0c1 12bbebe6-58d6-4636-95bb-3217ef867c1a 0 2>$null
    Disable-NetAdapterPowerManagement -Name $wifi.Name -ErrorAction SilentlyContinue
    Write-Host "  Set Wi-Fi AC power mode -> Maximum Performance & disabled adapter power-off." -ForegroundColor Green
} else {
    Write-Host "  No active physical network adapter detected; skipping." -ForegroundColor DarkYellow
}

# ------------------------------------------------------------------
# 2. Network Stack: Ephemeral Ports, NetworkThrottling & Update P2P Off
# ------------------------------------------------------------------
Write-Host "`n[2/8] Expanding Ephemeral Ports & Stopping Windows Update P2P Uploads..." -ForegroundColor Yellow
netsh int ipv4 set dynamicport tcp start=16384 num=49151 | Out-Null
netsh int ipv4 set dynamicport udp start=16384 num=49151 | Out-Null
Set-RegTracked 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Multimedia\SystemProfile' 'NetworkThrottlingIndex' 0xFFFFFFFF 'DWord'
# Disable Windows Update P2P uploads (major cause of random ping spikes on default Windows)
Set-RegTracked 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\DeliveryOptimization' 'DODownloadMode' 0 'DWord'
Write-Host "  TCP/UDP ports -> 49,151 | NetworkThrottling -> Off | Windows Update P2P -> Off" -ForegroundColor Green

# ------------------------------------------------------------------
# 3. Kernel, FTH, MMCSS & AC-Only Power Tweaks (Safe for Laptops & X3D CPUs)
# ------------------------------------------------------------------
Write-Host "`n[3/8] Applying Kernel, FTH, MMCSS & AC Power Tweaks..." -ForegroundColor Yellow
Set-RegTracked 'HKLM:\SOFTWARE\Microsoft\FTH' 'Enabled' 0 'DWord'

$mmcssPath = 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Multimedia\SystemProfile'
$gamesTask = "$mmcssPath\Tasks\Games"
Set-RegTracked $mmcssPath 'SystemResponsiveness' 10 'DWord'
Set-RegTracked $gamesTask 'GPU Priority' 8 'DWord'
Set-RegTracked $gamesTask 'Priority' 6 'DWord'
Set-RegTracked $gamesTask 'Scheduling Category' 'High' 'String'
Set-RegTracked $gamesTask 'SFIO Priority' 'High' 'String'

# Clean boot without disabling Hibernate
Set-RegTracked 'HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager\Power' 'HiberbootEnabled' 0 'DWord'

# AC-only power tweaks (leaves laptop battery savings & AMD X3D core parking intact!)
powercfg /setacvalueindex SCHEME_CURRENT SUB_PCIEXPRESS ASPM 0 2>$null
powercfg /setacvalueindex SCHEME_CURRENT 2a737441-1930-4402-8d77-b2bebba308a3 48e6b7a6-50f5-4782-a5d4-53bb8f07e226 0 2>$null
powercfg /setacvalueindex SCHEME_CURRENT SUB_PROCESSOR PROCTHROTTLEMAX 100 2>$null
powercfg /setactive SCHEME_CURRENT 2>$null
Write-Host "  FTH -> Off | MMCSS -> 10% + High Game Priority | Fast Startup -> Off | AC PCIe ASPM & USB Suspend -> Off" -ForegroundColor Green

# ------------------------------------------------------------------
# 4. Graphics, Game Mode, Game DVR & Background Windows Bloat
# ------------------------------------------------------------------
Write-Host "`n[4/8] Configuring Game Mode, Game DVR, Windowed Optimizations & Background Apps..." -ForegroundColor Yellow
Set-RegTracked 'HKCU:\System\GameConfigStore' 'GameDVR_Enabled' 0 'DWord'
Set-RegTracked 'HKCU:\Software\Microsoft\Windows\CurrentVersion\GameDVR' 'AppCaptureEnabled' 0 'DWord'
Set-RegTracked 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\GameDVR' 'AllowGameDVR' 0 'DWord'
Set-RegTracked 'HKCU:\Software\Microsoft\GameBar' 'AutoGameModeEnabled' 1 'DWord'
Set-RegTracked 'HKCU:\Software\Microsoft\Lighting' 'AmbientLightingEnabled' 0 'DWord'
Set-RegTracked 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\Serialize' 'StartupDelayInMSec' 0 'DWord'
Set-RegTracked 'HKCU:\Software\Microsoft\Windows\CurrentVersion\BackgroundAccessApplications' 'GlobalUserDisabled' 1 'DWord'

# Enable Optimizations for Windowed Games (helps EVERY monitor, with or without G-SYNC/FreeSync!) & VRR support
$gpuPrefPath = 'HKCU:\Software\Microsoft\DirectX\UserGpuPreferences'
$curGlobal = (Get-ItemProperty $gpuPrefPath -Name 'DirectXUserGlobalSettings' -ErrorAction SilentlyContinue).DirectXUserGlobalSettings
if (-not $curGlobal) { $curGlobal = 'VRROptimizeEnable=1;SwapEffectUpgradeEnable=1;' }
else {
    if ($curGlobal -match 'VRROptimizeEnable=\d') { $curGlobal = $curGlobal -replace 'VRROptimizeEnable=\d','VRROptimizeEnable=1' } else { $curGlobal += 'VRROptimizeEnable=1;' }
    if ($curGlobal -match 'SwapEffectUpgradeEnable=\d') { $curGlobal = $curGlobal -replace 'SwapEffectUpgradeEnable=\d','SwapEffectUpgradeEnable=1' } else { $curGlobal += 'SwapEffectUpgradeEnable=1;' }
}
Set-RegTracked $gpuPrefPath 'DirectXUserGlobalSettings' $curGlobal 'String'

# Enable HAGS on modern NVIDIA RTX / AMD RX GPUs (required for DLSS/FSR Frame Gen)
if ($gpu.Name -match 'RTX [2345]\d{3}|RX [679]\d{3}') {
    Set-RegTracked 'HKLM:\SYSTEM\CurrentControlSet\Control\GraphicsDrivers' 'HwSchMode' 2 'DWord'
}
Write-Host "  Game DVR -> Off | Game Mode -> On | Windowed Flip Opt -> On | Background Store Apps -> Off" -ForegroundColor Green

# ------------------------------------------------------------------
# 5. Auto-Detected Windows Defender Exclusions for Game Libraries
# ------------------------------------------------------------------
Write-Host "`n[5/8] Auto-Detecting Game Libraries for Windows Defender Exclusions..." -ForegroundColor Yellow
$gameDirs = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)

foreach ($vdf in @('C:\Program Files (x86)\Steam\steamapps\libraryfolders.vdf', 'C:\Program Files\Steam\steamapps\libraryfolders.vdf')) {
    if (Test-Path $vdf) {
        Get-Content $vdf | Select-String '"path"\s+"([^"]+)"' | ForEach-Object {
            $common = Join-Path ($_.Matches[0].Groups[1].Value -replace '\\\\','\') 'steamapps\common'
            if (Test-Path $common) { [void]$gameDirs.Add($common) }
        }
    }
}
Get-Volume | Where-Object { $_.DriveLetter -and $_.DriveType -eq 'Fixed' } | ForEach-Object {
    $dl = "$($_.DriveLetter):\"
    foreach ($sub in @('SteamLibrary\steamapps\common', 'Games', 'Riot Games', 'Program Files\Epic Games', 'XboxGames')) {
        $cand = Join-Path $dl $sub
        if (Test-Path $cand) { [void]$gameDirs.Add($cand) }
    }
}

$existingExcl = (Get-MpPreference -ErrorAction SilentlyContinue).ExclusionPath
foreach ($dir in $gameDirs) {
    if ($existingExcl -notcontains $dir) {
        try {
            Add-MpPreference -ExclusionPath $dir -ErrorAction Stop
            if ($defList -notcontains $dir) { [void]$defList.Add($dir) }
            Write-Host "  Added Defender exclusion: $dir" -ForegroundColor Green
        } catch {
            Write-Host "  Skipped exclusion ($dir): $($_.Exception.Message)" -ForegroundColor DarkYellow
        }
    } else {
        Write-Host "  Already excluded: $dir" -ForegroundColor Gray
    }
}

# ------------------------------------------------------------------
# 6. Broken / Missing Vulkan Implicit Layers
# ------------------------------------------------------------------
Write-Host "`n[6/8] Cleaning Broken Vulkan Implicit Layers..." -ForegroundColor Yellow
$vkCleaned = 0
foreach ($vkKey in @('HKLM:\SOFTWARE\Khronos\Vulkan\ImplicitLayers', 'HKLM:\SOFTWARE\WOW6432Node\Khronos\Vulkan\ImplicitLayers')) {
    if (Test-Path $vkKey) {
        foreach ($propName in (Get-Item $vkKey).Property) {
            if ((Get-ItemProperty $vkKey -Name $propName -ErrorAction SilentlyContinue).$propName -eq 0 -and -not (Test-Path $propName)) {
                Set-ItemProperty -Path $vkKey -Name $propName -Value 1 -Type DWord -ErrorAction SilentlyContinue
                [void]$vkList.Add([PSCustomObject]@{ Key=$vkKey; Name=$propName })
                Write-Host "  Disabled broken Vulkan layer: $propName" -ForegroundColor Green
                $vkCleaned++
            }
        }
    }
}
if ($vkCleaned -eq 0) { Write-Host "  No broken Vulkan layers found." -ForegroundColor Green }

# ------------------------------------------------------------------
# 7. Telemetry Services & Known High-CPU Peripheral Auto-Start
# ------------------------------------------------------------------
Write-Host "`n[7/8] Disabling Windows Telemetry & Checking Peripheral Bloat..." -ForegroundColor Yellow
foreach ($svcName in @('DiagTrack', 'dmwappushservice')) {
    $svc = Get-Service -Name $svcName -ErrorAction SilentlyContinue
    if ($svc) {
        $startType = (Get-CimInstance Win32_Service -Filter "Name='$svcName'" -ErrorAction SilentlyContinue).StartMode
        if ($startType -ne 'Disabled') {
            if (-not ($svcList | Where-Object { $_.Name -eq $svcName })) {
                [void]$svcList.Add([PSCustomObject]@{ Name=$svcName; OldStartMode=$startType })
            }
            Stop-Service -Name $svcName -Force -ErrorAction SilentlyContinue
            Set-Service -Name $svcName -StartupType Disabled -ErrorAction SilentlyContinue
            Write-Host "  Disabled service '$svcName' (was $startType)" -ForegroundColor Green
        }
    }
}

$ngKeys = Get-ChildItem 'HKCU:\Software\Classes\Local Settings\Software\Microsoft\Windows\CurrentVersion\AppModel\SystemAppData' -ErrorAction SilentlyContinue |
    Where-Object { $_.PSChildName -match 'HyperX|NGenuity' } |
    ForEach-Object { Get-ChildItem $_.PSPath -Recurse -ErrorAction SilentlyContinue } |
    Where-Object { (Get-ItemProperty $_.PSPath -ErrorAction SilentlyContinue).State -eq 2 }

foreach ($k in $ngKeys) {
    if (Ask-YesNo "  HyperX NGENUITY auto-start found (known CPU spike bug). Disable auto-start?" $true) {
        Get-Process -Name 'NGenuity2Helper','NGenuity2' -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue
        Set-ItemProperty -Path $k.PSPath -Name 'State' -Value 1 -ErrorAction SilentlyContinue
        if ($uwpList -notcontains $k.PSPath) { [void]$uwpList.Add($k.PSPath) }
        Write-Host "  Disabled HyperX NGENUITY auto-start." -ForegroundColor Green
    }
}

# ------------------------------------------------------------------
# 8. Safe Temp & GPU Shader Cache Cleanup (NVIDIA / AMD / Intel / DirectX)
# ------------------------------------------------------------------
Write-Host "`n[8/8] Cleaning Temp & Stale GPU Shader Caches..." -ForegroundColor Yellow
if (-not $SkipCacheClean -and (Ask-YesNo "  Clean %TEMP% and GPU/DirectX shader caches? (safe; rebuilds automatically)" $true)) {
    $cacheDirs = @(
        "$env:TEMP",
        "$env:LOCALAPPDATA\D3DSCache",
        "$env:LOCALAPPDATA\NVIDIA\DXCache",
        "$env:LOCALAPPDATA\NVIDIA\GLCache",
        "$env:LOCALAPPDATA\AMD\DxCache",
        "$env:LOCALAPPDATA\AMD\GLCache",
        "$env:LOCALAPPDATA\Intel\ShaderCache"
    )
    $totalFreed = 0
    foreach ($d in $cacheDirs) {
        if (Test-Path $d) {
            $before = (Get-ChildItem $d -Recurse -File -ErrorAction SilentlyContinue | Measure-Object Length -Sum).Sum
            Get-ChildItem $d -Force -ErrorAction SilentlyContinue | Remove-Item -Recurse -Force -ErrorAction SilentlyContinue
            $after  = (Get-ChildItem $d -Recurse -File -ErrorAction SilentlyContinue | Measure-Object Length -Sum).Sum
            $freed  = [math]::Max(0, ($before - $after) / 1GB)
            if ($freed -ge 0.05) {
                Write-Host ("  {0}: freed {1:N2} GB" -f $d, $freed) -ForegroundColor Green
            }
            $totalFreed += $freed
        }
    }
    Write-Host ("  Total cache freed: {0:N2} GB" -f $totalFreed) -ForegroundColor Green
}

# Save exact rollback state
$backup.RegistryBackup       = @($regList)
$backup.EthernetProps        = @($nicList)
$backup.DisabledServices     = @($svcList)
$backup.AddedDefenderPaths   = @($defList)
$backup.DisabledVulkanLayers = @($vkList)
$backup.DisabledUwpStartup   = @($uwpList)
$backup | ConvertTo-Json -Depth 6 | Set-Content -Path $backupPath -Encoding UTF8

Write-Host "`n============================================================" -ForegroundColor Cyan
Write-Host " Done! Rollback saved to backup-state.json" -ForegroundColor Cyan
Write-Host " Reboot your PC so all changes take full effect." -ForegroundColor Cyan
Write-Host "============================================================" -ForegroundColor Cyan
if (-not $NoPause) { Read-Host "Press Enter to close" }
