# Windows Gaming & Low-Latency Auto-Optimizer

Safe, **100% reversible** scripts that optimize any default Windows 10/11 PC for gaming (Desktop or Laptop, Ethernet or Wi-Fi, NVIDIA / AMD / Intel, G-SYNC / FreeSync or regular monitor).

---

## How to Use (3 Minutes)

1. **Double-click `1-Diagnose-PC.cmd`** — checks your PC for lag, stutter, overlay hooks, and ping issues (read-only).
2. **Double-click `2-Auto-Optimize.cmd`** — asks for Admin, saves a rollback snapshot (`backup-state.json`), and applies all optimizations automatically.
3. **Reboot**, then run `1-Diagnose-PC.cmd` again to verify everything is `[OK]`.

* **Want to keep Steam or Discord overlay?** Run `powershell -ExecutionPolicy Bypass -File .\scripts\02-Apply-Optimizations.ps1 -Auto -KeepSteamOverlay -KeepDiscordOverlay`
* **Want to undo everything?** Double-click **`3-Revert-All.cmd`** — restores every registry value, overlay DLL, Vulkan layer, NIC setting, service, and Defender exclusion.

---

## What It Optimizes Automatically

* **Overlay Hook & Vulkan Layer Blocker (Universal, Auto-Reapplies at Sign-In):** Safely blocks DirectX/OpenGL overlay DLLs and Vulkan implicit layers across **Steam, Discord (all versions), Epic EOS, EA App/Origin, Ubisoft Connect, GOG Galaxy, Overwolf, SteelSeries Moments, Medal.tv, RTSS/CapFrameX, OBS, NVIDIA Overlay, and Xbox Game Bar/DVR** (renames DLLs to `.disabled`, never deletes files), and registers a silent sign-in task (`PCGamingOpt-OverlayGuard`) so launcher updates can't sneak hooks back in.
* **Network & Ping:** Disables Ethernet power-saving (`EEE`, `Green Ethernet`, `Power Saving Mode`, `Gigabit Lite`) or sets Wi-Fi AC power to *Maximum Performance*, disables Windows Update P2P uploads, expands TCP/UDP ports to `49,151`, and turns off `NetworkThrottlingIndex`.
* **Windows Gaming & Kernel:** Turns off Fault Tolerant Heap (FTH), Windows Fast Startup, Dynamic Lighting, background Store apps, and Explorer startup delay; enables Game Mode, Optimizations for Windowed Games, VRR, MMCSS high game priority (`10%` background reserve), and AC-only PCIe ASPM & USB Selective Suspend Off (preserves laptop battery savings & Ryzen X3D core parking).
* **Games & Caches:** Auto-detects Steam/game folders across all drives for Windows Defender exclusions, disables `DiagTrack` telemetry, disables HyperX NGENUITY's high-CPU auto-start if installed, and cleans `%TEMP%` + NVIDIA/AMD/Intel/DirectX shader caches.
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
