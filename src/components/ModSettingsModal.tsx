import React, { useEffect, useRef, useState } from 'react';
import { RefreshCw, RotateCcw, X, Mic } from 'lucide-react';
import type {
  AeroPalette,
  HudLayoutPreset,
  ModConfigState,
  PrerollVisualStyle,
  ThemeName,
  VoiceFxPreset,
} from '../types/cvplus';
import { THEME_NAMES } from '../theme/AeroTheme';
import {
  DEFAULT_MOD_CONFIG,
  HUD_LAYOUTS,
  SLOW_MO_SPEEDS,
  VISUAL_STYLES,
} from '../state/ModConfig';
import { VOICE_FX_PRESETS } from '../audio/VoiceFxProcessor';
import { audioEngine } from '../audio/AudioEngine';

interface ModSettingsModalProps {
  config: ModConfigState;
  palette: AeroPalette;
  onUpdateConfig: (patch: Partial<ModConfigState>) => void;
  onResetDefaults: () => void;
  onClose: () => void;
}

const TRIALS = 3;
const BEAT_INTERVAL_MS = 550;
const POST_BEAT_WAIT_MS = 450;

export const ModSettingsModal: React.FC<ModSettingsModalProps> = ({
  config,
  palette,
  onUpdateConfig,
  onResetDefaults,
  onClose,
}) => {
  const [tab, setTab] = useState<0 | 1 | 2>(0);
  const [devices, setDevices] = useState<MediaDeviceInfo[]>([]);
  const [liveDbText, setLiveDbText] = useState('SILENT');
  const [livePeakDb, setLivePeakDb] = useState(-80);

  // 4-Beat Calibration state
  const [calRunning, setCalRunning] = useState(false);
  const [calBeat, setCalBeat] = useState(0);
  const [calStatus, setCalStatus] = useState('Clap or tap sharply on Beat 4 across 3 quick trials.');
  const calCancelRef = useRef(false);

  const refreshDevices = async () => {
    const list = await audioEngine.listInputDevices();
    setDevices(list);
  };

  useEffect(() => {
    void refreshDevices();
    const id = window.setInterval(() => {
      const m = audioEngine.getMicState();
      setLivePeakDb(m.peakDb);
      if (m.peakDb > -1) setLiveDbText(`CLIP! ${Math.round(m.peakDb)} dB`);
      else if (m.peakDb <= -55) setLiveDbText('SILENT');
      else if (m.peakDb > -12) setLiveDbText(`GOOD ${Math.round(m.peakDb)} dB`);
      else if (m.peakDb > -36) setLiveDbText(`OK ${Math.round(m.peakDb)} dB`);
      else setLiveDbText(`LOW ${Math.round(m.peakDb)} dB`);
    }, 60);
    return () => {
      calCancelRef.current = true;
      window.clearInterval(id);
    };
  }, []);

  useEffect(() => {
    const onEsc = (e: KeyboardEvent) => {
      if (e.key === 'Escape') onClose();
    };
    window.addEventListener('keydown', onEsc);
    return () => window.removeEventListener('keydown', onEsc);
  }, [onClose]);

  const sleep = (ms: number) => new Promise<void>((resolve) => window.setTimeout(resolve, ms));

  const runCalibration = async () => {
    if (calRunning) {
      calCancelRef.current = true;
      setCalRunning(false);
      setCalBeat(0);
      setCalStatus('Calibration cancelled.');
      return;
    }

    const ok = await audioEngine.warmupMic(config.inputDeviceId || undefined);
    if (!ok) {
      setCalStatus('Microphone permission is required for 4-beat calibration.');
      return;
    }

    calCancelRef.current = false;
    setCalRunning(true);
    setCalStatus('Listening… Clap on Beat 4.');
    await sleep(250);

    const offsets: number[] = [];
    for (let trial = 0; trial < TRIALS; trial++) {
      if (calCancelRef.current) return;
      audioEngine.startPcmCapture();
      const trialStart = performance.now();
      let beat4Sec = 0;

      for (let beat = 0; beat < 4; beat++) {
        if (calCancelRef.current) {
          audioEngine.stopPcmCapture();
          return;
        }
        const nowSec = (performance.now() - trialStart) / 1000;
        if (beat === 3) beat4Sec = nowSec;
        audioEngine.playPip(beat === 3 ? 1320 : 880, beat === 3 ? 0.045 : 0.03, 0.35);
        setCalBeat(beat + 1);
        setCalStatus(
          `Trial ${trial + 1} of ${TRIALS}  •  Beat ${beat + 1}${beat === 3 ? '  •  CLAP!' : ''}`
        );
        await sleep(BEAT_INTERVAL_MS);
      }

      await sleep(POST_BEAT_WAIT_MS);
      if (calCancelRef.current) {
        audioEngine.stopPcmCapture();
        return;
      }

      const { samples, sampleRate } = audioEngine.stopPcmCapture();
      const firstFrame = Math.max(0, Math.floor((beat4Sec - 0.25) * sampleRate));
      const lastFrame = Math.min(samples.length, Math.floor((beat4Sec + 0.35) * sampleRate));

      let peakAmp = 0;
      let peakFrame = -1;
      for (let i = firstFrame; i < lastFrame; i++) {
        const a = Math.abs(samples[i]);
        if (a > peakAmp) {
          peakAmp = a;
          peakFrame = i;
        }
      }

      if (peakFrame < 0 || peakAmp < 0.015) {
        setCalRunning(false);
        setCalBeat(0);
        setCalStatus(`No clap or voice peak detected near Beat 4 (Trial ${trial + 1}/${TRIALS}).`);
        return;
      }

      const peakSec = peakFrame / sampleRate;
      const offsetMs = Math.max(-250, Math.min(250, (peakSec - beat4Sec) * 1000));
      offsets.push(offsetMs);
      setCalStatus(
        `Trial ${trial + 1} of ${TRIALS}  •  ${offsetMs >= 0 ? `+${Math.round(offsetMs)}` : Math.round(offsetMs)} ms`
      );
      if (trial < TRIALS - 1) await sleep(350);
    }

    offsets.sort((a, b) => a - b);
    const medianMs = Math.round(offsets.length === 3 ? offsets[1] : offsets[0]);
    setCalRunning(false);
    setCalBeat(0);
    onUpdateConfig({ latencyOffsetMs: medianMs });
    setCalStatus(`Saved a median offset of ${medianMs >= 0 ? `+${medianMs}` : medianMs} ms.`);
  };

  const tabTitles = ['Timing & Audio', 'HUD & Themes', 'Pack Menu & Diagnostics'];

  return (
    <div
      className="fixed inset-0 z-50 flex items-center justify-center bg-black/65 p-4 backdrop-blur-sm"
      onClick={(e) => {
        if (e.target === e.currentTarget) onClose();
      }}
    >
      <div
        className="aero-sheen flex w-full max-w-4xl max-h-[88vh] flex-col rounded-2xl border-2 p-6 shadow-2xl"
        style={{ background: palette.panel, borderColor: palette.border, color: palette.body }}
      >
        {/* Header */}
        <div className="flex items-center justify-between gap-3 pb-4 border-b" style={{ borderColor: palette.borderSoft }}>
          <div>
            <h2 className="text-xl font-black" style={{ color: palette.strong }}>
              Choicer Voicer+ Settings & Calibration
            </h2>
            <p className="text-xs" style={{ color: palette.muted }}>
              Universal Pre-Roll, Auto-Trim DSP, Voice FX, Frutiger Aero Themes & Diagnostics
            </p>
          </div>
          <button
            type="button"
            onClick={onClose}
            className="rounded-xl border p-2 hover:brightness-110"
            style={{ background: palette.sub, borderColor: palette.borderSoft, color: palette.strong }}
          >
            <X className="h-4 w-4" />
          </button>
        </div>

        {/* Tabs */}
        <div className="flex gap-2 py-3">
          {tabTitles.map((title, idx) => {
            const active = tab === idx;
            return (
              <button
                key={title}
                type="button"
                onClick={() => setTab(idx as 0 | 1 | 2)}
                className="rounded-xl border px-4 py-2 text-xs font-extrabold transition"
                style={{
                  background: active ? palette.focus : palette.sub,
                  borderColor: active ? palette.glow : palette.borderSoft,
                  color: active ? palette.strong : palette.muted,
                }}
              >
                {title}
              </button>
            );
          })}
        </div>

        {/* Body */}
        <div className="flex-1 overflow-y-auto space-y-4 pr-1">
          {tab === 0 && (
            <div className="grid grid-cols-1 md:grid-cols-2 gap-4">
              {/* Pre-Roll & Trim Timing Card */}
              <div
                className="rounded-xl border p-4 space-y-3"
                style={{ background: palette.sub, borderColor: palette.borderSoft }}
              >
                <h3 className="text-sm font-black" style={{ color: palette.accent }}>
                  Pre-Roll & Auto-Trim Timing
                </h3>

                <label className="flex items-center justify-between text-xs font-semibold">
                  <span>Enable CV+ Pre-Roll & Auto-Trim</span>
                  <input
                    type="checkbox"
                    checked={config.enabled}
                    onChange={(e) => onUpdateConfig({ enabled: e.target.checked })}
                    className="h-4 w-4 accent-sky-400"
                  />
                </label>

                <div className="space-y-1 text-xs">
                  <div className="flex justify-between">
                    <span>Pre-Roll Lead-In</span>
                    <strong style={{ color: palette.accent }}>{config.prerollSeconds.toFixed(2)} s</strong>
                  </div>
                  <input
                    type="range"
                    min={0}
                    max={3}
                    step={0.25}
                    value={config.prerollSeconds}
                    onChange={(e) => onUpdateConfig({ prerollSeconds: parseFloat(e.target.value) })}
                    className="w-full accent-sky-400"
                  />
                </div>

                <div className="space-y-1 text-xs">
                  <div className="flex justify-between">
                    <span>Post-Roll Tail Buffer</span>
                    <strong style={{ color: palette.accent }}>{config.postrollSeconds.toFixed(2)} s</strong>
                  </div>
                  <input
                    type="range"
                    min={0}
                    max={0.75}
                    step={0.05}
                    value={config.postrollSeconds}
                    onChange={(e) => onUpdateConfig({ postrollSeconds: parseFloat(e.target.value) })}
                    className="w-full accent-sky-400"
                  />
                </div>

                <div className="space-y-1 text-xs">
                  <div className="flex justify-between">
                    <span>Latency Offset</span>
                    <strong style={{ color: palette.accent }}>
                      {config.latencyOffsetMs >= 0
                        ? `+${Math.round(config.latencyOffsetMs)}`
                        : Math.round(config.latencyOffsetMs)}{' '}
                      ms
                    </strong>
                  </div>
                  <input
                    type="range"
                    min={-250}
                    max={250}
                    step={5}
                    value={config.latencyOffsetMs}
                    onChange={(e) => onUpdateConfig({ latencyOffsetMs: parseFloat(e.target.value) })}
                    className="w-full accent-sky-400"
                  />
                </div>

                <label className="flex items-center justify-between text-xs font-semibold">
                  <span>Metronome Audio Pips</span>
                  <input
                    type="checkbox"
                    checked={config.metronomeAudioEnabled}
                    onChange={(e) => onUpdateConfig({ metronomeAudioEnabled: e.target.checked })}
                    className="h-4 w-4 accent-sky-400"
                  />
                </label>

                <label className="flex items-center justify-between text-xs font-semibold">
                  <span>Clamp Dub Take to Clip Length</span>
                  <input
                    type="checkbox"
                    checked={config.clampToClipLengthDub}
                    onChange={(e) => onUpdateConfig({ clampToClipLengthDub: e.target.checked })}
                    className="h-4 w-4 accent-sky-400"
                  />
                </label>
              </div>

              {/* Voice DSP & Ghost Guide Card */}
              <div
                className="rounded-xl border p-4 space-y-3"
                style={{ background: palette.sub, borderColor: palette.borderSoft }}
              >
                <h3 className="text-sm font-black" style={{ color: palette.accent }}>
                  Voice Processing & Guide
                </h3>

                <label className="flex items-center justify-between text-xs font-semibold">
                  <span>Auto-Level Takes (-2 dBFS Target)</span>
                  <input
                    type="checkbox"
                    checked={config.autoLevelEnabled}
                    onChange={(e) => onUpdateConfig({ autoLevelEnabled: e.target.checked })}
                    className="h-4 w-4 accent-sky-400"
                  />
                </label>

                <label className="flex items-center justify-between text-xs font-semibold">
                  <span>Voice Safety Limiter</span>
                  <input
                    type="checkbox"
                    checked={config.voiceSafetyLimiter}
                    onChange={(e) => onUpdateConfig({ voiceSafetyLimiter: e.target.checked })}
                    className="h-4 w-4 accent-sky-400"
                  />
                </label>

                <div className="space-y-1 text-xs">
                  <div className="flex justify-between">
                    <span>Safety Ceiling</span>
                    <strong style={{ color: palette.accent }}>
                      {config.voiceSafetyCeilingDb.toFixed(1)} dB
                    </strong>
                  </div>
                  <input
                    type="range"
                    min={-6}
                    max={-0.5}
                    step={0.5}
                    value={config.voiceSafetyCeilingDb}
                    onChange={(e) =>
                      onUpdateConfig({ voiceSafetyCeilingDb: parseFloat(e.target.value) })
                    }
                    className="w-full accent-sky-400"
                  />
                </div>

                <label className="flex items-center justify-between text-xs font-semibold">
                  <span>Ghost Guide Reference During Recording</span>
                  <input
                    type="checkbox"
                    checked={config.ghostGuideEnabled}
                    onChange={(e) => onUpdateConfig({ ghostGuideEnabled: e.target.checked })}
                    className="h-4 w-4 accent-sky-400"
                  />
                </label>

                <div className="space-y-1 text-xs">
                  <div className="flex justify-between">
                    <span>Ghost Guide Level</span>
                    <strong style={{ color: palette.accent }}>{Math.round(config.ghostGuideDb)} dB</strong>
                  </div>
                  <input
                    type="range"
                    min={-36}
                    max={-6}
                    step={1}
                    value={config.ghostGuideDb}
                    onChange={(e) => onUpdateConfig({ ghostGuideDb: parseFloat(e.target.value) })}
                    className="w-full accent-sky-400"
                  />
                </div>

                <div className="flex items-center justify-between text-xs">
                  <span className="font-semibold">Default Voice FX Preset</span>
                  <select
                    value={config.fxPreset}
                    onChange={(e) => onUpdateConfig({ fxPreset: e.target.value as VoiceFxPreset })}
                    className="rounded-lg border px-2 py-1 text-xs font-bold"
                    style={{ background: palette.card, borderColor: palette.borderSoft, color: palette.strong }}
                  >
                    {VOICE_FX_PRESETS.map((fx) => (
                      <option key={fx} value={fx} style={{ color: '#0f172a' }}>
                        {fx}
                      </option>
                    ))}
                  </select>
                </div>

                <label className="flex items-center justify-between text-xs font-semibold">
                  <span>5-Pillar Advanced DSP Scoring</span>
                  <input
                    type="checkbox"
                    checked={config.useAdvancedScoring}
                    onChange={(e) => onUpdateConfig({ useAdvancedScoring: e.target.checked })}
                    className="h-4 w-4 accent-sky-400"
                  />
                </label>
              </div>

              {/* Mic Input & 4-Beat Calibration Card (Full Width) */}
              <div
                className="md:col-span-2 rounded-xl border p-4 space-y-3"
                style={{ background: palette.sub, borderColor: palette.borderSoft }}
              >
                <div className="flex flex-wrap items-center justify-between gap-2">
                  <h3 className="text-sm font-black" style={{ color: palette.accent }}>
                    Mic Input & 4-Beat Clap Latency Calibrator
                  </h3>
                  <span className="text-xs font-bold" style={{ color: palette.greenOk }}>
                    Live Level: {liveDbText}
                  </span>
                </div>

                <div className="flex flex-wrap items-center gap-2 text-xs">
                  <select
                    value={config.inputDeviceId}
                    onChange={(e) => {
                      const id = e.target.value;
                      onUpdateConfig({ inputDeviceId: id });
                      void audioEngine.warmupMic(id || undefined);
                    }}
                    className="flex-1 min-w-[200px] rounded-lg border px-2.5 py-1.5 font-semibold"
                    style={{ background: palette.card, borderColor: palette.borderSoft, color: palette.strong }}
                  >
                    <option value="" style={{ color: '#0f172a' }}>
                      Default System Microphone
                    </option>
                    {devices.map((d, i) => (
                      <option key={d.deviceId || i} value={d.deviceId} style={{ color: '#0f172a' }}>
                        {d.label || `Microphone ${i + 1}`}
                      </option>
                    ))}
                  </select>

                  <button
                    type="button"
                    onClick={() => void refreshDevices()}
                    className="inline-flex items-center gap-1 rounded-lg border px-3 py-1.5 font-bold hover:brightness-110"
                    style={{ background: palette.card, borderColor: palette.borderSoft }}
                  >
                    <RefreshCw className="h-3.5 w-3.5" /> Refresh
                  </button>
                  <button
                    type="button"
                    onClick={() => void audioEngine.warmupMic(config.inputDeviceId || undefined)}
                    className="inline-flex items-center gap-1 rounded-lg border px-3 py-1.5 font-bold hover:brightness-110"
                    style={{ background: palette.focus, borderColor: palette.glow, color: palette.strong }}
                  >
                    <Mic className="h-3.5 w-3.5" /> Test Mic
                  </button>
                  <button
                    type="button"
                    onClick={() => void audioEngine.resetMic()}
                    className="rounded-lg border px-3 py-1.5 font-bold hover:brightness-110"
                    style={{ background: palette.card, borderColor: palette.borderSoft }}
                  >
                    Reset Mic
                  </button>
                </div>

                {/* 4 Beat Indicator + Button */}
                <div className="flex flex-wrap items-center justify-between gap-3 pt-1">
                  <div className="flex items-center gap-2">
                    {[1, 2, 3, 4].map((b) => {
                      const active = calBeat === b;
                      const isTarget = b === 4;
                      return (
                        <div
                          key={b}
                          className="flex h-10 w-12 items-center justify-center rounded-xl border text-xs font-black transition"
                          style={{
                            background: active ? palette.focus : palette.card,
                            borderColor: active
                              ? isTarget
                                ? palette.greenOk
                                : palette.accent
                              : palette.borderSoft,
                            color: active
                              ? isTarget
                                ? palette.greenOk
                                : palette.accent
                              : palette.muted,
                          }}
                        >
                          {isTarget ? '4★' : b}
                        </div>
                      );
                    })}
                  </div>

                  <button
                    type="button"
                    onClick={() => void runCalibration()}
                    className="rounded-xl border px-4 py-2 text-xs font-black transition hover:brightness-110"
                    style={{
                      background: calRunning ? palette.card : palette.focus,
                      borderColor: calRunning ? palette.redWarn : palette.glow,
                      color: palette.strong,
                    }}
                  >
                    {calRunning ? 'Cancel Calibration' : 'Run 4-Beat Calibration'}
                  </button>
                </div>

                <p className="text-xs font-semibold" style={{ color: palette.accent }}>
                  {calStatus}
                </p>
              </div>
            </div>
          )}

          {tab === 1 && (
            <div className="grid grid-cols-1 md:grid-cols-2 gap-4">
              <div
                className="rounded-xl border p-4 space-y-3"
                style={{ background: palette.sub, borderColor: palette.borderSoft }}
              >
                <h3 className="text-sm font-black" style={{ color: palette.accent }}>
                  Theme & Visual Style
                </h3>

                <div className="flex items-center justify-between text-xs">
                  <span className="font-semibold">Frutiger Aero Palette</span>
                  <select
                    value={config.themeName}
                    onChange={(e) => onUpdateConfig({ themeName: e.target.value as ThemeName })}
                    className="rounded-lg border px-2.5 py-1.5 font-bold"
                    style={{ background: palette.card, borderColor: palette.borderSoft, color: palette.strong }}
                  >
                    {THEME_NAMES.map((n) => (
                      <option key={n} value={n} style={{ color: '#0f172a' }}>
                        {n}
                      </option>
                    ))}
                  </select>
                </div>

                <div className="flex items-center justify-between text-xs">
                  <span className="font-semibold">HUD Layout Preset</span>
                  <select
                    value={config.hudLayoutPreset}
                    onChange={(e) =>
                      onUpdateConfig({ hudLayoutPreset: e.target.value as HudLayoutPreset })
                    }
                    className="rounded-lg border px-2.5 py-1.5 font-bold"
                    style={{ background: palette.card, borderColor: palette.borderSoft, color: palette.strong }}
                  >
                    {HUD_LAYOUTS.map((l) => (
                      <option key={l} value={l} style={{ color: '#0f172a' }}>
                        {l}
                      </option>
                    ))}
                  </select>
                </div>

                <div className="flex items-center justify-between text-xs">
                  <span className="font-semibold">Pre-Roll Visual Cue</span>
                  <select
                    value={config.prerollVisualStyle}
                    onChange={(e) =>
                      onUpdateConfig({
                        prerollVisualStyle: e.target.value as PrerollVisualStyle,
                      })
                    }
                    className="rounded-lg border px-2.5 py-1.5 font-bold"
                    style={{ background: palette.card, borderColor: palette.borderSoft, color: palette.strong }}
                  >
                    {VISUAL_STYLES.map((s) => (
                      <option key={s} value={s} style={{ color: '#0f172a' }}>
                        {s}
                      </option>
                    ))}
                  </select>
                </div>

                <div className="flex items-center justify-between text-xs">
                  <span className="font-semibold">Slow-Mo Reference Speed</span>
                  <select
                    value={config.slowMoSpeed}
                    onChange={(e) =>
                      onUpdateConfig({
                        slowMoSpeed: parseFloat(e.target.value) as 0.6 | 0.75 | 0.85,
                      })
                    }
                    className="rounded-lg border px-2.5 py-1.5 font-bold"
                    style={{ background: palette.card, borderColor: palette.borderSoft, color: palette.strong }}
                  >
                    {SLOW_MO_SPEEDS.map((s) => (
                      <option key={s} value={s} style={{ color: '#0f172a' }}>
                        {s.toFixed(2)}x
                      </option>
                    ))}
                  </select>
                </div>
              </div>

              <div
                className="rounded-xl border p-4 space-y-3"
                style={{ background: palette.sub, borderColor: palette.borderSoft }}
              >
                <h3 className="text-sm font-black" style={{ color: palette.accent }}>
                  Gameplay Overlays
                </h3>

                {(
                  [
                    ['Show CV+ Assist HUD', 'showAssistHud'],
                    ['Show Countdown Ring & Cue', 'showCountdownRing'],
                    ['Show Dual-Track Waveform', 'showWaveformTimeline'],
                    ['Show Live Mic Health Meter', 'showMicMeter'],
                    ['Show Dub Hotkey Hints', 'showHotkeyBar'],
                  ] as Array<[string, keyof ModConfigState]>
                ).map(([label, key]) => (
                  <label key={key} className="flex items-center justify-between text-xs font-semibold">
                    <span>{label}</span>
                    <input
                      type="checkbox"
                      checked={Boolean(config[key])}
                      onChange={(e) => onUpdateConfig({ [key]: e.target.checked })}
                      className="h-4 w-4 accent-sky-400"
                    />
                  </label>
                ))}
              </div>
            </div>
          )}

          {tab === 2 && (
            <div className="space-y-4">
              <div
                className="rounded-xl border p-4 space-y-3"
                style={{ background: palette.sub, borderColor: palette.borderSoft }}
              >
                <h3 className="text-sm font-black" style={{ color: palette.accent }}>
                  Pack Scroller Preferences
                </h3>
                <label className="flex items-center justify-between text-xs font-semibold">
                  <span>Enable Frutiger Aero Cover-Arc Scroller</span>
                  <input
                    type="checkbox"
                    checked={config.useAeroScroller}
                    onChange={(e) => onUpdateConfig({ useAeroScroller: e.target.checked })}
                    className="h-4 w-4 accent-sky-400"
                  />
                </label>
                <label className="flex items-center justify-between text-xs font-semibold">
                  <span>UI Hover & Selection SFX</span>
                  <input
                    type="checkbox"
                    checked={config.hoverSfxEnabled}
                    onChange={(e) => onUpdateConfig({ hoverSfxEnabled: e.target.checked })}
                    className="h-4 w-4 accent-sky-400"
                  />
                </label>
              </div>

              <div
                className="rounded-xl border p-4 space-y-2"
                style={{ background: palette.sub, borderColor: palette.borderSoft }}
              >
                <h3 className="text-sm font-black" style={{ color: palette.accent }}>
                  Web Audio & Engine Diagnostics
                </h3>
                <pre
                  className="whitespace-pre-wrap rounded-lg border p-3 text-xs font-mono leading-relaxed"
                  style={{ background: palette.card, borderColor: palette.borderSoft, color: palette.muted }}
                >
                  {`Runtime: Web Audio API (Float32 PCM @ ${audioEngine.getSampleRate()} Hz)
Output Latency: ${(audioEngine.getOutputLatencySec() * 1000).toFixed(1)} ms
Detected Microphones (${devices.length}): ${devices.map((d) => d.label || 'Unnamed Mic').join(', ') || 'None / Pending Permission'}
Live Peak: ${liveDbText} (${livePeakDb.toFixed(1)} dBFS)
Active Palette: ${config.themeName}
Config Persistence: localStorage (cv_plus_config_v2)`}
                </pre>
              </div>
            </div>
          )}
        </div>

        {/* Footer */}
        <div className="mt-4 pt-3 border-t flex items-center justify-between" style={{ borderColor: palette.borderSoft }}>
          <button
            type="button"
            onClick={() => {
              onResetDefaults();
              setCalStatus(
                `Reset to defaults (${DEFAULT_MOD_CONFIG.prerollSeconds.toFixed(2)}s pre-roll).`
              );
            }}
            className="inline-flex items-center gap-1.5 rounded-xl border px-3.5 py-2 text-xs font-bold hover:brightness-110"
            style={{ background: palette.sub, borderColor: palette.borderSoft, color: palette.body }}
          >
            <RotateCcw className="h-3.5 w-3.5" /> Reset Defaults
          </button>

          <button
            type="button"
            onClick={onClose}
            className="rounded-xl border px-5 py-2 text-xs font-black transition hover:brightness-110"
            style={{
              background: palette.focus,
              borderColor: palette.glow,
              color: palette.strong,
            }}
          >
            Save & Close
          </button>
        </div>
      </div>
    </div>
  );
};
