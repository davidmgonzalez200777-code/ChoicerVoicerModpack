# MOD_BLUEPRINT.md — Choicer Voicer+ (Universal Pre-Roll, Auto-Trim & Aero UI Mod)

## 0. Context & Objective
- **Target Game:** *The Choicer Voicer* (Early Access v0.5.3+, built on **Godot Engine 4.4.1**, GDScript).
- **Visual Identity of Base Game:** 2000s Wii Menu / Frutiger Aero aesthetic (glossy silver top bevel bar, white/light-gray horizontal scanline background, swooping translucent sky-blue/cyan rings, floating thumbnails).
- **Core Mod Goals:**
  1. **Universal Pre-Roll & Auto-Trim Recording Engine:** Fix the frustration where voice clips begin talking immediately at `0.00s` (making it impossible to react after pressing Record due to human reaction time and Godot audio startup delay). Provide a configurable lead-in gap (`preroll_sec`, default `1.5s`) before clip playback/judging starts, record seamlessly during that gap, and automatically slice the exact lead-in gap out of the finished `AudioStreamWAV` so the final clip has **zero unwanted silence** and stays lip-synced in Dub Mode and Voice Match Mode.
  2. **Frutiger Aero "Cover-Arc" Modpack Scroller UI:** Replace the game's basic dark Godot `Tree` pack list (which truncates titles and shows tiny icons) with a fluid, curved, spring-animated glossy carousel + right-side Live Spotlight Stage that matches the game's Frutiger Aero aesthetic.
  3. **Gameplay Recording & Assist HUD:** Add toggleable, non-intrusive gameplay overlays (Dual-Track Waveform Timeline with visual Pre-Roll zone, Countdown Cue, Live VU Mic Health Meter + Dead-Mic Warning, Slow-Mo Reference Playback, Quick Hotkeys, and Mic Latency Calibration Wizard).
- **HARD COMPATIBILITY CONSTRAINT:**
  - Must work automatically with **the base game AND every community Voice Pack and Dub Pack** without modifying any files inside `packs_voice/` or hardcoding pack names.
  - Keep all mod code isolated inside `res://mods/cv_plus/` and hook into base scenes dynamically via a lightweight Autoload/Injector or minimal non-destructive script wrappers so the mod survives Early Access updates and remains compatible with other mods.

---

## 1. Phase 0 — Mandatory Codebase Discovery (DO THIS FIRST)
Before writing any integration code, inspect the existing Godot project files and locate:
1. **Pack Select Scene(s):** Find the `.tscn` and `.gd` files for Dub Mode / Voice Mode pack selection (contains the `Search` `LineEdit` and the `Tree` displaying `Custom Voice Packs`). Record exact node paths, signals (`item_selected`, `item_activated`, etc.), and how pack metadata (folder path, icon, clips) is stored on each `TreeItem`.
2. **Recording Controller:** Find where `AudioEffectRecord` (or `AudioStreamMicrophone` recording) is started, stopped, and retrieved via `get_recording()`. Record the exact audio bus name, start/stop functions, clip playback trigger, Dub Mode video sync trigger, and scoring handoff function.
3. **Reference Audio Player:** Find the `AudioStreamPlayer` used to replay the target voice line.
4. **Input Actions / Hotkeys:** Check `project.godot` for existing input bindings so mod hotkeys do not conflict.

> **Rule:** Never guess node paths. Verify every path from the inspected `.tscn`/`.gd` files before hooking.

---

## 2. Mod Directory Structure
Create all new mod files cleanly under `res://mods/cv_plus/`:

```text
res://mods/cv_plus/
├── autoload/
│   ├── ModConfig.gd             # Persistent settings (user://cv_plus_config.cfg)
│   └── ModInjector.gd           # SceneTree listener; attaches UI & audio hooks cleanly
├── audio/
│   ├── PreRollController.gd     # State machine: IDLE -> PREROLL -> RECORDING -> TRIMMING
│   ├── WavTrimmer.gd            # Frame-aligned PCM byte slicer + micro fade-in + silence check
│   └── LatencyCalibrator.gd     # 4-beat clap/tap test to measure mic hardware latency
├── ui_pack_scroller/
│   ├── AeroPackScroller.tscn    # Full Frutiger Aero scroller overlay
│   ├── AeroPackScroller.gd      # Mirror-hooks hidden Tree, spring curve physics, filtering
│   ├── AeroPackCard.tscn        # Glossy glass card with 16:9 thumbnail & marquee title
│   ├── AeroPackCard.gd
│   ├── SpotlightPanel.tscn      # Right-side floating preview, audio teaser, inline Pre-Roll
│   ├── SpotlightPanel.gd
│   └── AeroTheme.gd             # Programmatic StyleBoxFlat / Frutiger Aero visual helpers
└── ui_gameplay_hud/
    ├── RecordingHUD.tscn        # CanvasLayer (layer = 20) overlay for gameplay
    ├── RecordingHUD.gd
    ├── WaveformTimeline.gd      # Draws Pre-Roll zone, target clip peaks, live mic peaks
    ├── CountdownRing.gd         # Center/peripheral pulsing countdown cue
    ├── MicHealthMeter.gd        # Live dB VU bar + clipping + dead-mic alert toast
    └── ModSettingsModal.tscn    # Accessible from Pack Scroller & Pause Menu