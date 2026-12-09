# Windows 11 PC Gaming & Low-Latency Auto-Optimizer

A self-contained, **100% reversible** optimization pack and guide to eliminate game freezes, micro-stutters, ping spikes, and general Windows sluggishness — **no AI agent required**.

Built with double-click `.cmd` launchers + plain, readable PowerShell scripts (instead of an unsigned `.exe`) so it **never triggers Windows SmartScreen or antivirus false positives** when shared with friends.

---

## Quick Start (Double-Click — 5 Minutes)

1. **Double-click `1-Diagnose-PC.cmd`** *(read-only, no Admin needed)*
   * Scans SSD free space, CPU-hogging peripheral apps, Ethernet power-saving, ephemeral ports, Windows kernel/graphics settings, live **NVIDIA G-SYNC / V-Sync / Max FPS** profile, Defender exclusions, broken Vulkan layers, recent GPU/NIC/Disk Event Log errors, and ping stability.
2. **Double-click `2-Auto-Optimize.cmd`** *(asks for Admin via UAC)*
   * Saves an exact rollback snapshot to `backup-state.json`, then automatically applies all safe optimizations below.
   * *(Prefer step-by-step Y/N prompts? Right-click `scripts\02-Apply-Optimizations.ps1` → Run with PowerShell.)*
3. **Reboot your PC**, then double-click **`1-Diagnose-PC.cmd`** again to verify everything is `[OK]`.
4. **Optional:** Check your **NVIDIA Control Panel / G-SYNC** settings (Step 3) and run **ZeroHook** if you also want per-app overlay DLL blocking or RGB Protector (Step 4).

> **Want to undo everything?** Double-click **`3-Revert-All.cmd`** — it reads `backup-state.json` and restores every registry value, NIC setting, service, Defender exclusion, Vulkan layer, and port range to its exact pre-script state.

---

## What `2-Auto-Optimize.cmd` Does Automatically

All tweaks are proven, safe, and **never touch anti-cheats (Vanguard/FACEIT/EAC), Windows Update, HAGS, or AI apps (Claude/Codex)**:

1. **Ethernet NIC Power-Saving Off** — auto-detects your active Ethernet adapter and disables `Energy-Efficient Ethernet`, `Advanced EEE`, `Green Ethernet`, `Power Saving Mode`, `Gigabit Lite`, and device power-off. Fixes Realtek 2.5GbE (`RTL8125`) Hardware I/O errors & in-game ping spikes.
2. **Network Stack & Ephemeral Ports** — expands IPv4 TCP & UDP dynamic ports from `16,384` to **`49,151`** (`16384–65535`, fixes `Tcpip 4231`/`4266` port exhaustion) and disables `NetworkThrottlingIndex`.
3. **Kernel, FTH, MMCSS & Desktop Power Tweaks** *(ZeroHook's best Windows tweaks built in)*:
   * **Fault Tolerant Heap (FTH) → Off** (prevents Windows from silently attaching high-overhead compatibility shims to games after a crash).
   * **MMCSS** → lowers background CPU reserve (`20% → 10%`) and sets `Tasks\Games` GPU/CPU scheduling priority to `High`.
   * **Windows Fast Startup → Off** (clean kernel/driver re-init on boot; keeps Hibernate available).
   * **AC Power Plan** → disables PCIe Link State Power Management (ASPM) and USB Selective Suspend on AC power (leaves laptop battery profiles untouched).
4. **Game Mode, Game DVR & Low-Latency Graphics**:
   * Disables **Game DVR** background capture & **Windows 11 Dynamic Lighting** HID polling.
   * Enables **Game Mode**, **Optimizations for Windowed Games** (flip model), and **Variable Refresh Rate (VRR)** while keeping **HAGS** intact for RTX 40/50 DLSS Frame Generation.
   * Removes Explorer startup app delay (`StartupDelayInMSec = 0`).
5. **Auto-Detected Windows Defender Exclusions** — parses Steam's `libraryfolders.vdf` across all drives plus standard game folders (`Games`, `Riot Games`, `Epic Games`, `XboxGames`) and excludes them from real-time AV scanning while playing.
6. **Broken Vulkan Implicit Layers** — automatically disables missing/broken Vulkan manifest entries (like leftover Epic Online Services layers).
7. **Telemetry & Known High-CPU Bloat** — disables `DiagTrack` & `dmwappushservice`, and detects/disables HyperX NGENUITY's notorious high-CPU auto-start polling bug if present.
8. **Safe Cache Cleanup** — clears bloated `%TEMP%`, `NVIDIA\DXCache`, and `D3DSCache` (fresh shaders rebuild cleanly on first match).

---

## Step 3: Optimal NVIDIA, G-SYNC & Windows Graphics Settings

`1-Diagnose-PC.cmd` automatically audits your live NVIDIA global profile. For the lowest latency + zero tearing:

### Windows Settings (`System → Display → Graphics → Default / Advanced graphics settings`)
* **Optimizations for windowed games:** `ON`
* **Hardware-accelerated GPU scheduling (HAGS):** `ON` *(required for RTX 40/50 DLSS Frame Generation)*
* **Variable refresh rate:** `ON`

### NVIDIA Control Panel / NVIDIA App (Global 3D Settings)
| Setting | Recommended Value | Why |
| :--- | :--- | :--- |
| **G-SYNC** *(Set up G-SYNC)* | **Enable for windowed and full screen mode** | Works in both Fullscreen & Borderless |
| **Vertical Sync (Global)** | **On** *(set V-Sync **OFF** inside every game)* | Tear-free without V-Sync latency when paired with an FPS cap |
| **Max Frame Rate** | **Reflex-equivalent cap** *(see table below)* | Keeps FPS inside the G-SYNC range with zero V-Sync back-pressure |
| **Low Latency Mode** | **On** | Lower input lag without *Ultra*'s 1% low stutter in CPU-bound games (in-game Reflex overrides automatically) |
| **Power Management Mode** | **Prefer Maximum Performance** | Prevents mid-game GPU clock drops |
| **Shader Cache Size** | **10 GB** (or **Unlimited**) | Prevents large games from evicting each other's shaders |
| **NVIDIA Overlay / ShadowPlay** | **Off** *(unless recording clips)* | Eliminates overlay hook overhead |

**Optimal G-SYNC Max Frame Rate (`RefreshRate - RefreshRate² / 3600`):**
`144 Hz → 138` · `165 Hz → 157` · `180 Hz → 171` · `240 Hz → 224` · `360 Hz → 324`

---

## Step 4: Optional Companion Tool — ZeroHook

Our `2-Auto-Optimize.cmd` already covers ZeroHook's core Windows/NIC/Defender/Vulkan/telemetry tweaks. If you also want **live DLL hook inspection**, **per-overlay DLL blocking** (Steam/Discord/SteelSeries/Overwolf), or **RGB Protector** (apply RGB lighting at login then kill the RGB app), grab [ZeroHook](https://github.com/GS-ZeroHook/ZeroHook):

```powershell
$dir = "$env:USERPROFILE\Tools\ZeroHook"
New-Item -ItemType Directory -Path $dir -Force | Out-Null
curl.exe -fsSLo "$dir\ZeroHook.exe" "https://github.com/GS-ZeroHook/ZeroHook/releases/latest/download/ZeroHook.exe"
Start-Process "$dir\ZeroHook.exe"
```
*Tip:* Untick **`AI services`** if you use Claude/Codex desktop apps, untick **`Steam web helper`** if you use Steam Store/Friends inside Steam, and keep **`NVIDIA telemetry`** unticked if you open the NVIDIA App.

---

## Daily Hygiene Reminders

* **Keep NVMe SSDs ≥ 15% free** — even DRAM-equipped drives (SN850X, 990 Pro) need free space for their dynamic SLC write cache.
* **Disable P2P / seeding** in game launchers (Wargaming Game Center, Battle.net) and close VPN apps when gaming.
* **Wallpaper Engine** — set fullscreen/maximized behavior to **Pause** (or **Stop / Free Memory**).
* **Single-CCD Ryzen X3D CPUs (7800X3D / 9800X3D)** — avoid hard CPU affinity locks in Process Lasso (e.g. excluding Core 0).
