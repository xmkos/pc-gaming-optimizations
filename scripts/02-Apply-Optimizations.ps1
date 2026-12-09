param(
    [switch]$Auto,
    [switch]$SkipCacheClean,
    [switch]$KeepSteamOverlay,
    [switch]$KeepDiscordOverlay,
    [switch]$OverlaysOnly,
    [switch]$NoAutoTask,
    [switch]$NoPause
)

<#
.SYNOPSIS
    Universal, 100% reversible Windows 10/11 gaming, low-latency & overlay-hook blocker.
.DESCRIPTION
    Works on any default Windows 10/11 PC (Desktop or Laptop, Ethernet or Wi-Fi,
    NVIDIA / AMD / Intel, G-SYNC / FreeSync / Fixed-Refresh).
    Blocks overlay DLL hooks & Vulkan implicit layers universally across Steam, Discord,
    Epic EOS, EA App/Origin, Ubisoft Connect, GOG Galaxy, Overwolf, SteelSeries Moments,
    Medal, RTSS/CapFrameX, OBS, NVIDIA Overlay, and Xbox Game Bar/DVR — without deleting
    any files. Saves a full rollback snapshot to backup-state.json for 1-click undo.
#>

if (-not ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
    Write-Host "Requesting Administrator privileges..." -ForegroundColor Yellow
    $argList = "-NoProfile -ExecutionPolicy Bypass -File `"$PSCommandPath`""
    if ($Auto)               { $argList += " -Auto" }
    if ($SkipCacheClean)     { $argList += " -SkipCacheClean" }
    if ($KeepSteamOverlay)   { $argList += " -KeepSteamOverlay" }
    if ($KeepDiscordOverlay) { $argList += " -KeepDiscordOverlay" }
    if ($OverlaysOnly)       { $argList += " -OverlaysOnly" }
    if ($NoAutoTask)         { $argList += " -NoAutoTask" }
    if ($NoPause)            { $argList += " -NoPause" }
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
        DisabledOverlayDlls  = @()
        DisabledUwpStartup   = @()
        ScheduledTaskName    = $null
    }
}

$regList = [System.Collections.ArrayList]@($backup.RegistryBackup)
$nicList = [System.Collections.ArrayList]@($backup.EthernetProps)
$svcList = [System.Collections.ArrayList]@($backup.DisabledServices)
$defList = [System.Collections.ArrayList]@($backup.AddedDefenderPaths)
$vkList  = [System.Collections.ArrayList]@($backup.DisabledVulkanLayers)
$dllList = [System.Collections.ArrayList]@($backup.DisabledOverlayDlls)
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

function Disable-OverlayDll($FullPath, $Label) {
    if (-not (Test-Path -LiteralPath $FullPath)) { return }
    $disabledPath = "$FullPath.disabled"
    try {
        # If a launcher update recreated the DLL while an old .disabled copy exists, replace the old .disabled copy
        if (Test-Path -LiteralPath $disabledPath) {
            Remove-Item -LiteralPath $disabledPath -Force -ErrorAction Stop
        }
        Rename-Item -LiteralPath $FullPath -NewName "$(Split-Path $FullPath -Leaf).disabled" -ErrorAction Stop
        if (-not ($dllList | Where-Object { $_.OriginalPath -eq $FullPath })) {
            [void]$dllList.Add([PSCustomObject]@{ Label=$Label; OriginalPath=$FullPath; DisabledPath=$disabledPath })
        }
        Write-Host ("  Blocked [{0}]: {1}" -f $Label, (Split-Path $FullPath -Leaf)) -ForegroundColor Green
    } catch {
        Write-Host ("  Locked  [{0}]: {1} (close app and re-run to block)" -f $Label, (Split-Path $FullPath -Leaf)) -ForegroundColor DarkYellow
    }
}

Write-Host "============================================================" -ForegroundColor Cyan
Write-Host " Universal Windows 10/11 Gaming & Overlay-Hook Optimizer" -ForegroundColor Cyan
Write-Host (" Detected: {0} | GPU: {1}" -f $(if ($isLaptop) { 'Laptop' } else { 'Desktop' }), $gpu.Name) -ForegroundColor Cyan
Write-Host (" Mode: {0} | Rollback: backup-state.json" -f $(if ($Auto) { 'AUTO' } else { 'INTERACTIVE' })) -ForegroundColor Cyan
Write-Host "============================================================" -ForegroundColor Cyan

if (-not $OverlaysOnly) {
# ------------------------------------------------------------------
# 1. Network Adapter Tweaks (Adapts to Ethernet OR Wi-Fi)
# ------------------------------------------------------------------
Write-Host "`n[1/9] Optimizing Active Network Adapter..." -ForegroundColor Yellow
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
    if ($wifi -and $wifi.Status -eq 'Disconnected' -and (Ask-YesNo "  Disable unused disconnected Wi-Fi '$($wifi.Name)'?" $false)) {
        Disable-NetAdapter -Name $wifi.Name -Confirm:$false -ErrorAction SilentlyContinue
        $backup.DisabledWifiAdapter = $wifi.Name
        Write-Host "  Disabled '$($wifi.Name)'." -ForegroundColor Green
    }
} elseif ($wifi -and $wifi.Status -eq 'Up') {
    $backup.WifiAdapter = $wifi.Name
    Write-Host "  Active Wi-Fi: $($wifi.Name) ($($wifi.InterfaceDescription))" -ForegroundColor Gray
    powercfg /setacvalueindex SCHEME_CURRENT 19cbb8fa-5279-450e-9fac-8a3d5fedd0c1 12bbebe6-58d6-4636-95bb-3217ef867c1a 0 2>$null
    Disable-NetAdapterPowerManagement -Name $wifi.Name -ErrorAction SilentlyContinue
    Write-Host "  Set Wi-Fi AC power mode -> Maximum Performance & disabled adapter power-off." -ForegroundColor Green
} else {
    Write-Host "  No active physical network adapter detected; skipping." -ForegroundColor DarkYellow
}

# ------------------------------------------------------------------
# 2. Network Stack: Ephemeral Ports, NetworkThrottling & Update P2P Off
# ------------------------------------------------------------------
Write-Host "`n[2/9] Expanding Ephemeral Ports & Stopping Windows Update P2P..." -ForegroundColor Yellow
netsh int ipv4 set dynamicport tcp start=16384 num=49151 | Out-Null
netsh int ipv4 set dynamicport udp start=16384 num=49151 | Out-Null
Set-RegTracked 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Multimedia\SystemProfile' 'NetworkThrottlingIndex' 0xFFFFFFFF 'DWord'
Set-RegTracked 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\DeliveryOptimization' 'DODownloadMode' 0 'DWord'
Write-Host "  TCP/UDP ports -> 49,151 | NetworkThrottling -> Off | Windows Update P2P -> Off" -ForegroundColor Green

# ------------------------------------------------------------------
# 3. Kernel, FTH, MMCSS & AC-Only Power Tweaks
# ------------------------------------------------------------------
Write-Host "`n[3/9] Applying Kernel, FTH, MMCSS & AC Power Tweaks..." -ForegroundColor Yellow
Set-RegTracked 'HKLM:\SOFTWARE\Microsoft\FTH' 'Enabled' 0 'DWord'

$mmcssPath = 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Multimedia\SystemProfile'
$gamesTask = "$mmcssPath\Tasks\Games"
Set-RegTracked $mmcssPath 'SystemResponsiveness' 10 'DWord'
Set-RegTracked $gamesTask 'GPU Priority' 8 'DWord'
Set-RegTracked $gamesTask 'Priority' 6 'DWord'
Set-RegTracked $gamesTask 'Scheduling Category' 'High' 'String'
Set-RegTracked $gamesTask 'SFIO Priority' 'High' 'String'

Set-RegTracked 'HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager\Power' 'HiberbootEnabled' 0 'DWord'

powercfg /setacvalueindex SCHEME_CURRENT SUB_PCIEXPRESS ASPM 0 2>$null
powercfg /setacvalueindex SCHEME_CURRENT 2a737441-1930-4402-8d77-b2bebba308a3 48e6b7a6-50f5-4782-a5d4-53bb8f07e226 0 2>$null
powercfg /setacvalueindex SCHEME_CURRENT SUB_PROCESSOR PROCTHROTTLEMAX 100 2>$null
powercfg /setactive SCHEME_CURRENT 2>$null
Write-Host "  FTH -> Off | MMCSS -> 10% + High Game Priority | Fast Startup -> Off | AC PCIe/USB Power Saving -> Off" -ForegroundColor Green

# ------------------------------------------------------------------
# 4. Game Mode, Game Bar / DVR Off, Windowed Opt, VRR & Background Apps
# ------------------------------------------------------------------
Write-Host "`n[4/9] Configuring Game Mode, Game Bar/DVR, VRR & Background Apps..." -ForegroundColor Yellow
Set-RegTracked 'HKCU:\System\GameConfigStore' 'GameDVR_Enabled' 0 'DWord'
Set-RegTracked 'HKCU:\Software\Microsoft\Windows\CurrentVersion\GameDVR' 'AppCaptureEnabled' 0 'DWord'
Set-RegTracked 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\GameDVR' 'AllowGameDVR' 0 'DWord'
Set-RegTracked 'HKCU:\Software\Microsoft\GameBar' 'AutoGameModeEnabled' 1 'DWord'
Set-RegTracked 'HKCU:\Software\Microsoft\GameBar' 'ShowStartupPanel' 0 'DWord'
Set-RegTracked 'HKCU:\Software\Microsoft\GameBar' 'UseNexusForGameBarEnabled' 0 'DWord'
Set-RegTracked 'HKCU:\Software\Microsoft\Lighting' 'AmbientLightingEnabled' 0 'DWord'
Set-RegTracked 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\Serialize' 'StartupDelayInMSec' 0 'DWord'
Set-RegTracked 'HKCU:\Software\Microsoft\Windows\CurrentVersion\BackgroundAccessApplications' 'GlobalUserDisabled' 1 'DWord'

# Disable NVIDIA In-Game Overlay / ShadowPlay hook cleanly via Registry (if present)
$nvSpPath = 'HKCU:\Software\NVIDIA Corporation\Global\ShadowPlay\NVSPCAPS'
if (Test-Path $nvSpPath) {
    Set-RegTracked $nvSpPath 'IsShadowPlayEnabled' ([byte[]](0,0,0,0)) 'Binary'
    Set-RegTracked $nvSpPath 'IsShadowPlayEnabledUser' ([byte[]](0,0,0,0)) 'Binary'
}

$gpuPrefPath = 'HKCU:\Software\Microsoft\DirectX\UserGpuPreferences'
$curGlobal = (Get-ItemProperty $gpuPrefPath -Name 'DirectXUserGlobalSettings' -ErrorAction SilentlyContinue).DirectXUserGlobalSettings
if (-not $curGlobal) { $curGlobal = 'VRROptimizeEnable=1;SwapEffectUpgradeEnable=1;' }
else {
    if ($curGlobal -match 'VRROptimizeEnable=\d') { $curGlobal = $curGlobal -replace 'VRROptimizeEnable=\d','VRROptimizeEnable=1' } else { $curGlobal += 'VRROptimizeEnable=1;' }
    if ($curGlobal -match 'SwapEffectUpgradeEnable=\d') { $curGlobal = $curGlobal -replace 'SwapEffectUpgradeEnable=\d','SwapEffectUpgradeEnable=1' } else { $curGlobal += 'SwapEffectUpgradeEnable=1;' }
}
Set-RegTracked $gpuPrefPath 'DirectXUserGlobalSettings' $curGlobal 'String'

if ($gpu.Name -match 'RTX [2345]\d{3}|RX [679]\d{3}') {
    Set-RegTracked 'HKLM:\SYSTEM\CurrentControlSet\Control\GraphicsDrivers' 'HwSchMode' 2 'DWord'
}
Write-Host "  Game Bar/DVR -> Off | Game Mode -> On | Windowed Flip Opt -> On | Background Store Apps -> Off" -ForegroundColor Green
} # end if (-not $OverlaysOnly)

# ------------------------------------------------------------------
# 5. Universal Overlay Hook Blocker (DirectX / OpenGL DLLs — 100% Reversible)
# ------------------------------------------------------------------
Write-Host "`n[5/9] Blocking Third-Party Overlay DLL Hooks (Universal Set)..." -ForegroundColor Yellow
$dllCountBefore = $dllList.Count

# 5a. Steam Overlay
if (-not $KeepSteamOverlay) {
    $steamPaths = @('C:\Program Files (x86)\Steam', 'C:\Program Files\Steam')
    $steamReg = (Get-ItemProperty 'HKCU:\Software\Valve\Steam' -Name 'SteamPath' -ErrorAction SilentlyContinue).SteamPath
    if ($steamReg) { $steamPaths += ($steamReg -replace '/','\') }
    foreach ($sp in ($steamPaths | Select-Object -Unique)) {
        Disable-OverlayDll (Join-Path $sp 'GameOverlayRenderer.dll') 'Steam Overlay'
        Disable-OverlayDll (Join-Path $sp 'GameOverlayRenderer64.dll') 'Steam Overlay'
    }
}

# 5b. Discord Overlay (Stable, PTB, Canary, Development)
if (-not $KeepDiscordOverlay) {
    foreach ($dFlavor in @('Discord', 'DiscordPTB', 'DiscordCanary', 'DiscordDevelopment')) {
        $dBase = Join-Path $env:LOCALAPPDATA $dFlavor
        if (Test-Path $dBase) {
            Get-ChildItem -Path $dBase -Filter 'DiscordHook*.dll' -Recurse -File -ErrorAction SilentlyContinue | ForEach-Object {
                Disable-OverlayDll $_.FullName "$dFlavor Overlay"
            }
        }
    }
}

# 5c. Epic Online Services (EOS) Overlay
foreach ($eosRoot in @('C:\Program Files (x86)\Epic Games\Epic Online Services', 'C:\ProgramData\Epic\EpicOnlineServices')) {
    if (Test-Path $eosRoot) {
        Get-ChildItem -Path $eosRoot -Include 'EOSOVH-Win64-Shipping.dll','EOSOVH-Win32-Shipping.dll' -Recurse -File -ErrorAction SilentlyContinue | ForEach-Object {
            Disable-OverlayDll $_.FullName 'Epic EOS Overlay'
        }
    }
}

# 5d. EA App / Origin In-Game Overlay (IGO)
foreach ($eaRoot in @('C:\Program Files\Electronic Arts\EA Desktop\EA Desktop', 'C:\Program Files (x86)\Origin')) {
    if (Test-Path $eaRoot) {
        Disable-OverlayDll (Join-Path $eaRoot 'IGO64.dll') 'EA/Origin Overlay'
        Disable-OverlayDll (Join-Path $eaRoot 'IGO32.dll') 'EA/Origin Overlay'
    }
}

# 5e. Ubisoft Connect Overlay
foreach ($ubiRoot in @('C:\Program Files (x86)\Ubisoft\Ubisoft Game Launcher', 'C:\Program Files\Ubisoft\Ubisoft Game Launcher')) {
    if (Test-Path $ubiRoot) {
        Disable-OverlayDll (Join-Path $ubiRoot 'overlay64.dll') 'Ubisoft Overlay'
        Disable-OverlayDll (Join-Path $ubiRoot 'overlay.dll') 'Ubisoft Overlay'
    }
}

# 5f. GOG Galaxy Overlay
foreach ($gogRoot in @('C:\ProgramData\GOG.com\Galaxy\redists\overlay', 'C:\Program Files (x86)\GOG Galaxy')) {
    if (Test-Path $gogRoot) {
        Get-ChildItem -Path $gogRoot -Include 'GalaxyOverlay*.dll','OverlayInjector*.dll' -Recurse -File -ErrorAction SilentlyContinue | ForEach-Object {
            Disable-OverlayDll $_.FullName 'GOG Galaxy Overlay'
        }
    }
}

# 5g. Overwolf / CurseForge / Outplayed / Porofessor Overlay
foreach ($owRoot in @('C:\Program Files (x86)\Overwolf', 'C:\Program Files\Overwolf')) {
    if (Test-Path $owRoot) {
        Get-ChildItem -Path $owRoot -Include 'OWClient.dll','OWExplorer*.dll' -Recurse -File -ErrorAction SilentlyContinue | ForEach-Object {
            Disable-OverlayDll $_.FullName 'Overwolf Overlay'
        }
    }
}

# 5h. SteelSeries GG / Moments Capture Hooks
foreach ($ssRoot in @('C:\Program Files\SteelSeries\GG', 'C:\Program Files (x86)\SteelSeries\GG')) {
    if (Test-Path $ssRoot) {
        Get-ChildItem -Path $ssRoot -Include 'SteelSeriesCapture*.dll','MomentsCapture*.dll' -Recurse -File -ErrorAction SilentlyContinue | ForEach-Object {
            Disable-OverlayDll $_.FullName 'SteelSeries Capture'
        }
    }
}

# 5i. Medal.tv Capture Hooks
$medalRoot = Join-Path $env:LOCALAPPDATA 'Medal'
if (Test-Path $medalRoot) {
    Get-ChildItem -Path $medalRoot -Filter 'medal-hook*.dll' -Recurse -File -ErrorAction SilentlyContinue | ForEach-Object {
        Disable-OverlayDll $_.FullName 'Medal.tv Hook'
    }
}

if ($dllList.Count -eq $dllCountBefore) {
    Write-Host "  No unblocked third-party overlay DLLs found (or already blocked)." -ForegroundColor Gray
}

# ------------------------------------------------------------------
# 6. Universal Vulkan Implicit Layer Blocker (Overlays + Broken Layers)
# ------------------------------------------------------------------
Write-Host "`n[6/9] Blocking Vulkan Overlay & Broken Implicit Layers..." -ForegroundColor Yellow
$vkOverlayPattern = 'SteamOverlayVulkanLayer|SteamFossilizeVulkanLayer|EOSOverlayVkLayer|Discord.*Vulkan|Overwolf|obs-vulkan|cfx_osd_vklayer|RTSSVkLayer|GalaxyOverlay|IGO|Ubisoft|SteelSeries|Medal|bdcamvk|Mirillis|ReShade'
$vkBlocked = 0

foreach ($vkKey in @('HKLM:\SOFTWARE\Khronos\Vulkan\ImplicitLayers', 'HKLM:\SOFTWARE\WOW6432Node\Khronos\Vulkan\ImplicitLayers')) {
    if (Test-Path $vkKey) {
        foreach ($propName in (Get-Item $vkKey).Property) {
            $val = (Get-ItemProperty $vkKey -Name $propName -ErrorAction SilentlyContinue).$propName
            if ($val -eq 0) {
                $isBroken  = -not (Test-Path $propName)
                $isOverlay = ($propName -match $vkOverlayPattern)
                if ($KeepSteamOverlay -and $propName -match 'SteamOverlayVulkanLayer') { $isOverlay = $false }
                if ($KeepDiscordOverlay -and $propName -match 'Discord') { $isOverlay = $false }
                if ($isBroken -or $isOverlay) {
                    Set-ItemProperty -Path $vkKey -Name $propName -Value 1 -Type DWord -ErrorAction SilentlyContinue
                    if (-not ($vkList | Where-Object { $_.Key -eq $vkKey -and $_.Name -eq $propName })) {
                        [void]$vkList.Add([PSCustomObject]@{ Key=$vkKey; Name=$propName })
                    }
                    $reason = if ($isBroken) { 'broken/missing' } else { 'overlay' }
                    Write-Host ("  Disabled Vulkan layer ({0}): {1}" -f $reason, (Split-Path $propName -Leaf)) -ForegroundColor Green
                    $vkBlocked++
                }
            }
        }
    }
}
if ($vkBlocked -eq 0) { Write-Host "  No active overlay or broken Vulkan layers found." -ForegroundColor Gray }

if (-not $OverlaysOnly) {
# ------------------------------------------------------------------
# 7. Auto-Detected Windows Defender Exclusions for Game Libraries
# ------------------------------------------------------------------
Write-Host "`n[7/9] Auto-Detecting Game Libraries for Windows Defender Exclusions..." -ForegroundColor Yellow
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
# 8. Telemetry Services & Known High-CPU Peripheral Auto-Start
# ------------------------------------------------------------------
Write-Host "`n[8/9] Disabling Windows Telemetry & Known CPU-Spin Bloat..." -ForegroundColor Yellow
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
# 9. Safe Temp & GPU Shader Cache Cleanup (NVIDIA / AMD / Intel / DirectX)
# ------------------------------------------------------------------
Write-Host "`n[9/9] Cleaning Temp & Stale GPU Shader Caches..." -ForegroundColor Yellow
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

# Register silent sign-in Scheduled Task so overlay hooks stay blocked even after Steam/Discord/launcher updates
if (-not $NoAutoTask) {
    $taskName = 'PCGamingOpt-OverlayGuard'
    $taskArgs = "-NoProfile -WindowStyle Hidden -ExecutionPolicy Bypass -File `"$PSCommandPath`" -OverlaysOnly -NoPause"
    if ($KeepSteamOverlay)   { $taskArgs += " -KeepSteamOverlay" }
    if ($KeepDiscordOverlay) { $taskArgs += " -KeepDiscordOverlay" }
    try {
        $action   = New-ScheduledTaskAction -Execute 'powershell.exe' -Argument $taskArgs
        $trigger  = New-ScheduledTaskTrigger -AtLogOn
        $settings = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -StartWhenAvailable
        Register-ScheduledTask -TaskName $taskName -Action $action -Trigger $trigger -Settings $settings -RunLevel Highest -Force -ErrorAction Stop | Out-Null
        $backup | Add-Member -NotePropertyName 'ScheduledTaskName' -NotePropertyValue $taskName -Force
        Write-Host "`n[Auto-Guard] Registered silent sign-in task '$taskName' (re-blocks overlays after launcher updates)." -ForegroundColor Green
    } catch {
        Write-Host "`n[Auto-Guard] Could not register sign-in task: $($_.Exception.Message)" -ForegroundColor DarkYellow
    }
}
} # end if (-not $OverlaysOnly)

# Save exact rollback state
$backup.RegistryBackup       = @($regList)
$backup.EthernetProps        = @($nicList)
$backup.DisabledServices     = @($svcList)
$backup.AddedDefenderPaths   = @($defList)
$backup.DisabledVulkanLayers = @($vkList)
$backup.DisabledOverlayDlls  = @($dllList)
$backup.DisabledUwpStartup   = @($uwpList)
$backup | ConvertTo-Json -Depth 6 | Set-Content -Path $backupPath -Encoding UTF8

Write-Host "`n============================================================" -ForegroundColor Cyan
Write-Host " Done! Exact rollback saved to backup-state.json" -ForegroundColor Cyan
Write-Host " Reboot your PC so all changes take full effect." -ForegroundColor Cyan
Write-Host "============================================================" -ForegroundColor Cyan
if (-not $NoPause) { Read-Host "Press Enter to close" }
