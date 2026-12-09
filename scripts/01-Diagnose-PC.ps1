param([switch]$NoPause)

<#
.SYNOPSIS
    Read-only Windows 10/11 gaming & low-latency health check.
.DESCRIPTION
    Audits hardware, SSD free space, top CPU processes, Ethernet power-saving, ephemeral ports,
    Windows kernel/gaming tweaks (FTH, MMCSS, Game DVR, HAGS, VRR, Dynamic Lighting),
    live NVIDIA 3D/G-SYNC low-latency settings, Windows Defender game exclusions,
    Vulkan implicit layers, recent Event Log red flags, and ping jitter.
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
        Write-Status 'WARN' ("Unused Wi-Fi adapter '{0}' is enabled but disconnected (disable if using Ethernet)." -f $wifi.Name)
    } else {
        Write-Status 'OK' ("Wi-Fi adapter '{0}': {1}" -f $wifi.Name, $wifi.Status)
    }
}

$tcpPorts = (netsh int ipv4 show dynamicport tcp | Select-String 'Number of Ports').ToString().Split(':')[-1].Trim()
$udpPorts = (netsh int ipv4 show dynamicport udp | Select-String 'Number of Ports').ToString().Split(':')[-1].Trim()
$portLvl = if ([int]$tcpPorts -ge 30000 -and [int]$udpPorts -ge 30000) { 'OK' } else { 'WARN' }
Write-Status $portLvl ("IPv4 Dynamic Port Range: TCP={0}, UDP={1} (default=16384, recommended=49151)" -f $tcpPorts, $udpPorts)

# 5. Windows Kernel, Gaming & Graphics Tweaks
Write-Section "5. WINDOWS KERNEL, GAMING & GRAPHICS SETTINGS"
$hags = (Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Control\GraphicsDrivers').HwSchMode
$vrr  = (Get-ItemProperty 'HKCU:\Software\Microsoft\DirectX\UserGpuPreferences').DirectXUserGlobalSettings
$fth  = (Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\FTH').Enabled
$mmcss = Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Multimedia\SystemProfile'
$gameDvr = (Get-ItemProperty 'HKCU:\System\GameConfigStore').GameDVR_Enabled
$fastStart = (Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager\Power').HiberbootEnabled
$dynLight = (Get-ItemProperty 'HKCU:\Software\Microsoft\Lighting').AmbientLightingEnabled

Write-Status $(if ($hags -eq 2) { 'OK' } else { 'WARN' }) ("HAGS (HwSchMode): {0} (2=On [needed for RTX 40/50 Frame Gen], 1=Off)" -f $hags)
Write-Status $(if ($vrr -match 'SwapEffectUpgradeEnable=1') { 'OK' } else { 'WARN' }) ("Windowed Game Opt & VRR: {0}" -f $vrr)
Write-Status $(if ($fth -eq 0) { 'OK' } else { 'WARN' }) ("Fault Tolerant Heap (FTH): {0} (0=Off [recommended], 1=On)" -f $fth)
Write-Status $(if ($mmcss.SystemResponsiveness -le 10) { 'OK' } else { 'WARN' }) ("MMCSS SystemResponsiveness: {0}% | NetworkThrottlingIndex: 0x{1:X}" -f $mmcss.SystemResponsiveness, ([uint32]$mmcss.NetworkThrottlingIndex))
Write-Status $(if ($gameDvr -eq 0) { 'OK' } else { 'WARN' }) ("Game DVR Background Capture: {0} (0=Off [recommended])" -f $gameDvr)
Write-Status $(if ($fastStart -eq 0) { 'OK' } else { 'WARN' }) ("Windows Fast Startup: {0} (0=Off [cleaner boot])" -f $fastStart)
if ($null -ne $dynLight) {
    Write-Status $(if ($dynLight -eq 0) { 'OK' } else { 'WARN' }) ("Windows 11 Dynamic Lighting: {0} (0=Off)" -f $dynLight)
}

# 6. Live NVIDIA Global 3D Low-Latency Audit (read-only via nvapi64.dll)
if ($gpu.Name -match 'NVIDIA' -and (Test-Path "$env:WINDIR\System32\nvapi64.dll")) {
    Write-Section "6. NVIDIA GLOBAL 3D / G-SYNC LOW-LATENCY AUDIT"
    try {
        $nvCode = @"
using System;
using System.Runtime.InteropServices;
public class NvDrsAudit {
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
        if (-not ('NvDrsAudit' -as [type])) { Add-Type -TypeDefinition $nvCode }
        $vsync = [NvDrsAudit]::ReadSetting(0x00A879CF)
        $fps   = [NvDrsAudit]::ReadSetting(0x10835002)
        $llm   = [NvDrsAudit]::ReadSetting(0x007BA09E)
        $pwr   = [NvDrsAudit]::ReadSetting(0x1057EB71)
        $gsync = [NvDrsAudit]::ReadSetting(0x1194F158)

        $hz = if ($gpu.MaxRefreshRate -ge 60) { [int]$gpu.MaxRefreshRate } else { [int]$gpu.CurrentRefreshRate }
        $recCap = if ($hz -ge 60) { [math]::Floor($hz - ($hz * $hz / 3600.0)) } else { 0 }

        Write-Status $(if ($gsync -eq 1) { 'OK' } else { 'WARN' }) ("G-SYNC / Monitor Tech : {0} (1=G-SYNC Enabled)" -f $(if ($gsync -ge 0) { $gsync } else { 'Default' }))
        Write-Status $(if ($vsync -eq 0x47814940) { 'OK' } else { 'WARN' }) ("Global V-Sync         : {0} (Recommended: Force On + Off in games)" -f $(if ($vsync -eq 0x47814940) { 'Force On' } elseif ($vsync -eq 0x08416747) { 'Force Off' } else { 'App Controlled / Default' }))
        Write-Status $(if ($fps -gt 0 -and $fps -lt $hz) { 'OK' } else { 'WARN' }) ("Max Frame Rate        : {0} FPS (Recommended for {1} Hz: ~{2} FPS)" -f $(if ($fps -gt 0) { $fps } else { 'Uncapped' }), $hz, $recCap)
        Write-Status $(if ($llm -eq 1) { 'OK' } else { 'WARN' }) ("Low Latency Mode      : {0} (Recommended: On [1])" -f $(if ($llm -ge 0) { $llm } else { 'Default/Off' }))
        Write-Status $(if ($pwr -eq 1) { 'OK' } else { 'WARN' }) ("Power Management      : {0} (1=Prefer Max Performance)" -f $(if ($pwr -eq 1) { 'Prefer Max Performance' } else { 'Normal / Default' }))
    } catch {
        Write-Status 'WARN' "Could not query NVAPI global profile."
    }
}

# 7. Defender Exclusions & Vulkan Layers
Write-Section "7. DEFENDER GAME EXCLUSIONS & VULKAN LAYERS"
$excl = (Get-MpPreference).ExclusionPath
if ($excl -and $excl.Count -gt 0) {
    Write-Status 'OK' ("Windows Defender excluded paths: {0} configured" -f $excl.Count)
} else {
    Write-Status 'WARN' "No Windows Defender folder exclusions found (real-time scan hits game files)."
}

$brokenVk = 0; $activeVk = 0
foreach ($vkKey in @('HKLM:\SOFTWARE\Khronos\Vulkan\ImplicitLayers', 'HKLM:\SOFTWARE\WOW6432Node\Khronos\Vulkan\ImplicitLayers')) {
    if (Test-Path $vkKey) {
        $props = (Get-Item $vkKey).Property
        foreach ($p in $props) {
            $val = (Get-ItemProperty $vkKey).$p
            if ($val -eq 0) {
                if (-not (Test-Path $p)) { $brokenVk++ } else { $activeVk++ }
            }
        }
    }
}
Write-Status $(if ($brokenVk -eq 0) { 'OK' } else { 'WARN' }) ("Vulkan Implicit Layers: {0} active, {1} broken/missing manifest(s)" -f $activeVk, $brokenVk)

# 8. Recent Event Log Red Flags (Last 7 Days)
Write-Section "8. RECENT EVENT LOG RED FLAGS (Last 7 Days)"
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

# 9. Quick Ping Stability Test
Write-Section "9. PING STABILITY TEST (10 packets to 1.1.1.1)"
$pingOut = ping -n 10 1.1.1.1 | Select-String -Pattern 'Lost|Minimum'
$pingOut | ForEach-Object { Write-Host ("  " + $_.Line.Trim()) }

Write-Host "`nDiagnostics complete." -ForegroundColor Cyan
if (-not $NoPause) { Read-Host "Press Enter to close" }
