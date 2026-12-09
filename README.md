# Windows Gaming & Low-Latency Auto-Optimizer

Safe, **100% reversible** scripts that optimize any default Windows 10/11 PC for gaming (Desktop or Laptop, Ethernet or Wi-Fi, NVIDIA / AMD / Intel, G-SYNC / FreeSync or regular monitor).

---

## How to Use (3 Minutes)

1. **Double-click `1-Diagnose-PC.cmd`** — checks your PC for lag, stutter, overlay hooks, and ping issues (read-only).
2. **Double-click `2-Auto-Optimize.cmd`** — asks for Admin, saves a rollback snapshot (`backup-state.json`), and applies all optimizations automatically.
3. **Reboot**, then run `1-Diagnose-PC.cmd` again to verify everything is `[OK]`.

* **Want to keep Steam, Discord, or NVIDIA overlay?** Run `powershell -ExecutionPolicy Bypass -File .\scripts\02-Apply-Optimizations.ps1 -Auto -KeepSteamOverlay -KeepDiscordOverlay -KeepNvidiaOverlay`
* **Want to undo everything?** Double-click **`3-Revert-All.cmd`** — restores every registry value, overlay DLL, Vulkan layer, NIC setting, service, and Defender exclusion.

---

## What It Optimizes Automatically

* **Overlay Hook & Vulkan Layer Blocker (Universal, Auto-Guard 60s After Sign-In):** Blocks overlay/capture DLLs at the Windows NTFS permission level (*Deny Read & Execute* — zero files edited, renamed, or deleted) and disables overlay Vulkan layers (HKLM + HKCU) across **Steam (+ Fossilize), Discord, NVIDIA (`nvspcap`), AMD (`amddvr`), Epic EOS, EA App/Origin, Ubisoft Connect, GOG Galaxy, Overwolf, SteelSeries Moments, Medal.tv, RTSS/CapFrameX, OBS, and Xbox Game Bar/DVR**. Registers a silent task (`PCGamingOpt-OverlayGuard`) that runs **60 seconds after sign-in** so launcher updates can't re-enable hooks.
* **Network & Ping:** Disables Ethernet power-saving (`EEE`, `Green Ethernet`, `Power Saving Mode`, `Gigabit Lite`, `DMA Coalescing`, `SIPS`) or sets Wi-Fi AC power to *Maximum Performance*, disables Windows Update P2P uploads, expands TCP/UDP ports to `49,151`, and turns off `NetworkThrottlingIndex`.
* **Windows Gaming, Browser & Kernel:** Turns off and clears existing Fault Tolerant Heap (FTH) entries, lowers Steam WebHelper GPU/CPU overhead (Store & Chat keep working), stops Edge background mode & startup boost (keeps Secure DNS), turns off Windows Fast Startup, Dynamic Lighting, Explorer preload, startup delay & background Store apps; enables Game Mode, Optimizations for Windowed Games, VRR, Long Paths, MMCSS high game priority (`10%`), and AC-only desktop PCIe ASPM / USB Selective Suspend / USB 3 LPM Off (preserves laptop battery savings & Ryzen X3D core parking).
* **Mouse, USB, Audio & Storage I/O:** Turns off *Enhance Pointer Precision* (mouse acceleration) and mid-game StickyKeys/FilterKeys popups; on desktops disables USB Root Hub & HID device sleep (`EnhancedPowerManagementEnabled` + *Allow computer to turn off device*) and HD Audio codec idle sleep; ensures PCIe MSI Mode on GPU/USB/NIC/NVMe; disables NTFS Last-Access timestamp writes on SSD reads and ensures TRIM is active.
* **Games & Caches:** Auto-detects Steam/game folders across all drives for Windows Defender exclusions, disables `DiagTrack` service + ETW boot logger, disables HyperX NGENUITY's high-CPU auto-start if installed, and cleans `%TEMP%` + NVIDIA/AMD/Intel/DirectX shader caches.
* **Never touches:** Anti-cheats (Vanguard, FACEIT, EAC), Windows Update, HAGS on modern GPUs, or AI apps.

---

## Manual GPU & Monitor Settings (2 Minutes)

### With **G-SYNC** or **FreeSync**
* **Windows:** Enable *Optimizations for windowed games*, *HAGS* (RTX 40/50 / RX 7000+ Frame Gen), and *Variable refresh rate*.
* **GPU Panel (NVIDIA / AMD):** Turn **G-SYNC / FreeSync ON** (Fullscreen + Windowed), **V-Sync ON globally** *(and **OFF inside games**)*, **Low Latency Mode = On** *(NVIDIA)* or **Anti-Lag = On** *(AMD)*, **Shader Cache = 10 GB / Unlimited**.
* **Cap FPS below refresh rate:** `144 Hz → 138` · `165 Hz → 157` · `180 Hz → 171` · `240 Hz → 224` · `360 Hz → 324`.

### Without G-SYNC / FreeSync (Regular Monitor)
* **Windows:** Enable *Optimizations for windowed games* and *HAGS* (RTX 20+ / RX 6000+).
* **GPU Panel:** Keep **V-Sync OFF** everywhere for lowest input lag (only enable if screen tearing bothers you).
* **In Games:** Enable **NVIDIA Reflex** / **AMD Anti-Lag** and cap FPS to a stable value your PC holds cleanly.
