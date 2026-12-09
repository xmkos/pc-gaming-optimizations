# Windows Gaming & Low-Latency Auto-Optimizer

Safe, **100% reversible** scripts to optimize any default Windows 10/11 PC for gaming (Desktop or Laptop, Ethernet or Wi-Fi, NVIDIA / AMD / Intel, G-SYNC / FreeSync or regular monitor).

---

## How to Use (3 Minutes)

1. **Double-click `1-Diagnose-PC.cmd`** — checks your PC for lag/stutter/ping causes (read-only).
2. **Double-click `2-Auto-Optimize.cmd`** — asks for Admin, saves a rollback snapshot (`backup-state.json`), and applies all safe optimizations automatically.
3. **Reboot**, then run `1-Diagnose-PC.cmd` again to verify everything is `[OK]`.

* **Want to choose each tweak manually?** Right-click `scripts\02-Apply-Optimizations.ps1` → *Run with PowerShell*.
* **Want to undo everything?** Double-click **`3-Revert-All.cmd`**.

---

## What It Optimizes Automatically

* **Network & Ping:** Disables Ethernet power-saving (`EEE`, `Green Ethernet`, `Power Saving Mode`, `Gigabit Lite`) or sets Wi-Fi AC power to *Maximum Performance*, disables Windows Update P2P uploads, expands TCP/UDP ports to `49,151`, and turns off `NetworkThrottlingIndex`.
* **Windows Gaming & Kernel:** Turns off Fault Tolerant Heap (FTH), Game DVR background capture, Windows Fast Startup, Dynamic Lighting, background Store apps, and Explorer startup delay; turns on Game Mode, Optimizations for Windowed Games, VRR, MMCSS high game priority (`10%` background reserve), and disables AC-only PCIe ASPM & USB Selective Suspend (leaves laptop battery savings & Ryzen X3D core parking intact).
* **Games & Caches:** Auto-detects Steam/game folders and adds Windows Defender exclusions, disables broken Vulkan layers, disables `DiagTrack` telemetry, flags/disables HyperX NGENUITY CPU-spike auto-start, and cleans stale `%TEMP%` + NVIDIA/AMD/Intel/DirectX shader caches.
* **Never touches:** Anti-cheats (Vanguard, FACEIT, EAC), Windows Update, HAGS on modern GPUs, or AI apps.

---

## Manual GPU & Monitor Settings (2 Minutes)

### If You Have **G-SYNC** or **FreeSync**
* **Windows:** Enable *Optimizations for windowed games*, *HAGS* (for RTX 40/50 / RX 7000+ Frame Gen), and *Variable refresh rate*.
* **GPU Panel (NVIDIA / AMD):** Turn **G-SYNC / FreeSync ON** (Fullscreen + Windowed), **V-Sync ON globally** *(and **OFF inside games**)*, **Low Latency Mode = On** *(NVIDIA)* or **Anti-Lag = On** *(AMD)*, **Shader Cache = 10 GB / Unlimited**.
* **Cap FPS slightly below refresh rate:** `144 Hz → 138` · `165 Hz → 157` · `180 Hz → 171` · `240 Hz → 224` · `360 Hz → 324`.

### If You Do **NOT** Have G-SYNC / FreeSync (Regular Monitor)
* **Windows:** Enable *Optimizations for windowed games* and *HAGS* (on RTX 20+ / RX 6000+ GPUs).
* **GPU Panel:** Keep **V-Sync OFF** everywhere for lowest input lag (only enable V-Sync if screen tearing bothers you).
* **In Games:** Turn on **NVIDIA Reflex** / **AMD Anti-Lag** and cap FPS to a stable value your PC holds cleanly (prevents GPU 99% latency spikes).

---

## Optional: Block Overlay Hooks with [ZeroHook](https://github.com/GS-ZeroHook/ZeroHook)

If you also want to block Steam/Discord/SteelSeries overlay DLL hooks or use **RGB Protector** (apply RGB on boot then close the RGB app), run ZeroHook:
```powershell
$d="$env:USERPROFILE\Tools\ZeroHook"; md $d -Force|Out-Null; curl.exe -fsSLo "$d\ZeroHook.exe" "https://github.com/GS-ZeroHook/ZeroHook/releases/latest/download/ZeroHook.exe"; start "$d\ZeroHook.exe"
```
*(Untick `AI services` if you use Claude/Codex, and untick `Steam web helper` if you use Steam Store/Friends.)*

## 3 Quick Habits
* Keep SSDs **≥ 15% free** (even DRAM SSDs slow down and stutter when nearly full).
* Disable **P2P / seeding** in game launchers (Wargaming, Battle.net) and close VPNs while gaming.
* Set **Wallpaper Engine** to *Pause* when another app is fullscreen.
