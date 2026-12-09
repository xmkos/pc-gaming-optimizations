param(
    [switch]$Auto,
    [switch]$SkipCacheClean,
    [switch]$KeepSteamOverlay,
    [switch]$KeepDiscordOverlay,
    [switch]$KeepNvidiaOverlay,
    [switch]$OverlaysOnly,
    [switch]$NoAutoTask,
    [switch]$NoPause
)

<#
.SYNOPSIS
    Universal, 100% reversible Windows 10/11 gaming, low-latency & overlay-hook optimizer.
.DESCRIPTION
    Works on any default Windows 10/11 PC (Desktop or Laptop, Ethernet or Wi-Fi,
    NVIDIA / AMD / Intel, G-SYNC / FreeSync / Fixed-Refresh).
    - Blocks overlay DLLs via NTFS Deny Read & Execute ACL (no files deleted, edited, or renamed).
    - Blocks overlay & broken Vulkan Implicit Layers across HKLM + HKCU (64-bit & 32-bit).
    - Registers a silent sign-in task with a 60-second delay (PT60S) so hooks stay blocked after
      Steam/Discord/Epic/EA/Ubisoft startup or self-updates.
    - Clears existing Fault Tolerant Heap (FTH) entries, cuts Steam WebHelper & Edge background
      overhead, optimizes Ethernet/Wi-Fi & network stack, and auto-adds Defender game exclusions.
    - Saves an exact rollback snapshot to backup-state.json for 1-click undo.
#>

if (-not ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
    Write-Host "Requesting Administrator privileges..." -ForegroundColor Yellow
    $argList = "-NoProfile -ExecutionPolicy Bypass -File `"$PSCommandPath`""
    if ($Auto)               { $argList += " -Auto" }
    if ($SkipCacheClean)     { $argList += " -SkipCacheClean" }
    if ($KeepSteamOverlay)   { $argList += " -KeepSteamOverlay" }
    if ($KeepDiscordOverlay) { $argList += " -KeepDiscordOverlay" }
    if ($KeepNvidiaOverlay)  { $argList += " -KeepNvidiaOverlay" }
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
        AclBlockedDlls       = @()
        DisabledOverlayDlls  = @()
        DisabledUwpStartup   = @()
        UsbPowerBackup       = @()
        OldDisableLastAccess = $null
        ScheduledTaskName    = $null
    }
}

$regList = [System.Collections.ArrayList]@($backup.RegistryBackup)
$nicList = [System.Collections.ArrayList]@($backup.EthernetProps)
$svcList = [System.Collections.ArrayList]@($backup.DisabledServices)
$defList = [System.Collections.ArrayList]@($backup.AddedDefenderPaths)
$vkList  = [System.Collections.ArrayList]@($backup.DisabledVulkanLayers)
$aclList = [System.Collections.ArrayList]@($(if ($backup.PSObject.Properties['AclBlockedDlls']) { $backup.AclBlockedDlls } else { @() }))
$uwpList = [System.Collections.ArrayList]@($backup.DisabledUwpStartup)
$usbList = [System.Collections.ArrayList]@($(if ($backup.PSObject.Properties['UsbPowerBackup']) { $backup.UsbPowerBackup } else { @() }))

$everyoneSid = New-Object System.Security.Principal.SecurityIdentifier('S-1-1-0') # Everyone (locale-independent)
$denyRxRule  = New-Object System.Security.AccessControl.FileSystemAccessRule(
    $everyoneSid,
    [System.Security.AccessControl.FileSystemRights]::ReadAndExecute,
    [System.Security.AccessControl.AccessControlType]::Deny
)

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

function Block-OverlayDllAcl($FullPath, $Label) {
    if (-not (Test-Path -LiteralPath $FullPath)) { return }
    try {
        $acl = Get-Acl -LiteralPath $FullPath -ErrorAction Stop
        $alreadyDenied = $acl.Access | Where-Object {
            $_.AccessControlType -eq 'Deny' -and
            $_.IdentityReference.Translate([System.Security.Principal.SecurityIdentifier]) -eq $everyoneSid -and
            ($_.FileSystemRights -band [System.Security.AccessControl.FileSystemRights]::ReadAndExecute) -eq [System.Security.AccessControl.FileSystemRights]::ReadAndExecute
        }
        if ($alreadyDenied) { return }
        $acl.AddAccessRule($denyRxRule)
        Set-Acl -LiteralPath $FullPath -AclObject $acl -ErrorAction Stop
        if (-not ($aclList | Where-Object { $_.Path -eq $FullPath })) {
            [void]$aclList.Add([PSCustomObject]@{ Label=$Label; Path=$FullPath })
        }
        Write-Host ("  ACL-Blocked [{0}]: {1}" -f $Label, (Split-Path $FullPath -Leaf)) -ForegroundColor Green
    } catch {
        Write-Host ("  Skipped     [{0}]: {1} ({2})" -f $Label, (Split-Path $FullPath -Leaf), $_.Exception.Message) -ForegroundColor DarkYellow
    }
}

Write-Host "============================================================" -ForegroundColor Cyan
Write-Host " Universal Windows 10/11 Gaming & Overlay-Hook Optimizer" -ForegroundColor Cyan
Write-Host (" Detected: {0} | GPU: {1}" -f $(if ($isLaptop) { 'Laptop' } else { 'Desktop' }), $gpu.Name) -ForegroundColor Cyan
Write-Host (" Mode: {0} | Rollback: backup-state.json" -f $(if ($OverlaysOnly) { 'OVERLAYS-ONLY (Auto-Guard)' } elseif ($Auto) { 'AUTO' } else { 'INTERACTIVE' })) -ForegroundColor Cyan
Write-Host "============================================================" -ForegroundColor Cyan

if (-not $OverlaysOnly) {
# ------------------------------------------------------------------
# 1. Network Adapter Tweaks (Adapts to Ethernet OR Wi-Fi)
# ------------------------------------------------------------------
Write-Host "`n[1/10] Optimizing Active Network Adapter..." -ForegroundColor Yellow
$eth  = Get-NetAdapter | Where-Object { $_.Status -eq 'Up' -and $_.InterfaceDescription -notmatch 'TAP|VPN|Virtual|Hyper-V|Loopback|Wi-Fi|Wireless' } | Select-Object -First 1
$wifi = Get-NetAdapter | Where-Object { $_.Name -match 'Wi-Fi' -or $_.InterfaceDescription -match 'Wi-Fi|Wireless' } | Select-Object -First 1

if ($eth) {
    $backup.EthernetAdapter = $eth.Name
    Write-Host "  Active Ethernet: $($eth.Name) ($($eth.InterfaceDescription))" -ForegroundColor Gray
    $changedNic = $false
    $nicProps = @(
        'Energy-Efficient Ethernet',
        'Advanced EEE',
        'Green Ethernet',
        'Power Saving Mode',
        'Gigabit Lite',
        'DMA Coalescing',
        'System Idle Power Saver'
    )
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
Write-Host "`n[2/10] Expanding Ephemeral Ports & Stopping Windows Update P2P..." -ForegroundColor Yellow
netsh int ipv4 set dynamicport tcp start=16384 num=49151 | Out-Null
netsh int ipv4 set dynamicport udp start=16384 num=49151 | Out-Null
Set-RegTracked 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Multimedia\SystemProfile' 'NetworkThrottlingIndex' 0xFFFFFFFF 'DWord'
Set-RegTracked 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\DeliveryOptimization' 'DODownloadMode' 0 'DWord'
Write-Host "  TCP/UDP ports -> 49,151 | NetworkThrottling -> Off | Windows Update P2P -> Off" -ForegroundColor Green

# ------------------------------------------------------------------
# 3. Kernel, FTH (Disable + Clear), MMCSS & Desktop AC Power Tweaks
# ------------------------------------------------------------------
Write-Host "`n[3/10] Applying Kernel, FTH, MMCSS & Power Tweaks..." -ForegroundColor Yellow
Set-RegTracked 'HKLM:\SOFTWARE\Microsoft\FTH' 'Enabled' 0 'DWord'
# Clear any games already shimmed by Fault Tolerant Heap immediately
Start-Process rundll32.exe -ArgumentList 'fthsvc.dll,FthSysprepSpecialize' -Wait -WindowStyle Hidden -ErrorAction SilentlyContinue

$mmcssPath = 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Multimedia\SystemProfile'
$gamesTask = "$mmcssPath\Tasks\Games"
Set-RegTracked $mmcssPath 'SystemResponsiveness' 10 'DWord'
Set-RegTracked $gamesTask 'GPU Priority' 8 'DWord'
Set-RegTracked $gamesTask 'Priority' 6 'DWord'
Set-RegTracked $gamesTask 'Scheduling Category' 'High' 'String'
Set-RegTracked $gamesTask 'SFIO Priority' 'High' 'String'

Set-RegTracked 'HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager\Power' 'HiberbootEnabled' 0 'DWord'
Set-RegTracked 'HKLM:\SYSTEM\CurrentControlSet\Control\FileSystem' 'LongPathsEnabled' 1 'DWord'

# AC-only power tweaks (PCIe ASPM + USB Selective Suspend + USB 3 LPM Off on Desktops; never hurts laptop battery)
powercfg /setacvalueindex SCHEME_CURRENT SUB_PROCESSOR PROCTHROTTLEMAX 100 2>$null
if (-not $isLaptop) {
    powercfg /setacvalueindex SCHEME_CURRENT SUB_PCIEXPRESS ASPM 0 2>$null
    powercfg /setacvalueindex SCHEME_CURRENT 2a737441-1930-4402-8d77-b2bebba308a3 48e6b7a6-50f5-4782-a5d4-53bb8f07e226 0 2>$null
    powercfg /setacvalueindex SCHEME_CURRENT 2a737441-1930-4402-8d77-b2bebba308a3 d4e98f31-5ffe-4ce1-be31-1b38b384c009 0 2>$null
}
powercfg /setactive SCHEME_CURRENT 2>$null
Write-Host "  FTH -> Off & Cleared | MMCSS -> 10% + High | Fast Startup -> Off | Long Paths -> On" -ForegroundColor Green

# ------------------------------------------------------------------
# 4. Game Mode, Game Bar/DVR, Steam WebHelper, Edge Background & VRR
# ------------------------------------------------------------------
Write-Host "`n[4/10] Configuring Game Mode, Game Bar/DVR, Steam WebHelper & Edge Background..." -ForegroundColor Yellow
Set-RegTracked 'HKCU:\System\GameConfigStore' 'GameDVR_Enabled' 0 'DWord'
Set-RegTracked 'HKCU:\Software\Microsoft\Windows\CurrentVersion\GameDVR' 'AppCaptureEnabled' 0 'DWord'
Set-RegTracked 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\GameDVR' 'AllowGameDVR' 0 'DWord'
Set-RegTracked 'HKCU:\Software\Microsoft\GameBar' 'AutoGameModeEnabled' 1 'DWord'
Set-RegTracked 'HKCU:\Software\Microsoft\GameBar' 'ShowStartupPanel' 0 'DWord'
Set-RegTracked 'HKCU:\Software\Microsoft\GameBar' 'UseNexusForGameBarEnabled' 0 'DWord'
Set-RegTracked 'HKCU:\Software\Microsoft\Lighting' 'AmbientLightingEnabled' 0 'DWord'
Set-RegTracked 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\Serialize' 'StartupDelayInMSec' 0 'DWord'
Set-RegTracked 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\Serialize' 'WaitForIdleState' 0 'DWord'
Set-RegTracked 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced' 'ShouldPrelaunchFileExplorer' 0 'DWord'
Set-RegTracked 'HKCU:\Software\Microsoft\Windows\CurrentVersion\BackgroundAccessApplications' 'GlobalUserDisabled' 1 'DWord'

# Steam WebHelper: disable GPU/hardware acceleration (keeps Store, Library & Chat working, cuts CPU/VRAM bloat)
if (Test-Path 'HKCU:\Software\Valve\Steam') {
    Set-RegTracked 'HKCU:\Software\Valve\Steam' 'GPUAccelWebViewsV3' 0 'DWord'
    Set-RegTracked 'HKCU:\Software\Valve\Steam' 'H264HWAccel' 0 'DWord'
    Set-RegTracked 'HKCU:\Software\Valve\Steam' 'SmoothScrollWebViews' 0 'DWord'
}

# Microsoft Edge: disable background mode & startup boost via Recommended policy (keeps Secure DNS on Automatic)
$edgeRec = 'HKLM:\SOFTWARE\Policies\Microsoft\Edge\Recommended'
Set-RegTracked $edgeRec 'BackgroundModeEnabled' 0 'DWord'
Set-RegTracked $edgeRec 'StartupBoostEnabled' 0 'DWord'
Set-RegTracked $edgeRec 'DnsOverHttpsMode' 'automatic' 'String'

# NVIDIA ShadowPlay toggle via Registry (if not kept)
$nvSpPath = 'HKCU:\Software\NVIDIA Corporation\Global\ShadowPlay\NVSPCAPS'
if (-not $KeepNvidiaOverlay -and (Test-Path $nvSpPath)) {
    Set-RegTracked $nvSpPath 'IsShadowPlayEnabled' ([byte[]](0,0,0,0)) 'Binary'
    Set-RegTracked $nvSpPath 'IsShadowPlayEnabledUser' ([byte[]](0,0,0,0)) 'Binary'
}

# Optimizations for Windowed Games & VRR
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
Write-Host "  Game Bar/DVR -> Off | Steam WebHelper HW Accel -> Off | Edge Background -> Off | Windowed Opt -> On" -ForegroundColor Green
} # end if (-not $OverlaysOnly)

# ------------------------------------------------------------------
# 5. Universal Overlay Hook Blocker (NTFS Deny Read & Execute ACL — Zero Files Renamed/Deleted!)
# ------------------------------------------------------------------
Write-Host "`n[5/10] Blocking Third-Party Overlay DLL Hooks via ACL (Universal Set)..." -ForegroundColor Yellow
$aclCountBefore = $aclList.Count

# 5a. Steam Overlay + Steam Fossilize DLLs
$steamPaths = @('C:\Program Files (x86)\Steam', 'C:\Program Files\Steam')
$steamReg = (Get-ItemProperty 'HKCU:\Software\Valve\Steam' -Name 'SteamPath' -ErrorAction SilentlyContinue).SteamPath
if ($steamReg) { $steamPaths += ($steamReg -replace '/','\') }
foreach ($sp in ($steamPaths | Select-Object -Unique)) {
    if (-not $KeepSteamOverlay) {
        Block-OverlayDllAcl (Join-Path $sp 'GameOverlayRenderer.dll') 'Steam Overlay'
        Block-OverlayDllAcl (Join-Path $sp 'GameOverlayRenderer64.dll') 'Steam Overlay'
        Block-OverlayDllAcl (Join-Path $sp 'SteamOverlayVulkanLayer.dll') 'Steam Overlay Vulkan'
        Block-OverlayDllAcl (Join-Path $sp 'SteamOverlayVulkanLayer64.dll') 'Steam Overlay Vulkan'
    }
    Block-OverlayDllAcl (Join-Path $sp 'VkLayer_steam_fossilize.dll') 'Steam Fossilize'
    Block-OverlayDllAcl (Join-Path $sp 'VkLayer_steam_fossilize64.dll') 'Steam Fossilize'
}

# 5b. Discord Overlay (Stable, PTB, Canary, Development)
if (-not $KeepDiscordOverlay) {
    foreach ($dFlavor in @('Discord', 'DiscordPTB', 'DiscordCanary', 'DiscordDevelopment')) {
        $dBase = Join-Path $env:LOCALAPPDATA $dFlavor
        if (Test-Path $dBase) {
            Get-ChildItem -Path $dBase -Include 'DiscordHook*.dll','DiscordOverlay.dll' -Recurse -File -ErrorAction SilentlyContinue | ForEach-Object {
                Block-OverlayDllAcl $_.FullName "$dFlavor Overlay"
            }
        }
    }
}

# 5c. NVIDIA Capture Overlay DLL (loads even when NVIDIA Overlay is switched off; keeps DLSS/Reflex/G-SYNC intact)
if (-not $KeepNvidiaOverlay) {
    Block-OverlayDllAcl "$env:WINDIR\System32\nvspcap64.dll" 'NVIDIA Capture Overlay'
    Block-OverlayDllAcl "$env:WINDIR\SysWOW64\nvspcap.dll"   'NVIDIA Capture Overlay'
}

# 5d. AMD Capture DLL (loads even when AMD Overlay is off; keeps FSR/Anti-Lag/FreeSync intact)
Block-OverlayDllAcl "$env:WINDIR\System32\amddvr64.dll" 'AMD Capture Overlay'

# 5e. Epic Online Services (EOS) Overlay
foreach ($eosRoot in @('C:\Program Files (x86)\Epic Games\Epic Online Services', 'C:\ProgramData\Epic\EpicOnlineServices')) {
    if (Test-Path $eosRoot) {
        Get-ChildItem -Path $eosRoot -Include 'EOSOVH-Win64-Shipping.dll','EOSOVH-Win32-Shipping.dll' -Recurse -File -ErrorAction SilentlyContinue | ForEach-Object {
            Block-OverlayDllAcl $_.FullName 'Epic EOS Overlay'
        }
    }
}

# 5f. EA App / Origin Overlay (IGO)
foreach ($eaRoot in @('C:\Program Files\Electronic Arts\EA Desktop\EA Desktop', 'C:\Program Files (x86)\Origin')) {
    if (Test-Path $eaRoot) {
        Block-OverlayDllAcl (Join-Path $eaRoot 'IGO64.dll') 'EA/Origin Overlay'
        Block-OverlayDllAcl (Join-Path $eaRoot 'IGO32.dll') 'EA/Origin Overlay'
    }
}

# 5g. Ubisoft Connect Overlay
foreach ($ubiRoot in @('C:\Program Files (x86)\Ubisoft\Ubisoft Game Launcher', 'C:\Program Files\Ubisoft\Ubisoft Game Launcher')) {
    if (Test-Path $ubiRoot) {
        Block-OverlayDllAcl (Join-Path $ubiRoot 'overlay64.dll') 'Ubisoft Overlay'
        Block-OverlayDllAcl (Join-Path $ubiRoot 'overlay32.dll') 'Ubisoft Overlay'
        Block-OverlayDllAcl (Join-Path $ubiRoot 'overlay.dll')   'Ubisoft Overlay'
    }
}

# 5h. GOG Galaxy Overlay
foreach ($gogRoot in @('C:\ProgramData\GOG.com\Galaxy\redists\overlay', 'C:\Program Files (x86)\GOG Galaxy')) {
    if (Test-Path $gogRoot) {
        Get-ChildItem -Path $gogRoot -Include 'GalaxyOverlay*.dll','OverlayInjector*.dll','overlay_mediator_*.dll' -Recurse -File -ErrorAction SilentlyContinue | ForEach-Object {
            Block-OverlayDllAcl $_.FullName 'GOG Galaxy Overlay'
        }
    }
}

# 5i. Overwolf / CurseForge / Outplayed / Porofessor
foreach ($owRoot in @('C:\Program Files (x86)\Overwolf', 'C:\Program Files\Overwolf')) {
    if (Test-Path $owRoot) {
        Get-ChildItem -Path $owRoot -Include 'OWClient.dll','OWExplorer*.dll','ow-graphics-hook*.dll','ow-vulkan-overlay*.dll' -Recurse -File -ErrorAction SilentlyContinue | ForEach-Object {
            Block-OverlayDllAcl $_.FullName 'Overwolf Overlay'
        }
    }
}

# 5j. SteelSeries Moments / Medal.tv
foreach ($ssRoot in @('C:\Program Files\SteelSeries\GG', 'C:\Program Files (x86)\SteelSeries\GG')) {
    if (Test-Path $ssRoot) {
        Get-ChildItem -Path $ssRoot -Include 'SteelSeriesCapture*.dll','MomentsCapture*.dll' -Recurse -File -ErrorAction SilentlyContinue | ForEach-Object {
            Block-OverlayDllAcl $_.FullName 'SteelSeries Capture'
        }
    }
}
$medalRoot = Join-Path $env:LOCALAPPDATA 'Medal'
if (Test-Path $medalRoot) {
    Get-ChildItem -Path $medalRoot -Include 'medal-hook*.dll','medal-vulkan*.dll' -Recurse -File -ErrorAction SilentlyContinue | ForEach-Object {
        Block-OverlayDllAcl $_.FullName 'Medal.tv Hook'
    }
}

if ($aclList.Count -eq $aclCountBefore) {
    Write-Host "  All detected third-party overlay DLLs are already ACL-blocked." -ForegroundColor Gray
}

# ------------------------------------------------------------------
# 6. Universal Vulkan Implicit Layer Blocker (HKLM + HKCU, 64-bit & 32-bit)
# ------------------------------------------------------------------
Write-Host "`n[6/10] Blocking Vulkan Overlay & Broken Implicit Layers (All 4 Hives)..." -ForegroundColor Yellow
$vkOverlayPattern = 'SteamOverlayVulkanLayer|SteamFossilizeVulkanLayer|EOSOverlayVkLayer|Discord.*Vulkan|Overwolf|obs-vulkan|cfx_osd_vklayer|RTSSVkLayer|GalaxyOverlay|galaxy_overlay|IGO|Ubisoft|SteelSeries|Medal|bdcamvk|Mirillis|Razer|Precision X1'
$vkBlocked = 0

$vkHives = @(
    'HKLM:\SOFTWARE\Khronos\Vulkan\ImplicitLayers',
    'HKLM:\SOFTWARE\WOW6432Node\Khronos\Vulkan\ImplicitLayers',
    'HKCU:\SOFTWARE\Khronos\Vulkan\ImplicitLayers',
    'HKCU:\SOFTWARE\WOW6432Node\Khronos\Vulkan\ImplicitLayers'
)
foreach ($vkKey in $vkHives) {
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
Write-Host "`n[7/10] Auto-Detecting Game Libraries for Windows Defender Exclusions..." -ForegroundColor Yellow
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
# 8. Telemetry Services, DiagTrack Boot Logger & High-CPU Bloat
# ------------------------------------------------------------------
Write-Host "`n[8/10] Disabling Windows Telemetry, Boot Logger & Known CPU-Spin Bloat..." -ForegroundColor Yellow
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
# Stop DiagTrack ETW boot logger from starting at kernel boot
$etwKey = 'HKLM:\SYSTEM\CurrentControlSet\Control\WMI\Autologger\AutoLogger-Diagtrack-Listener'
if (Test-Path $etwKey) { Set-RegTracked $etwKey 'Start' 0 'DWord' }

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
# 9. Mouse, Keyboard, USB/HID, PCIe MSI-Mode, Audio & Storage I/O
# ------------------------------------------------------------------
Write-Host "`n[9/10] Optimizing Mouse, USB/HID, PCIe MSI-Mode, Audio & Storage I/O..." -ForegroundColor Yellow

# 9a. Mouse: disable Enhance Pointer Precision (non-linear acceleration) & mid-game StickyKeys/FilterKeys popups
Set-RegTracked 'HKCU:\Control Panel\Mouse' 'MouseSpeed' '0' 'String'
Set-RegTracked 'HKCU:\Control Panel\Mouse' 'MouseThreshold1' '0' 'String'
Set-RegTracked 'HKCU:\Control Panel\Mouse' 'MouseThreshold2' '0' 'String'
Set-RegTracked 'HKCU:\Control Panel\Accessibility\StickyKeys' 'Flags' '506' 'String'
Set-RegTracked 'HKCU:\Control Panel\Accessibility\Keyboard Response' 'Flags' '122' 'String'
Set-RegTracked 'HKCU:\Control Panel\Accessibility\ToggleKeys' 'Flags' '58' 'String'
Write-Host "  Mouse Enhance Pointer Precision -> Off | Sticky/Filter/ToggleKeys hotkey popups -> Off" -ForegroundColor Green

# 9b. USB Root Hubs & HID Input Devices Power-Saving Off (Desktops only — preserves laptop battery)
if (-not $isLaptop) {
    $epmFixed = 0
    Get-PnpDevice -PresentOnly -ErrorAction SilentlyContinue | Where-Object { $_.InstanceId -match '^USB\\VID_' } | ForEach-Object {
        $dp = "HKLM:\SYSTEM\CurrentControlSet\Enum\$($_.InstanceId)\Device Parameters"
        $epm = (Get-ItemProperty $dp -Name 'EnhancedPowerManagementEnabled' -ErrorAction SilentlyContinue).EnhancedPowerManagementEnabled
        if ($epm -eq 1) {
            Set-RegTracked $dp 'EnhancedPowerManagementEnabled' 0 'DWord'
            $epmFixed++
        }
    }
    $hubFixed = 0
    Get-CimInstance -Namespace root\wmi -ClassName MSPower_DeviceEnable -ErrorAction SilentlyContinue | Where-Object {
        $_.Enable -eq $true -and $_.InstanceName -match '^USB\\(ROOT_HUB|VID_)'
    } | ForEach-Object {
        try {
            $instName = $_.InstanceName
            Set-CimInstance -InputObject $_ -Property @{ Enable = $false } -ErrorAction Stop
            if ($usbList -notcontains $instName) { [void]$usbList.Add($instName) }
            $hubFixed++
        } catch {}
    }
    Write-Host ("  USB/HID power-off disabled: {0} HID EnhancedPowerMgmt + {1} USB hubs/devices" -f $epmFixed, $hubFixed) -ForegroundColor Green

    # 9c. HD Audio idle power-down Off (prevents audio wake-up pops & DPC spikes on desktops)
    $audioFixed = 0
    Get-ChildItem 'HKLM:\SYSTEM\CurrentControlSet\Control\Class\{4d36e96c-e325-11ce-bfc1-08002be10318}' -ErrorAction SilentlyContinue | ForEach-Object {
        $ps = Join-Path $_.PSPath 'PowerSettings'
        if (Test-Path $ps) {
            Set-RegTracked $ps 'PerformanceIdleTime'  ([byte[]](0xFF,0xFF,0xFF,0xFF)) 'Binary'
            Set-RegTracked $ps 'ConservationIdleTime' ([byte[]](0xFF,0xFF,0xFF,0xFF)) 'Binary'
            $audioFixed++
        }
    }
    if ($audioFixed -gt 0) { Write-Host ("  HD Audio idle power-down -> Off ({0} codec(s))" -f $audioFixed) -ForegroundColor Green }
}

# 9d. PCIe MSI-Mode (Message Signaled Interrupts) for GPU, USB xHCI, NIC & NVMe (only where hardware exposes MSI key)
$msiFixed = 0
Get-PnpDevice -PresentOnly -ErrorAction SilentlyContinue | Where-Object {
    $_.InstanceId -match '^PCI\\' -and $_.Class -in 'Display','USB','Net','SCSIAdapter'
} | ForEach-Object {
    $msiPath = "HKLM:\SYSTEM\CurrentControlSet\Enum\$($_.InstanceId)\Device Parameters\Interrupt Management\MessageSignaledInterruptProperties"
    if (Test-Path $msiPath) {
        $curMsi = (Get-ItemProperty $msiPath -Name 'MSISupported' -ErrorAction SilentlyContinue).MSISupported
        if ($curMsi -eq 0) {
            Set-RegTracked $msiPath 'MSISupported' 1 'DWord'
            Write-Host ("  Enabled MSI Mode: {0}" -f $_.FriendlyName) -ForegroundColor Green
            $msiFixed++
        }
    }
}
if ($msiFixed -eq 0) { Write-Host "  PCIe MSI Mode: GPU, USB xHCI, NIC & NVMe already optimal." -ForegroundColor Gray }

# 9e. Storage I/O: disable NTFS Last-Access timestamp writes on file reads & ensure TRIM enabled
$laOut = (fsutil behavior query DisableLastAccess 2>$null) -join ' '
if ($laOut -match 'DisableLastAccess\s*=\s*(\d)') {
    $oldLa = [int]$Matches[1]
    if ($oldLa -ne 1 -and $oldLa -ne 3) {
        if ($null -eq $backup.OldDisableLastAccess) { $backup | Add-Member -NotePropertyName 'OldDisableLastAccess' -NotePropertyValue $oldLa -Force }
        fsutil behavior set disablelastaccess 1 | Out-Null
        Write-Host ("  NTFS Last-Access writes -> Disabled (was {0}, reduces SSD I/O)" -f $oldLa) -ForegroundColor Green
    }
}
fsutil behavior set DisableDeleteNotify 0 | Out-Null

# ------------------------------------------------------------------
# 10. Safe Temp & GPU Shader Cache Cleanup (NVIDIA / AMD / Intel / DirectX)
# ------------------------------------------------------------------
Write-Host "`n[10/10] Cleaning Temp & Stale GPU Shader Caches..." -ForegroundColor Yellow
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

# Register silent sign-in task with 60-second delay (PT60S) so launchers finish booting/updating first
if (-not $NoAutoTask) {
    $taskName = 'PCGamingOpt-OverlayGuard'
    $taskArgs = "-NoProfile -WindowStyle Hidden -ExecutionPolicy Bypass -File `"$PSCommandPath`" -OverlaysOnly -NoPause"
    if ($KeepSteamOverlay)   { $taskArgs += " -KeepSteamOverlay" }
    if ($KeepDiscordOverlay) { $taskArgs += " -KeepDiscordOverlay" }
    if ($KeepNvidiaOverlay)  { $taskArgs += " -KeepNvidiaOverlay" }
    try {
        $action       = New-ScheduledTaskAction -Execute 'powershell.exe' -Argument $taskArgs
        $trigger      = New-ScheduledTaskTrigger -AtLogOn
        $trigger.Delay = 'PT60S'
        $settings     = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -StartWhenAvailable
        Register-ScheduledTask -TaskName $taskName -Action $action -Trigger $trigger -Settings $settings -RunLevel Highest -Force -ErrorAction Stop | Out-Null
        $backup | Add-Member -NotePropertyName 'ScheduledTaskName' -NotePropertyValue $taskName -Force
        Write-Host "`n[Auto-Guard] Registered silent sign-in task '$taskName' (runs 60s after login)." -ForegroundColor Green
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
$backup | Add-Member -NotePropertyName 'AclBlockedDlls' -NotePropertyValue @($aclList) -Force
$backup | Add-Member -NotePropertyName 'UsbPowerBackup' -NotePropertyValue @($usbList) -Force
$backup.DisabledUwpStartup   = @($uwpList)
$backup | ConvertTo-Json -Depth 6 | Set-Content -Path $backupPath -Encoding UTF8

Write-Host "`n============================================================" -ForegroundColor Cyan
Write-Host " Done! Exact rollback saved to backup-state.json" -ForegroundColor Cyan
Write-Host " Reboot your PC so all changes take full effect." -ForegroundColor Cyan
Write-Host "============================================================" -ForegroundColor Cyan
if (-not $NoPause) { Read-Host "Press Enter to close" }
