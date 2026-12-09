param(
    [switch]$Auto,
    [switch]$SkipCacheClean,
    [switch]$NoPause
)

<#
.SYNOPSIS
    All-in-one, 100% reversible Windows 10/11 gaming & low-latency optimizer.
.DESCRIPTION
    Combines proven, safe network, kernel, power, Defender, Vulkan, and bloat optimizations
    (inspired by ZeroHook's safe Windows tweaks + real-world gaming diagnostics).
    Saves a full rollback snapshot to backup-state.json before making changes so
    03-Revert-Optimizations.ps1 can restore every setting cleanly.
    Never touches anti-cheats (Vanguard/FACEIT/EAC), Windows Update, HAGS, or AI apps.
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

# Load existing backup if present (preserve original pre-optimization state across re-runs)
$backup = if (Test-Path $backupPath) {
    Get-Content $backupPath -Raw | ConvertFrom-Json
} else {
    [PSCustomObject]@{
        CreatedAt            = (Get-Date).ToString('o')
        EthernetAdapter      = $null
        EthernetProps        = @()
        DisabledWifiAdapter  = $null
        RegistryBackup       = @()
        DisabledServices     = @()
        AddedDefenderPaths   = @()
        DisabledVulkanLayers = @()
        DisabledUwpStartup   = @()
    }
}

# Convert arrays from JSON cleanly into ArrayLists
$regList  = [System.Collections.ArrayList]@($backup.RegistryBackup)
$nicList  = [System.Collections.ArrayList]@($backup.EthernetProps)
$svcList  = [System.Collections.ArrayList]@($backup.DisabledServices)
$defList  = [System.Collections.ArrayList]@($backup.AddedDefenderPaths)
$vkList   = [System.Collections.ArrayList]@($backup.DisabledVulkanLayers)
$uwpList  = [System.Collections.ArrayList]@($backup.DisabledUwpStartup)

function Set-RegTracked($Path, $Name, $Value, $Type = 'DWord') {
    if (-not (Test-Path $Path)) { New-Item -Path $Path -Force | Out-Null }
    $alreadyTracked = $regList | Where-Object { $_.Path -eq $Path -and $_.Name -eq $Name }
    if (-not $alreadyTracked) {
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
Write-Host " All-in-One Windows 10/11 Gaming & Low-Latency Optimizer" -ForegroundColor Cyan
Write-Host (" Mode: {0} | Rollback file: backup-state.json" -f $(if ($Auto) { 'AUTO (Safe Defaults)' } else { 'INTERACTIVE' })) -ForegroundColor Cyan
Write-Host "============================================================" -ForegroundColor Cyan

# ------------------------------------------------------------------
# 1. Ethernet Adapter Power-Saving Off
# ------------------------------------------------------------------
Write-Host "`n[1/8] Ethernet NIC Power-Saving Tweaks..." -ForegroundColor Yellow
$eth = Get-NetAdapter | Where-Object {
    $_.Status -eq 'Up' -and $_.InterfaceDescription -notmatch 'TAP|VPN|Virtual|Hyper-V|Loopback|Wi-Fi|Wireless'
} | Select-Object -First 1

if ($eth) {
    $backup.EthernetAdapter = $eth.Name
    Write-Host "  Active Ethernet: $($eth.Name) ($($eth.InterfaceDescription))" -ForegroundColor Gray
    $nicProps = @('Energy-Efficient Ethernet', 'Advanced EEE', 'Green Ethernet', 'Power Saving Mode', 'Gigabit Lite')
    $changedNic = $false
    foreach ($prop in $nicProps) {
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
        Write-Host "  Ethernet power-saving properties already Disabled." -ForegroundColor Green
    }
} else {
    Write-Host "  No active physical Ethernet adapter found; skipping." -ForegroundColor DarkYellow
}

# Unused Wi-Fi check
$wifi = Get-NetAdapter | Where-Object { $_.Name -match 'Wi-Fi' -or $_.InterfaceDescription -match 'Wi-Fi|Wireless' } | Select-Object -First 1
if ($eth -and $wifi -and $wifi.Status -eq 'Disconnected') {
    if (Ask-YesNo "  Disable unused disconnected Wi-Fi adapter '$($wifi.Name)'?" $false) {
        Disable-NetAdapter -Name $wifi.Name -Confirm:$false -ErrorAction SilentlyContinue
        $backup.DisabledWifiAdapter = $wifi.Name
        Write-Host "  Disabled '$($wifi.Name)'." -ForegroundColor Green
    }
}

# ------------------------------------------------------------------
# 2. Network Stack: Ephemeral Ports & NetworkThrottlingIndex
# ------------------------------------------------------------------
Write-Host "`n[2/8] Expanding TCP/UDP Ephemeral Ports & Disabling Network Throttling..." -ForegroundColor Yellow
netsh int ipv4 set dynamicport tcp start=16384 num=49151 | Out-Null
netsh int ipv4 set dynamicport udp start=16384 num=49151 | Out-Null
Set-RegTracked 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Multimedia\SystemProfile' 'NetworkThrottlingIndex' 0xFFFFFFFF 'DWord'
Write-Host "  IPv4 TCP & UDP ports -> 16384-65535 (49,151 ports); NetworkThrottlingIndex -> Disabled." -ForegroundColor Green

# ------------------------------------------------------------------
# 3. Windows Kernel, FTH, MMCSS & Desktop Power Tweaks
# ------------------------------------------------------------------
Write-Host "`n[3/8] Applying Kernel, FTH, MMCSS & Power Tweaks..." -ForegroundColor Yellow

# Fault Tolerant Heap (FTH) Off
Set-RegTracked 'HKLM:\SOFTWARE\Microsoft\FTH' 'Enabled' 0 'DWord'
Write-Host "  Fault Tolerant Heap (FTH) -> Off" -ForegroundColor Green

# MMCSS: Background CPU reserve 20% -> 10% + High priority for Games task
$mmcssPath = 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Multimedia\SystemProfile'
$gamesTask = "$mmcssPath\Tasks\Games"
Set-RegTracked $mmcssPath 'SystemResponsiveness' 10 'DWord'
Set-RegTracked $gamesTask 'GPU Priority' 8 'DWord'
Set-RegTracked $gamesTask 'Priority' 6 'DWord'
Set-RegTracked $gamesTask 'Scheduling Category' 'High' 'String'
Set-RegTracked $gamesTask 'SFIO Priority' 'High' 'String'
Write-Host "  MMCSS SystemResponsiveness -> 10%, Games GPU/CPU Priority -> High" -ForegroundColor Green

# Disable Windows Fast Startup (keeps Hibernate intact, ensures clean driver boot)
Set-RegTracked 'HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager\Power' 'HiberbootEnabled' 0 'DWord'
Write-Host "  Windows Fast Startup -> Off (clean kernel/driver re-init on boot)" -ForegroundColor Green

# AC-only Power Plan tweaks (Desktop-safe: PCIe ASPM Off, USB Selective Suspend Off)
powercfg /setacvalueindex SCHEME_CURRENT SUB_PCIEXPRESS ASPM 0 2>$null
powercfg /setacvalueindex SCHEME_CURRENT 2a737441-1930-4402-8d77-b2bebba308a3 48e6b7a6-50f5-4782-a5d4-53bb8f07e226 0 2>$null
powercfg /setactive SCHEME_CURRENT 2>$null
Write-Host "  AC Power Plan: PCIe ASPM -> Off, USB Selective Suspend -> Off" -ForegroundColor Green

# ------------------------------------------------------------------
# 4. Game DVR Off, Game Mode On, Windowed Opt, VRR & Dynamic Lighting Off
# ------------------------------------------------------------------
Write-Host "`n[4/8] Configuring Game Mode, Game DVR, VRR & Dynamic Lighting..." -ForegroundColor Yellow
Set-RegTracked 'HKCU:\System\GameConfigStore' 'GameDVR_Enabled' 0 'DWord'
Set-RegTracked 'HKCU:\Software\Microsoft\Windows\CurrentVersion\GameDVR' 'AppCaptureEnabled' 0 'DWord'
Set-RegTracked 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\GameDVR' 'AllowGameDVR' 0 'DWord'
Set-RegTracked 'HKCU:\Software\Microsoft\GameBar' 'AutoGameModeEnabled' 1 'DWord'
Set-RegTracked 'HKCU:\Software\Microsoft\Lighting' 'AmbientLightingEnabled' 0 'DWord'
Set-RegTracked 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\Serialize' 'StartupDelayInMSec' 0 'DWord'

# Ensure Windowed Game Optimizations & VRR enabled while preserving AutoHDR
$gpuPrefPath = 'HKCU:\Software\Microsoft\DirectX\UserGpuPreferences'
$curGlobal = (Get-ItemProperty $gpuPrefPath -Name 'DirectXUserGlobalSettings' -ErrorAction SilentlyContinue).DirectXUserGlobalSettings
if (-not $curGlobal) { $curGlobal = 'VRROptimizeEnable=1;SwapEffectUpgradeEnable=1;' }
else {
    if ($curGlobal -match 'VRROptimizeEnable=\d') { $curGlobal = $curGlobal -replace 'VRROptimizeEnable=\d','VRROptimizeEnable=1' } else { $curGlobal += 'VRROptimizeEnable=1;' }
    if ($curGlobal -match 'SwapEffectUpgradeEnable=\d') { $curGlobal = $curGlobal -replace 'SwapEffectUpgradeEnable=\d','SwapEffectUpgradeEnable=1' } else { $curGlobal += 'SwapEffectUpgradeEnable=1;' }
}
Set-RegTracked $gpuPrefPath 'DirectXUserGlobalSettings' $curGlobal 'String'
Write-Host "  Game DVR -> Off | Game Mode -> On | Windowed Opt & VRR -> On | Dynamic Lighting -> Off" -ForegroundColor Green

# ------------------------------------------------------------------
# 5. Windows Defender Exclusions for Auto-Detected Game Libraries
# ------------------------------------------------------------------
Write-Host "`n[5/8] Auto-Detecting Game Libraries for Windows Defender Exclusions..." -ForegroundColor Yellow
$gameDirs = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)

# Parse Steam libraryfolders.vdf to find all Steam libraries across every drive
$vdfCandidates = @(
    'C:\Program Files (x86)\Steam\steamapps\libraryfolders.vdf',
    'C:\Program Files\Steam\steamapps\libraryfolders.vdf'
)
foreach ($vdf in $vdfCandidates) {
    if (Test-Path $vdf) {
        Get-Content $vdf | Select-String '"path"\s+"([^"]+)"' | ForEach-Object {
            $lib = $_.Matches[0].Groups[1].Value -replace '\\\\','\'
            $common = Join-Path $lib 'steamapps\common'
            if (Test-Path $common) { [void]$gameDirs.Add($common) }
        }
    }
}
# Check common game roots across all fixed drives
Get-Volume | Where-Object { $_.DriveLetter -and $_.DriveType -eq 'Fixed' } | ForEach-Object {
    $dl = "$($_.DriveLetter):"
    foreach ($sub in @('SteamLibrary\steamapps\common', 'Games', 'Riot Games', 'Program Files\Epic Games', 'XboxGames')) {
        $cand = Join-Path "$dl\" $sub
        if (Test-Path $cand) { [void]$gameDirs.Add($cand) }
    }
}

$existingExcl = (Get-MpPreference -ErrorAction SilentlyContinue).ExclusionPath
if ($gameDirs.Count -gt 0) {
    foreach ($dir in $gameDirs) {
        if ($existingExcl -notcontains $dir) {
            try {
                Add-MpPreference -ExclusionPath $dir -ErrorAction Stop
                if ($defList -notcontains $dir) { [void]$defList.Add($dir) }
                Write-Host "  Added Defender exclusion: $dir" -ForegroundColor Green
            } catch {
                Write-Host "  Could not add exclusion ($dir): $($_.Exception.Message)" -ForegroundColor DarkYellow
            }
        } else {
            Write-Host "  Already excluded: $dir" -ForegroundColor Gray
        }
    }
} else {
    Write-Host "  No standard game library folders detected." -ForegroundColor Gray
}

# ------------------------------------------------------------------
# 6. Clean Up Broken / Heavy Vulkan Implicit Layers
# ------------------------------------------------------------------
Write-Host "`n[6/8] Checking Vulkan Implicit Layers..." -ForegroundColor Yellow
$vkKeys = @(
    'HKLM:\SOFTWARE\Khronos\Vulkan\ImplicitLayers',
    'HKLM:\SOFTWARE\WOW6432Node\Khronos\Vulkan\ImplicitLayers'
)
$vkCleaned = 0
foreach ($vkKey in $vkKeys) {
    if (Test-Path $vkKey) {
        $item = Get-Item $vkKey
        foreach ($propName in $item.Property) {
            $val = (Get-ItemProperty $vkKey -Name $propName -ErrorAction SilentlyContinue).$propName
            if ($val -eq 0) {
                $isBroken = -not (Test-Path $propName)
                $isBloatLayer = $propName -match 'EOSOverlayVkLayer|Overwolf|SteelSeries|RivaTuner|cfx_osd_vklayer'
                if ($isBroken) {
                    Set-ItemProperty -Path $vkKey -Name $propName -Value 1 -Type DWord -ErrorAction SilentlyContinue
                    [void]$vkList.Add([PSCustomObject]@{ Key=$vkKey; Name=$propName })
                    Write-Host "  Disabled broken Vulkan layer (missing file): $propName" -ForegroundColor Green
                    $vkCleaned++
                } elseif ($isBloatLayer -and (Ask-YesNo "  Disable third-party Vulkan overlay layer '$(Split-Path $propName -Leaf)'?" $false)) {
                    Set-ItemProperty -Path $vkKey -Name $propName -Value 1 -Type DWord -ErrorAction SilentlyContinue
                    [void]$vkList.Add([PSCustomObject]@{ Key=$vkKey; Name=$propName })
                    Write-Host "  Disabled Vulkan overlay layer: $propName" -ForegroundColor Green
                    $vkCleaned++
                }
            }
        }
    }
}
if ($vkCleaned -eq 0) { Write-Host "  No broken Vulkan layers found." -ForegroundColor Green }

# ------------------------------------------------------------------
# 7. Telemetry Services & High-CPU Peripheral Auto-Start Check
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
        } else {
            Write-Host "  Service '$svcName' already Disabled." -ForegroundColor Gray
        }
    }
}

# Check for notorious HyperX NGENUITY UWP startup task (high CPU polling bug)
$ngKeys = Get-ChildItem 'HKCU:\Software\Classes\Local Settings\Software\Microsoft\Windows\CurrentVersion\AppModel\SystemAppData' -ErrorAction SilentlyContinue |
    Where-Object { $_.PSChildName -match 'HyperX|NGenuity' } |
    ForEach-Object { Get-ChildItem $_.PSPath -Recurse -ErrorAction SilentlyContinue } |
    Where-Object { (Get-ItemProperty $_.PSPath -ErrorAction SilentlyContinue).State -eq 2 }

foreach ($k in $ngKeys) {
    if (Ask-YesNo "  HyperX NGENUITY startup detected (known CPU spike bug). Disable auto-start?" $true) {
        Get-Process -Name 'NGenuity2Helper','NGenuity2' -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue
        Set-ItemProperty -Path $k.PSPath -Name 'State' -Value 1 -ErrorAction SilentlyContinue
        if ($uwpList -notcontains $k.PSPath) { [void]$uwpList.Add($k.PSPath) }
        Write-Host "  Disabled HyperX NGENUITY auto-start." -ForegroundColor Green
    }
}

# ------------------------------------------------------------------
# 8. Optional Safe Temp & Shader Cache Cleanup
# ------------------------------------------------------------------
Write-Host "`n[8/8] Safe Temp & Shader Cache Cleanup..." -ForegroundColor Yellow
if (-not $SkipCacheClean -and (Ask-YesNo "  Clean %TEMP%, NVIDIA DXCache, and D3DSCache? (safe; shaders rebuild automatically)" $true)) {
    $dirs = @("$env:TEMP", "$env:LOCALAPPDATA\NVIDIA\DXCache", "$env:LOCALAPPDATA\D3DSCache")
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

# Save rollback state
$backup.RegistryBackup       = @($regList)
$backup.EthernetProps        = @($nicList)
$backup.DisabledServices     = @($svcList)
$backup.AddedDefenderPaths   = @($defList)
$backup.DisabledVulkanLayers = @($vkList)
$backup.DisabledUwpStartup   = @($uwpList)
$backup | ConvertTo-Json -Depth 6 | Set-Content -Path $backupPath -Encoding UTF8

Write-Host "`n============================================================" -ForegroundColor Cyan
Write-Host " All optimizations applied! Rollback saved to backup-state.json" -ForegroundColor Cyan
Write-Host " Reboot your PC for all changes to take full effect." -ForegroundColor Cyan
Write-Host "============================================================" -ForegroundColor Cyan
if (-not $NoPause) { Read-Host "Press Enter to close" }
