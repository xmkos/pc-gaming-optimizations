param([switch]$NoPause)

<#
.SYNOPSIS
    Read-only Windows 10/11 gaming & low-latency health check for ANY PC.
.DESCRIPTION
    Works on Desktop or Laptop, Ethernet or Wi-Fi, NVIDIA / AMD / Intel, G-SYNC / FreeSync / Fixed-Refresh.
    Makes ZERO changes to your system.
#>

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
$cs  = Get-CimInstance Win32_ComputerSystem
$cpu = Get-CimInstance Win32_Processor | Select-Object -First 1
$gpu = Get-CimInstance Win32_VideoController | Where-Object { $_.Name -notmatch 'Microsoft Basic|Virtual|Parsec' } | Select-Object -First 1
$isLaptop = ($null -ne (Get-CimInstance Win32_Battery)) -or ($cs.PCSystemType -eq 2)
$uptimeHrs = ((Get-Date) - $os.LastBootUpTime).TotalHours

Write-Host ("Type   : {0} | OS: {1} (Build {2}) | Uptime: {3:N1} hrs" -f $(if ($isLaptop) { 'Laptop' } else { 'Desktop' }), $os.Caption, $os.BuildNumber, $uptimeHrs)
Write-Host ("CPU    : {0} ({1}C/{2}T)" -f $cpu.Name.Trim(), $cpu.NumberOfCores, $cpu.NumberOfLogicalProcessors)
Write-Host ("GPU    : {0} | Driver {1} ({2})" -f $gpu.Name, $gpu.DriverVersion, $gpu.DriverDate.ToString('yyyy-MM-dd'))
Write-Host ("RAM    : {0:N1} GB Free / {1:N1} GB Total" -f ($os.FreePhysicalMemory/1MB), ($os.TotalVisibleMemorySize/1MB))
$plan = (powercfg /getactivescheme) -replace 'Power Scheme GUID:\s*',''
Write-Host ("Power  : $plan")

# 2. Disk Free Space
Write-Section "2. DISK FREE SPACE (Target: >= 15% free on SSDs)"
Get-Volume | Where-Object { $_.DriveLetter -and $_.DriveType -eq 'Fixed' -and $_.Size -gt 0 } | Sort-Object DriveLetter | ForEach-Object {
    $freeGB  = [math]::Round($_.SizeRemaining / 1GB, 1)
    $sizeGB  = [math]::Round($_.Size / 1GB, 1)
    $freePct = [math]::Round(($_.SizeRemaining / $_.Size) * 100, 1)
    $lvl = if ($freePct -lt 10) { 'FAIL' } elseif ($freePct -lt 15) { 'WARN' } else { 'OK' }
    Write-Status $lvl ("Drive {0}: {1,6:N1} GB free / {2,6:N1} GB ({3:N1}% free)" -f $_.DriveLetter, $freeGB, $sizeGB, $freePct)
}

# 3. Top CPU Consumers & Peripheral Bloat
Write-Section "3. TOP CPU PROCESSES (Cumulative since boot)"
$knownBloat = 'NGenuity|ArmouryCrate|iCUE|LGHUB|RazerCentral|GameManagerService|Wallpaper'
Get-Process | Sort-Object CPU -Descending | Select-Object -First 8 | ForEach-Object {
    $cpuS = [math]::Round($_.CPU, 1)
    $ramM = [math]::Round($_.WorkingSet64 / 1MB, 0)
    $flag = if ($_.Name -match $knownBloat -and $cpuS -gt 300) { '  <-- High CPU peripheral/overlay app!' } else { '' }
    Write-Host ("  {0,-28} CPU: {1,8:N1}s | RAM: {2,5} MB{3}" -f $_.Name, $cpuS, $ramM, $flag) -ForegroundColor $(if ($flag) { 'Yellow' } else { 'Gray' })
}

# 4. Network (Supports both Ethernet and Wi-Fi)
Write-Section "4. NETWORK ADAPTER, POWER SAVING & PORTS"
$eth = Get-NetAdapter | Where-Object { $_.Status -eq 'Up' -and $_.InterfaceDescription -notmatch 'TAP|VPN|Virtual|Hyper-V|Loopback|Wi-Fi|Wireless' } | Select-Object -First 1
$wifi = Get-NetAdapter | Where-Object { $_.Name -match 'Wi-Fi' -or $_.InterfaceDescription -match 'Wi-Fi|Wireless' } | Select-Object -First 1

if ($eth) {
    Write-Status 'OK' ("Active Ethernet: {0} ({1}) @ {2}" -f $eth.Name, $eth.InterfaceDescription, $eth.LinkSpeed)
    $checkProps = @('Energy-Efficient Ethernet', 'Green Ethernet', 'Power Saving Mode', 'Gigabit Lite', 'Advanced EEE')
    $badProps = Get-NetAdapterAdvancedProperty -Name $eth.Name | Where-Object { $_.DisplayName -in $checkProps -and $_.DisplayValue -ne 'Disabled' }
    if ($badProps) {
        foreach ($p in $badProps) {
            Write-Status 'WARN' ("NIC power-saving enabled: '{0}' = {1} (can cause ping spikes)" -f $p.DisplayName, $p.DisplayValue)
        }
    } else {
        Write-Status 'OK' "Ethernet power-saving features are Disabled."
    }
    if ($wifi -and $wifi.Status -eq 'Disconnected') {
        Write-Status 'WARN' ("Unused Wi-Fi '{0}' is enabled but disconnected (disable if using Ethernet)." -f $wifi.Name)
    }
} elseif ($wifi -and $wifi.Status -eq 'Up') {
    Write-Status 'OK' ("Active Wi-Fi: {0} ({1}) @ {2}" -f $wifi.Name, $wifi.InterfaceDescription, $wifi.LinkSpeed)
    $wifiPwr = (powercfg /query SCHEME_CURRENT 19cbb8fa-5279-450e-9fac-8a3d5fedd0c1 12bbebe6-58d6-4636-95bb-3217ef867c1a | Select-String 'Current AC Power Setting Index').ToString()
    if ($wifiPwr -match '0x00000000') {
        Write-Status 'OK' "Wi-Fi AC Power Saving Mode: Maximum Performance"
    } else {
        Write-Status 'WARN' "Wi-Fi AC Power Saving Mode is NOT set to Maximum Performance (can cause ping spikes)"
    }
} else {
    Write-Status 'WARN' "No active physical network adapter detected."
}

$tcpPorts = (netsh int ipv4 show dynamicport tcp | Select-String 'Number of Ports').ToString().Split(':')[-1].Trim()
$udpPorts = (netsh int ipv4 show dynamicport udp | Select-String 'Number of Ports').ToString().Split(':')[-1].Trim()
$doMode   = (Get-ItemProperty 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\DeliveryOptimization').DODownloadMode
Write-Status $(if ([int]$tcpPorts -ge 30000 -and [int]$udpPorts -ge 30000) { 'OK' } else { 'WARN' }) ("IPv4 Dynamic Port Range: TCP={0}, UDP={1} (recommended: 49151)" -f $tcpPorts, $udpPorts)
Write-Status $(if ($doMode -eq 0 -or $doMode -eq 99) { 'OK' } else { 'WARN' }) ("Windows Update P2P (Delivery Optimization): {0} (0 or 99=No P2P)" -f $(if ($null -ne $doMode) { $doMode } else { 'Default/On' }))

# 5. Windows Kernel, Gaming & Graphics Tweaks
Write-Section "5. WINDOWS GAMING, KERNEL & GRAPHICS SETTINGS"
$hags = (Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Control\GraphicsDrivers').HwSchMode
$vrr  = (Get-ItemProperty 'HKCU:\Software\Microsoft\DirectX\UserGpuPreferences').DirectXUserGlobalSettings
$fth  = (Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\FTH').Enabled
$mmcss = Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Multimedia\SystemProfile'
$gameDvr = (Get-ItemProperty 'HKCU:\System\GameConfigStore').GameDVR_Enabled
$fastStart = (Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager\Power').HiberbootEnabled

Write-Status $(if ($hags -eq 2) { 'OK' } else { 'WARN' }) ("HAGS (HwSchMode): {0} (2=On [needed for Frame Gen], 1=Off)" -f $hags)
Write-Status $(if ($vrr -match 'SwapEffectUpgradeEnable=1') { 'OK' } else { 'WARN' }) ("Windowed Game Optimizations & VRR: {0}" -f $(if ($vrr) { $vrr } else { 'Default' }))
Write-Status $(if ($fth -eq 0) { 'OK' } else { 'WARN' }) ("Fault Tolerant Heap (FTH): {0} (0=Off [recommended])" -f $fth)
Write-Status $(if ($mmcss.SystemResponsiveness -le 10) { 'OK' } else { 'WARN' }) ("MMCSS SystemResponsiveness: {0}% | NetworkThrottlingIndex: 0x{1:X}" -f $mmcss.SystemResponsiveness, ([uint32]$mmcss.NetworkThrottlingIndex))
Write-Status $(if ($gameDvr -eq 0) { 'OK' } else { 'WARN' }) ("Game DVR Background Capture: {0} (0=Off [recommended])" -f $gameDvr)
Write-Status $(if ($fastStart -eq 0) { 'OK' } else { 'WARN' }) ("Windows Fast Startup: {0} (0=Off [cleaner boot])" -f $fastStart)

# 6. Live NVIDIA Audit (Adapts to G-SYNC ON vs Fixed-Refresh / No G-SYNC!)
if ($gpu.Name -match 'NVIDIA' -and (Test-Path "$env:WINDIR\System32\nvapi64.dll")) {
    Write-Section "6. NVIDIA GLOBAL 3D LOW-LATENCY AUDIT"
    try {
        $nvCode = @"
using System;
using System.Runtime.InteropServices;
public class NvDrsAudit2 {
    [DllImport("nvapi64.dll", EntryPoint = "nvapi_QueryInterface", CallingConvention = CallingConvention.Cdecl)]
    private static extern IntPtr QI(uint id);
    [UnmanagedFunctionPointer(CallingConvention.Cdecl)] private delegate int D_Init();
    [UnmanagedFunctionPointer(CallingConvention.Cdecl)] private delegate int D_Create(out IntPtr s);
    [UnmanagedFunctionPointer(CallingConvention.Cdecl)] private delegate int D_Load(IntPtr s);
    [UnmanagedFunctionPointer(CallingConvention.Cdecl)] private delegate int D_Base(IntPtr s, out IntPtr p);
    [UnmanagedFunctionPointer(CallingConvention.Cdecl)] private delegate int D_Get(IntPtr s, IntPtr p, uint id, ref S set);
    [UnmanagedFunctionPointer(CallingConvention.Cdecl)] private delegate int D_Destroy(IntPtr s);
    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
    public struct S {
        public uint ver;
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 2048)] public string name;
        public uint id, type, loc, isPre, preValid, preVal;
        [MarshalAs(UnmanagedType.ByValArray, SizeConst = 4096)] public byte[] pad1;
        public uint curVal;
        [MarshalAs(UnmanagedType.ByValArray, SizeConst = 4096)] public byte[] pad2;
    }
    private static T G<T>(uint id) { return Marshal.GetDelegateForFunctionPointer<T>(QI(id)); }
    public static long ReadSetting(uint settingId) {
        if (G<D_Init>(0x0150E828)() != 0) return -999;
        IntPtr s, p;
        if (G<D_Create>(0x0694D52E)(out s) != 0) return -999;
        G<D_Load>(0x375DBD6B)(s);
        G<D_Base>(0xDA8466A0)(s, out p);
        var st = new S { ver = (uint)(Marshal.SizeOf(typeof(S)) | (1 << 16)), pad1 = new byte[4096], pad2 = new byte[4096] };
        int rc = G<D_Get>(0x73BF8338)(s, p, settingId, ref st);
        G<D_Destroy>(0xDAD9CFF8)(s);
        return rc == 0 ? (long)st.curVal : -1;
    }
}
"@
        if (-not ('NvDrsAudit2' -as [type])) { Add-Type -TypeDefinition $nvCode }
        $vsync = [NvDrsAudit2]::ReadSetting(0x00A879CF)
        $fps   = [NvDrsAudit2]::ReadSetting(0x10835002)
        $llm   = [NvDrsAudit2]::ReadSetting(0x007BA09E)
        $pwr   = [NvDrsAudit2]::ReadSetting(0x1057EB71)
        $gsync = [NvDrsAudit2]::ReadSetting(0x1194F158)
        $hasGsync = ($gsync -eq 1)

        $hz = if ($gpu.MaxRefreshRate -ge 60) { [int]$gpu.MaxRefreshRate } else { [int]$gpu.CurrentRefreshRate }
        $recCap = if ($hz -ge 60) { [math]::Floor($hz - ($hz * $hz / 3600.0)) } else { 0 }

        if ($hasGsync) {
            Write-Status 'OK'   "Mode detected         : G-SYNC / VRR Enabled"
            Write-Status $(if ($vsync -eq 0x47814940) { 'OK' } else { 'WARN' }) ("Global V-Sync         : {0} (With G-SYNC: Force On + V-Sync Off in games)" -f $(if ($vsync -eq 0x47814940) { 'Force On' } elseif ($vsync -eq 0x08416747) { 'Force Off' } else { 'Default' }))
            Write-Status $(if ($fps -gt 0 -and $fps -lt $hz) { 'OK' } else { 'WARN' }) ("Max Frame Rate        : {0} FPS (With G-SYNC @ {1} Hz: cap ~{2} FPS)" -f $(if ($fps -gt 0) { $fps } else { 'Uncapped' }), $hz, $recCap)
        } else {
            Write-Status 'OK'   "Mode detected         : Fixed Refresh (No G-SYNC)"
            Write-Status $(if ($vsync -ne 0x47814940) { 'OK' } else { 'WARN' }) ("Global V-Sync         : {0} (Without G-SYNC: keep Off / App Controlled for low lag)" -f $(if ($vsync -eq 0x47814940) { 'Force On' } elseif ($vsync -eq 0x08416747) { 'Force Off' } else { 'Default/Off' }))
        }
        Write-Status $(if ($llm -eq 1) { 'OK' } else { 'WARN' }) ("Low Latency Mode      : {0} (Recommended: On [1])" -f $(if ($llm -ge 0) { $llm } else { 'Default/Off' }))
        Write-Status $(if ($pwr -eq 1) { 'OK' } else { 'WARN' }) ("Power Management      : {0} (Recommended: Prefer Max Performance)" -f $(if ($pwr -eq 1) { 'Prefer Max Performance' } else { 'Normal / Default' }))
    } catch {
        Write-Status 'WARN' "Could not query NVAPI global profile."
    }
}

# 7. Defender Exclusions, Overlay DLLs & Vulkan Layers
Write-Section "7. DEFENDER EXCLUSIONS, OVERLAY HOOKS & VULKAN LAYERS"
$excl = (Get-MpPreference).ExclusionPath
if ($excl -and $excl.Count -gt 0) {
    Write-Status 'OK' ("Windows Defender excluded paths: {0} configured" -f $excl.Count)
} else {
    Write-Status 'WARN' "No Windows Defender game folder exclusions found."
}

function Test-DllAclBlocked($FilePath) {
    if (-not (Test-Path -LiteralPath $FilePath)) { return $true }
    try {
        $evSid = New-Object System.Security.Principal.SecurityIdentifier('S-1-1-0')
        $acl = Get-Acl -LiteralPath $FilePath -ErrorAction Stop
        $deny = $acl.Access | Where-Object {
            $_.AccessControlType -eq 'Deny' -and
            $_.IdentityReference.Translate([System.Security.Principal.SecurityIdentifier]) -eq $evSid
        }
        return ($null -ne $deny)
    } catch { return $false }
}

$activeHooks = @()
foreach ($p in @(
    'C:\Program Files (x86)\Steam\GameOverlayRenderer64.dll',
    'C:\Program Files (x86)\Steam\VkLayer_steam_fossilize64.dll',
    "$env:WINDIR\System32\nvspcap64.dll",
    "$env:WINDIR\System32\amddvr64.dll",
    'C:\Program Files\Electronic Arts\EA Desktop\EA Desktop\IGO64.dll',
    'C:\Program Files (x86)\Ubisoft\Ubisoft Game Launcher\overlay64.dll',
    'C:\Program Files (x86)\Overwolf\OWClient.dll'
)) {
    if ((Test-Path -LiteralPath $p) -and -not (Test-DllAclBlocked $p)) { $activeHooks += (Split-Path $p -Leaf) }
}
foreach ($df in @('Discord','DiscordPTB','DiscordCanary','DiscordDevelopment')) {
    $db = Join-Path $env:LOCALAPPDATA $df
    if (Test-Path $db) {
        $dDll = Get-ChildItem $db -Filter 'DiscordHook*.dll' -Recurse -File -ErrorAction SilentlyContinue | Select-Object -First 1
        if ($dDll -and -not (Test-DllAclBlocked $dDll.FullName)) { $activeHooks += "$df Hook" }
    }
}
if ($activeHooks.Count -gt 0) {
    Write-Status 'WARN' ("Unblocked overlay DLL hooks: {0}" -f ($activeHooks -join ', '))
} else {
    Write-Status 'OK' "All checked third-party overlay DLL hooks are blocked."
}

$brokenVk = 0; $overlayVk = 0
$vkPat = 'SteamOverlayVulkanLayer|SteamFossilizeVulkanLayer|EOSOverlayVkLayer|Discord.*Vulkan|Overwolf|obs-vulkan|cfx_osd_vklayer|RTSSVkLayer|GalaxyOverlay|galaxy_overlay|IGO|Ubisoft|SteelSeries|Medal|bdcamvk|Mirillis|Razer|Precision X1'
foreach ($vkKey in @(
    'HKLM:\SOFTWARE\Khronos\Vulkan\ImplicitLayers',
    'HKLM:\SOFTWARE\WOW6432Node\Khronos\Vulkan\ImplicitLayers',
    'HKCU:\SOFTWARE\Khronos\Vulkan\ImplicitLayers',
    'HKCU:\SOFTWARE\WOW6432Node\Khronos\Vulkan\ImplicitLayers'
)) {
    if (Test-Path $vkKey) {
        foreach ($p in (Get-Item $vkKey).Property) {
            if ((Get-ItemProperty $vkKey).$p -eq 0) {
                if (-not (Test-Path $p)) { $brokenVk++ }
                elseif ($p -match $vkPat) { $overlayVk++ }
            }
        }
    }
}
Write-Status $(if ($brokenVk -eq 0 -and $overlayVk -eq 0) { 'OK' } else { 'WARN' }) ("Vulkan Implicit Layers (HKLM+HKCU): {0} overlay layer(s) active, {1} broken manifest(s)" -f $overlayVk, $brokenVk)

# 8. Mouse, USB/HID, PCIe MSI-Mode & Storage I/O
Write-Section "8. MOUSE, USB/HID, PCIe MSI-MODE & STORAGE I/O"
$mSpeed = (Get-ItemProperty 'HKCU:\Control Panel\Mouse').MouseSpeed
Write-Status $(if ($mSpeed -eq '0') { 'OK' } else { 'WARN' }) ("Mouse Enhance Pointer Precision: {0} (0=Off [1:1 gaming], 1=On)" -f $mSpeed)

if (-not $isLaptop) {
    $usbSleepCount = (Get-CimInstance -Namespace root\wmi -ClassName MSPower_DeviceEnable | Where-Object { $_.Enable -eq $true -and $_.InstanceName -match '^USB\\(ROOT_HUB|VID_)' }).Count
    $epmCount = (Get-PnpDevice -PresentOnly | Where-Object { $_.InstanceId -match '^USB\\VID_' } | Where-Object {
        (Get-ItemProperty "HKLM:\SYSTEM\CurrentControlSet\Enum\$($_.InstanceId)\Device Parameters" -Name 'EnhancedPowerManagementEnabled' -ErrorAction SilentlyContinue).EnhancedPowerManagementEnabled -eq 1
    }).Count
    Write-Status $(if ($usbSleepCount -eq 0 -and $epmCount -eq 0) { 'OK' } else { 'WARN' }) ("USB/HID Power-Saving (Desktop): {0} hub/device sleep flag(s), {1} HID EnhancedPowerMgmt active" -f $usbSleepCount, $epmCount)
}

$msiOff = @(Get-PnpDevice -PresentOnly | Where-Object { $_.InstanceId -match '^PCI\\' -and $_.Class -in 'Display','USB','Net','SCSIAdapter' } | Where-Object {
    $mp = "HKLM:\SYSTEM\CurrentControlSet\Enum\$($_.InstanceId)\Device Parameters\Interrupt Management\MessageSignaledInterruptProperties"
    (Test-Path $mp) -and ((Get-ItemProperty $mp -Name 'MSISupported' -ErrorAction SilentlyContinue).MSISupported -eq 0)
})
Write-Status $(if ($msiOff.Count -eq 0) { 'OK' } else { 'WARN' }) ("PCIe MSI Mode (GPU/USB/NIC/NVMe): {0}" -f $(if ($msiOff.Count -eq 0) { 'All Enabled' } else { "$($msiOff.Count) device(s) using legacy IRQ" }))

$laText = (fsutil behavior query DisableLastAccess) -join ' '
$laOk = ($laText -match 'DisableLastAccess\s*=\s*[13]')
Write-Status $(if ($laOk) { 'OK' } else { 'WARN' }) ("NTFS Last-Access Writes: {0}" -f $(if ($laOk) { 'Disabled (optimal for SSDs)' } else { 'Enabled (extra SSD writes on reads)' }))

# 9. Recent Event Log Red Flags (Last 7 Days)
Write-Section "9. RECENT EVENT LOG RED FLAGS (Last 7 Days)"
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

# 10. Ping Stability Test
Write-Section "10. PING STABILITY TEST (10 packets to 1.1.1.1)"
ping -n 10 1.1.1.1 | Select-String -Pattern 'Lost|Minimum' | ForEach-Object { Write-Host ("  " + $_.Line.Trim()) }

Write-Host "`nDiagnostics complete." -ForegroundColor Cyan
if (-not $NoPause) { Read-Host "Press Enter to close" }
