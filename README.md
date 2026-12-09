# Windows 11 PC Gaming & Low-Latency Optimization Guide

A practical, 100% reversible checklist and script pack to eliminate game freezes, micro-stutters, ping spikes, and general Windows sluggishness — **no AI agent or sketchy registry tweakers required**.

---

## Quick Start (10 Minutes)

1. **Run the read-only health check** (no Admin needed) to spot bottlenecks:
   ```powershell
   powershell -ExecutionPolicy Bypass -File .\scripts\01-Diagnose-PC.ps1
   ```
2. **Apply the safe network, port, and cache fixes** (open **PowerShell as Administrator**):
   ```powershell
   powershell -ExecutionPolicy Bypass -File .\scripts\02-Apply-Optimizations.ps1
   ```
3. **Run [ZeroHook](https://github.com/GS-ZeroHook/ZeroHook)** to block overlay DLL hooks, vendor bloat, and add Defender exclusions for your games (see Step 3 below).
4. **Verify your NVIDIA / G-SYNC & Windows Graphics settings** (Step 4 below).
5. **Reboot** and re-run `01-Diagnose-PC.ps1` to confirm everything is clean.

> Want to undo script changes? Run `.\scripts\03-Revert-Optimizations.ps1` as Administrator.

---

## Step 1: Diagnose Before Tweaking

Run `scripts/01-Diagnose-PC.ps1`. It checks and flags:
* **NVMe/SSD Free Space** — warns if any drive is below **15% free** (low free space collapses dynamic SLC write cache and causes 1–5s freezes even on DRAM-equipped drives like WD SN850X / Samsung 990 Pro).
* **CPU-Hogging Background Apps** — catches notorious polling bugs (e.g., HyperX NGENUITY, RGB/peripheral suites).
* **Windows Event Log Errors (last 7 days)** — flags GPU driver resets (`nvlddmkm 153` / `amdwddmg`), NIC hardware I/O errors (`rt25cx21`, `e2f`), TCP/UDP ephemeral port exhaustion (`Tcpip 4231` / `4266`), and disk/shadow-copy errors (`Volsnap 36`).
* **Network Adapter Power Saving & Ping Jitter** — checks for `Green Ethernet`, `Power Saving Mode`, `Gigabit Lite`, `EEE`, and runs a quick ping stability test to your router and `1.1.1.1`.
* **Windows Graphics Settings** — checks HAGS, VRR, and Optimizations for Windowed Games.

---

## Step 2: Safe System & Network Script (`02-Apply-Optimizations.ps1`)

Run as Administrator. It automatically detects your active Ethernet adapter and applies:
1. **Ethernet NIC Power-Saving Off** — disables `Energy-Efficient Ethernet`, `Green Ethernet`, `Power Saving Mode`, `Gigabit Lite`, and Windows device power-off. Fixes Realtek 2.5GbE (`RTL8125`) micro-disconnects, Hardware I/O errors, and in-game ping spikes.
2. **Optional Unused Wi-Fi Disable** — if you play on Ethernet and Wi-Fi is disconnected, disables the unused Wi-Fi adapter so its driver can't crash/poll in the background.
3. **Expanded TCP & UDP Ephemeral Port Range** — increases IPv4 dynamic ports from `16,384` to **`49,151`** (`16384–65535`), preventing `Tcpip 4231` / `4266` port exhaustion during heavy multiplayer / P2P / browser sessions.
4. **Optional Safe Cache Cleanup** — clears `%TEMP%`, NVIDIA `DXCache`, and Windows `D3DSCache` (bloated 20+ GB shader caches often cause stutters; fresh shaders rebuild automatically on first match).

---

## Step 3: Block Overlay Hooks & Bloat with ZeroHook

[ZeroHook](https://github.com/GS-ZeroHook/ZeroHook) is an open-source, 100% reversible PowerShell tool (no background tray icon/service) that blocks third-party overlay DLLs, Vulkan implicit layers, telemetry, and RGB/vendor bloat.

**Download & launch latest release (PowerShell):**
```powershell
$dir = "$env:USERPROFILE\Tools\ZeroHook"
New-Item -ItemType Directory -Path $dir -Force | Out-Null
curl.exe -fsSLo "$dir\ZeroHook.exe" "https://github.com/GS-ZeroHook/ZeroHook/releases/latest/download/ZeroHook.exe"
Start-Process "$dir\ZeroHook.exe"
```

**Recommended settings inside ZeroHook:**
1. **In the `Block:` row:**
   * Keep **Steam Fossilize**, **Telemetry**, **Windows extras**, and **Game Bar background** ticked.
   * **Untick `AI services`** if you use local AI desktop apps (Claude, OpenAI Codex, etc.).
   * **Untick `Steam web helper`** if you use Steam Store/Friends/Chat inside Steam.
   * Keep **`NVIDIA telemetry`** unticked if you want the NVIDIA App to open normally.
2. **In the `More:` row:**
   * **Windows tweaks** → enable:
     * *Fault Tolerant Heap (FTH) off*
     * *PCI network adapter (NIC) power-saving off*
     * *USB Selective Suspend & PCIe ASPM off*
     * *MMCSS background CPU reserve (`20% -> 10%`)*
   * **Game launchers** → disable auto-start for launchers you don't need at boot (Battle.net, EA App, Epic, Riot Client, etc.).
   * **RGB protector** *(optional)* → lets RGB software apply your lighting at login, then closes it so it doesn't poll CPU while gaming.
3. Click **`Block Everything`** — in the Exclusions popup, keep only overlays you actively use.
4. Open the **`Defender Exclusions`** tab → add your game library folders (e.g., `C:\Program Files (x86)\Steam\steamapps\common`, `D:\SteamLibrary\steamapps\common`).

---

## Step 4: Optimal NVIDIA, G-SYNC & Windows Graphics Settings

### Windows Settings (`System → Display → Graphics → Default / Advanced graphics settings`)
* **Optimizations for windowed games:** `ON` *(enables low-latency flip model in borderless windowed games)*
* **Hardware-accelerated GPU scheduling (HAGS):** `ON` *(required for RTX 40/50 DLSS Frame Generation)*
* **Variable refresh rate:** `ON` *(lets Windows 11 engage G-SYNC in borderless games)*

### NVIDIA Control Panel / NVIDIA App (Global 3D Settings)
| Setting | Recommended Value | Why |
| :--- | :--- | :--- |
| **G-SYNC** *(Set up G-SYNC)* | **Enable for windowed and full screen mode** | Works seamlessly in both Fullscreen & Borderless |
| **Vertical Sync (Global)** | **On** *(and set V-Sync **OFF** inside every game)* | Prevents tearing without V-Sync latency when paired with an FPS cap |
| **Max Frame Rate** | **Reflex-equivalent cap** *(see table below)* | Keeps FPS inside the G-SYNC window with zero V-Sync back-pressure |
| **Low Latency Mode** | **On** | Lower input lag without the 1% low stutter *Ultra* can cause in CPU-bound games (in-game NVIDIA Reflex overrides this automatically) |
| **Power Management Mode** | **Prefer Maximum Performance** | Prevents mid-game GPU clock drops |
| **Shader Cache Size** | **10 GB** (or **Unlimited**) | Prevents large games from evicting each other's compiled shaders |
| **NVIDIA Overlay / ShadowPlay** | **Off** *(unless you actively record clips)* | Eliminates overlay hook overhead |

**Optimal G-SYNC Max Frame Rate Cap (`RefreshRate - RefreshRate² / 3600`):**
* **144 Hz** → `138 FPS`
* **165 Hz** → `157 FPS`
* **180 Hz** → `171 FPS`
* **240 Hz** → `224 FPS`
* **360 Hz** → `324 FPS`

---

## Step 5: Daily Hygiene Checklist

* **Keep NVMe SSDs ≥ 15% free** — even high-end DRAM SSDs use free space for their dynamic SLC write cache.
* **Watch peripheral software** — save DPI/lighting to onboard mouse/keyboard memory and disable auto-start for heavy apps (HyperX NGENUITY, Armoury Crate, iCUE, etc.).
* **Disable P2P / seeding in game launchers** (Wargaming Game Center, Battle.net, etc.) and close VPN apps when gaming to prevent ping spikes and UDP port exhaustion.
* **Wallpaper Engine** — set *Other application fullscreen / maximized* → **Pause** (or **Stop / Free Memory**).
* **Single-CCD Ryzen X3D CPUs (7800X3D / 9800X3D)** — avoid hard-pinning CPU affinity locks in Process Lasso (like blocking Core 0) unless you've benchmarked a specific game; Windows + chipset drivers generally schedule single-CCD chips better on their own.
