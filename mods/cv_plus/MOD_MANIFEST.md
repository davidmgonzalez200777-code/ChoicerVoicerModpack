# Choicer Voicer+ (CV+) v2.0 — MOD_MANIFEST

Target: *The Choicer Voicer* 0.5.x, Godot 4.4.1 project (verified here on Godot 4.8 stable).
All mod code lives under `res://mods/cv_plus/`. No files in `packs_voice/` are edited and no
pack names are hardcoded.

---

## 1. Mod files (complete inventory)

### Autoload / bootstrap
| File | Purpose |
|---|---|
| `autoload/ModConfig.gd` | Persistent settings (`user://cv_plus_config.cfg`): pre/post-roll, latency, themes, HUD layout/presets, FX, auto-level, ghost guide, slow-mo speed, advanced scoring, per-pack stats (`best_score`, `best_rank`, `clips_dubbed`, `dub_completed`). Emits `config_changed`, `theme_changed`, `stats_changed`. |
| `autoload/ModInjector.gd` | SceneTree listener. Attaches Aero pack scroller, gameplay HUD, studio session, scoreboard controller and ZIP drop hooks; owns the async audio worker, pre-roll, slow-mo bus, settings modal, top-left pill. Prints `CV+ Loaded`. |

### Audio engine
| File | Purpose |
|---|---|
| `audio/PreRollController.gd` | `IDLE → PREROLL → RECORDING → TRIMMING` state machine; metronome pips, ghost-guide routing, precise trim + post-roll, dead-mic signal. |
| `audio/WavTrimmer.gd` | Frame-aligned PCM slicing (mono/stereo, 8/16-bit), ±nudge re-slicing, fade-in/out, peak dB, auto-level with soft limiter. |
| `audio/LiveMicCapture.gd` | **Fixed** live tap. Uses `AudioEffectCapture` *resource* methods (`get_frames_available`/`get_buffer`), appends the effect at the END of the Plmic chain so base-game fixed indices 0–8 stay intact; reference-counted; spectrum-analyzer fallback. |
| `audio/LatencyCalibrator.gd` | 3-trial / 4-beat clap calibration, median offset persisted to ModConfig. |
| `audio/TakeVault.gd` | 3-take FIFO per clip, non-destructive nudge/FX/auto-level re-render from cached `raw_wav`. |
| `audio/VoiceFxProcessor.gd` | 8 offline 16-bit DSP presets, duration-preserving WSOLA pitch shift, exact frame alignment. |
| `audio/VoiceSafetyLimiter.gd` | **New.** Final speaker-safe peak limiter: global gain + soft-knee ceiling (default -2 dBFS), frame-aligned, duration-preserving, exact bypass below ceiling. Also mirrored as an appended `AudioEffectLimiter` on the Voice bus by `ModInjector`. |
| `audio/VoiceScoreAnalyzer.gd` | 5-pillar DSP analyzer (timing 25, pitch 25, energy 20, timbre 20, cleanliness 10) at 16 kHz, ranks S+→D, timing offset, coach tips. |
| `audio/AsyncAudioWorker.gd` | **New.** WorkerThreadPool scoring and take processing with generation-based cancellation and non-blocking scene teardown. |
| `audio/StudioSession.gd` | Scene-owned session: vault commit, asynchronous take processing/scoring, take/FX/nudge apply, A/B + 2s context, progress/score persistence. |
| `audio/SessionScoreStore.gd` | **New.** Session-scored-clip registry: every finished take / take switch / FX / nudge writes its 5-pillar analysis here, keyed by clip ID. |
| `audio/SessionScoreCollector.gd` | Builds the per-clip results bundle from the score store first (falling back to live state), supports compressed-reference envelope reconstruction via `VoiceScoreAnalyzer.wav_from_envelope()`, persists per-pack best. |

### Gameplay HUD
| File | Purpose |
|---|---|
| `ui_gameplay_hud/RecordingHUD.tscn/.gd` | Compact, collapsible `CV+ ASSIST` panel: mic VU + state label, take selector `[1][2][3]`, `Nudge` ±25 ms, `Voice FX` dropdown, `⏮ 2s`, `A/B Orig`, `📊 Score`, slow-mo, pre-roll, status/status-pill, live per-clip score pill, warning toast, auto-docking pre-roll card. |
| `ui_gameplay_hud/MicHealthMeter.gd` | Smoothed peak-hold VU with green/yellow/red segments and accurate state source. |
| `ui_gameplay_hud/CountdownRing.gd` | Countdown / GO / compact recording dot (single REC indicator). |
| `ui_gameplay_hud/WaveformTimeline.gd` | Lead-in sweep, 3/2/1 ticks, `0:00` join playhead. |
| `ui_gameplay_hud/AdrStreamerOverlay.gd` | **New.** Hollywood ADR light bar confined to the TV frame; GO flash and 0.18 s fade. |
| `ui_gameplay_hud/SessionResultsModal.tscn/.gd` | **New `.tscn`; `.gd` repaired.** Non-blocking 5-bar results screen with rank emblem, count-up, personal-best badge, best / improve cards, per-clip table and non-blocking footer. |
| `ui_gameplay_hud/SessionResultsController.gd` | **New.** Binds to the session-finished signal, opens/reopens the scoreboard, wires watch/save/retake. |
| `ui_gameplay_hud/ModSettingsModal.tscn/.gd` | 3 tabs: **Timing & Audio** (pre/roll, latency, 4-beat calibrator, auto-level, ghost guide, advanced scoring, metronome), **HUD & Themes** (4 live themes, ADR style, layout preset, slow-mo, widget toggles), **Pack Menu & Diagnostics** (scroller, hover SFX, live hook/bus/runtime/path readout, reset). Mic device selector + live test bar + Test Mic / Reset Mic are in the Mic Calibration card, and Diagnostics shows the active input device, full device list and live peak dB. |

### Pack scroller + installer
| File | Purpose |
|---|---|
| `ui_pack_scroller/AeroPackScroller.tscn/.gd` | Curved spring Frutiger Aero carousel mirroring the hidden native `VoicePackTree`. |
| `ui_pack_scroller/AeroPackCard.tscn/.gd` | Glass card with 16:9 thumbnail, marquee/2-line title, favorite star, `Best: S+ (96%)` / `✓ DUBBED` / `4/6` badges and a subtle animated equalizer on the meta line while 🔊 preview plays. |
| `ui_pack_scroller/SpotlightPanel.tscn/.gd` | Right-side live spotlight preview with inline pre-roll control. |
| `ui_pack_scroller/AeroTheme.gd` | 4 live-switchable palettes (`Aero Cyan`, `Wii Classic White`, `PS3 XMB Smoked Glass`, `Frutiger Eco`) and glossy stylebox helpers. |
| `ui_pack_scroller/TitleFade.gdshader` | Edge-fade shader for long pack titles. |
| `packs/ZipPackInstaller.gd` | `ZIPReader` installer with strict zip-slip / device-name / symlink / size limits and staged atomic install. |
| `packs/PackDrop.gd` | Window-level `files_dropped` bridge on both clip-selection menus. |

### Tests
| File | Purpose |
|---|---|
| `tests/run_cv_plus_tests.gd` | **New.** Full headless suite (WavTrimmer, Analyzer, FX, Vault, ZIP safety, Themes, Config round-trip, scene loads). |
| `tests/test_zip.gd`, `tests/test_themes.gd` | Reusable sub-suites invoked by the runner. |

---

## 2. Touched base-game files / hooks (minimal, non-destructive)

| Base file | Change |
|---|---|
| `project.godot` | Autoloads `ModConfig`, `ModInjector` (pre-existing, preserved). |
| `scenes/gameplay/dub_mode/main/dub_mode.gd` | Added `signal cv_plus_session_finished` and one emit at the end of `enter_results()` so the mod can show its scoreboard. Pre-existing `_cv_plus_advancing/_enacting` guards preserved. |
| `scene/match/match_master_base.gd` | Added `signal cv_plus_session_finished`, `_cv_plus_results_emitted` guard, and one emit in `GENERIC_IRF_FinishMatch()` (and finale). No scoring math changed. |
| `common/globals/independent_services/microphone_service_dx.gd` | Pre-existing CV+ hooks preserved (`cv_plus_start_preroll`, `cv_plus_finish_recording`, `cv_plus_trimmed_recording`, `cv_plus_await_pending_finish`). Fixed-index effect lookups were **restored to correctness by not shifting the bus** (see `LiveMicCapture.gd`). |
| `scenes/audio/waveform_and_record/audio_interface_manager_bufferless.gd` | Pre-existing CV+ pre-roll integration preserved. |
| `scene/waveform/waveform_mantle.gd`, `scenes/audio/waveform_and_record/wupsilon.gd` | Pre-existing `ModInjector.pre_roll` integration preserved. |
| `default_bus_layout.tres` | **Not modified.** Plmic effects remain at indices 0–8; the mod only appends its capture effect at index 9 and removes it on teardown. |

### Root causes fixed
1. **SILENT mic meter:** `LiveMicCapture.gd` used the non-existent `AudioEffectCaptureInstance` type/methods (parse error → HUD failed to compile) and inserted the effect at position `true` (= index 1), shifting every fixed Plmic effect. Now uses the `AudioEffectCapture` resource API and appends at the end.
2. **Missing end-of-session score:** the same index shift corrupted `AudioEffectSpectrumAnalyzer` lookups at fixed index 8 (waveform/scoring data), `SessionResultsModal.gd` was corrupted by literal `\n`/`\t` escape text (parse error), and nothing ever instantiated it. Fixed all three, added session-finished signals and a scoreboard controller + always-available Score button.

---

## 3. Export ONLY the mod `.pck` (Godot 4.4.1)

1. Open the recovered project with **Godot 4.4.1** (or newer; scripts are 4.4+ compatible).
2. `Project → Export…` → add an export preset (e.g. *Windows Desktop*) but **do not export a full game build**.
3. In the preset's **Resources** tab, set **Filters to export non-resource files/folders** to include only:
   `mods/cv_plus/*` (recursive) and `project.godot`.
   Enable **Exclude filter** with everything else, e.g. `scenes/*, scene/*, common/*, audio/*, graphic/*, model/*, resource/*, game_default/*, packs_voice/*, assets/*, assets_gd/*, addons/*`.
4. Tick **Export as PCK only** (or use `--export-pack` below). Set the output name to `cv_plus_v2.0.pck`.
5. Export. Verify the pack contains only `res://mods/cv_plus/...` plus the autoload entries in `project.godot`.
6. Distribute **only** `cv_plus_v2.0.pck` plus a short install note. The paid base-game assets are never included.

Console equivalent:
```powershell
$godot = "C:\Program Files\Godot\Godot_v4.4.1-stable_win64_console.exe"
& $godot --headless --path . --export-pack "CV+ Patch" "cv_plus_v2.0.pck"
```

Install for players: place `cv_plus_v2.0.pck` next to the base game executable as
`cv_plus_v2.0.pck` (Godot loads `.pck` patches alongside the main pack) and keep the
`ModConfig` / `ModInjector` autoload entries from `project.godot` in the patch. If the
base build is encrypted/signed, ship the patch through the game's supported mod loader
instead of redistributing any base asset.

---

## 4. Verification commands

```powershell
$godot = "C:\Users\David\Downloads\Godot_v4.8-stable_windows_arm64.exe\Godot_v4.8-stable_windows_arm64_console.exe"
# Unit + integration suite
& $godot --headless --path . --script "res://mods/cv_plus/tests/run_cv_plus_tests.gd"
# Clean boot (must print "CV+ Loaded" with zero Parse/Script/Compile errors)
& $godot --headless --path . --quit-after 5
```
