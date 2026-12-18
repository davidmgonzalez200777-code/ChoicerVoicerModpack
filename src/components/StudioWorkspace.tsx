import React, { useCallback, useEffect, useMemo, useRef, useState } from 'react';
import {
  ArrowLeft,
  BarChart3,
  ChevronDown,
  ChevronLeft,
  ChevronRight,
  ChevronUp,
  Download,
  Gauge,
  Mic,
  Pause,
  Play,
  RotateCcw,
  Settings,
  SkipBack,
  Square,
  Volume2,
  AlertTriangle,
} from 'lucide-react';
import type {
  AeroPalette,
  ModConfigState,
  PackEntry,
  PrerollState,
  SessionClipResult,
  StudioMode,
  TakeRecord,
  VoiceFxPreset,
  VoiceScoreResult,
} from '../types/cvplus';
import { audioEngine } from '../audio/AudioEngine';
import {
  applyVoiceSafetyLimiter,
  autoLevelSamples,
  encodeWavBlob,
  extractPeaks,
  measureLevels,
  trimEndAnchored,
  trimPreroll,
} from '../audio/wavUtils';
import { processVoiceFx, VOICE_FX_PRESETS } from '../audio/VoiceFxProcessor';
import { analyzeVoiceTake } from '../audio/VoiceScoreAnalyzer';
import { playUiSfx } from '../state/ModConfig';
import {
  AdrStreamerOverlay,
  CountdownRing,
  DualWaveformTimeline,
  MicHealthMeter,
} from './StudioWidgets';

interface StudioWorkspaceProps {
  pack: PackEntry;
  mode: StudioMode;
  config: ModConfigState;
  palette: AeroPalette;
  initialClipIndex?: number;
  onExitToMenu: () => void;
  onOpenSettings: () => void;
  onStepPreroll: (delta: number) => void;
  onSetFxPreset: (preset: VoiceFxPreset) => void;
  onFinishSession: (results: SessionClipResult[]) => void;
}

const MAX_TAKES_PER_CLIP = 3;

export const StudioWorkspace: React.FC<StudioWorkspaceProps> = ({
  pack,
  mode,
  config,
  palette,
  initialClipIndex = 0,
  onExitToMenu,
  onOpenSettings,
  onStepPreroll,
  onSetFxPreset,
  onFinishSession,
}) => {
  const clips = pack.clips;
  const [clipIdx, setClipIdx] = useState(
    Math.max(0, Math.min(clips.length - 1, initialClipIndex))
  );
  const currentClip = clips[clipIdx] ?? clips[0];

  // Reference decoded audio per clip
  const [refAudioMap, setRefAudioMap] = useState<
    Record<string, { samples: Float32Array; sampleRate: number; durationSec: number; peaks: number[] }>
  >({});

  // TakeVault: up to 3 takes per clip
  const [takesByClip, setTakesByClip] = useState<Record<string, TakeRecord[]>>({});
  const [activeTakeIdxByClip, setActiveTakeIdxByClip] = useState<Record<string, number>>({});

  // Pre-roll & recording state machine
  const [prerollState, setPrerollState] = useState<PrerollState>('IDLE');
  const [prerollRemaining, setPrerollRemaining] = useState(0);
  const [goFlash, setGoFlash] = useState(false);
  const [slowMoOn, setSlowMoOn] = useState(false);
  const [playingMode, setPlayingMode] = useState<'none' | 'ref' | 'take' | 'ab' | 'context'>('none');
  const [playheadNorm, setPlayheadNorm] = useState(0);

  // Assist HUD UI state
  const [hudCollapsed, setHudCollapsed] = useState(config.hudLayoutPreset === 'Start Collapsed');
  const [studioToolsOpen, setStudioToolsOpen] = useState(true);
  const [statusText, setStatusText] = useState('Ready — press Space or Record');
  const [deadMicBanner, setDeadMicBanner] = useState<string | null>(null);
  const [micReady, setMicReady] = useState(false);
  const [micPeakDb, setMicPeakDb] = useState(-80);
  const [micClipping, setMicClipping] = useState(false);
  const [micError, setMicError] = useState<string | null>(null);

  // Refs for accurate timing across animation frames
  const stateRef = useRef<PrerollState>('IDLE');
  const prerollStartMsRef = useRef(0);
  const goStartMsRef = useRef(0);
  const configuredPrerollRef = useRef(0);
  const lastBeatPipRef = useRef(-1);
  const playStartMsRef = useRef(0);
  const playDurSecRef = useRef(0);

  // Warmup mic on mount
  useEffect(() => {
    let mounted = true;
    void audioEngine.warmupMic(config.inputDeviceId || undefined).then((ok) => {
      if (!mounted) return;
      setMicReady(ok);
      setMicError(audioEngine.getMicState().error);
    });
    return () => {
      mounted = false;
      audioEngine.stopPlayback();
    };
  }, [config.inputDeviceId]);

  // Decode all clip references eagerly
  useEffect(() => {
    let cancelled = false;
    clips.forEach((clip) => {
      if (!clip.audioUrl || refAudioMap[clip.id]) return;
      void audioEngine.decodeAudioUrl(clip.audioUrl).then((decoded) => {
        if (cancelled) return;
        const peaks = extractPeaks(decoded.samples, 64);
        setRefAudioMap((prev) => ({
          ...prev,
          [clip.id]: { ...decoded, peaks },
        }));
      });
    });
    return () => {
      cancelled = true;
    };
  }, [clips, refAudioMap]);

  // Poll live mic VU & playhead at ~30 Hz
  useEffect(() => {
    const id = window.setInterval(() => {
      const m = audioEngine.getMicState();
      setMicReady(m.ready);
      setMicPeakDb(m.peakDb);
      setMicClipping(m.clipping);
      if (m.error) setMicError(m.error);
      if (m.peakDb > config.deadMicThresholdDb && deadMicBanner) {
        setDeadMicBanner(null);
      }

      if (playingMode !== 'none' && playDurSecRef.current > 0) {
        const elapsed = (performance.now() - playStartMsRef.current) / 1000;
        setPlayheadNorm(Math.min(1, elapsed / playDurSecRef.current));
      }
    }, 33);
    return () => window.clearInterval(id);
  }, [config.deadMicThresholdDb, deadMicBanner, playingMode]);

  const refAudio = refAudioMap[currentClip?.id];
  const clipTakes = takesByClip[currentClip?.id] ?? [];
  const activeTakeIdx = activeTakeIdxByClip[currentClip?.id] ?? clipTakes.length - 1;
  const activeTake: TakeRecord | undefined =
    activeTakeIdx >= 0 && activeTakeIdx < clipTakes.length ? clipTakes[activeTakeIdx] : undefined;

  const takePeaks = useMemo(() => {
    if (!activeTake) return [];
    return extractPeaks(activeTake.processedSamples, 64);
  }, [activeTake]);

  const processTakePipeline = useCallback(
    (
      rawSamples: Float32Array,
      sampleRate: number,
      measuredPrerollSec: number,
      targetClipDuration: number,
      nudgeMs: number,
      fxPreset: VoiceFxPreset
    ): { processed: Float32Array; peakDb: number; score?: VoiceScoreResult } => {
      const trimmed = trimPreroll(
        rawSamples,
        sampleRate,
        measuredPrerollSec,
        config.latencyOffsetMs / 1000,
        targetClipDuration,
        config.fadeInMs,
        nudgeMs,
        targetClipDuration > 0
      );
      const leveled = config.autoLevelEnabled
        ? autoLevelSamples(trimmed, sampleRate)
        : trimmed;
      const fx = processVoiceFx(leveled, sampleRate, fxPreset);
      const safe = applyVoiceSafetyLimiter(
        fx,
        config.voiceSafetyCeilingDb,
        config.voiceSafetyLimiter
      );
      const levels = measureLevels(safe);

      let score: VoiceScoreResult | undefined;
      if (refAudio) {
        score = analyzeVoiceTake(refAudio.samples, refAudio.sampleRate, safe, sampleRate);
      }
      return { processed: safe, peakDb: levels.peakDb, score };
    },
    [
      config.autoLevelEnabled,
      config.fadeInMs,
      config.latencyOffsetMs,
      config.voiceSafetyCeilingDb,
      config.voiceSafetyLimiter,
      refAudio,
    ]
  );

  // Stop & finalize recording -> post-roll -> trim -> FX -> score -> commit to TakeVault
  const finishRecording = useCallback(() => {
    if (stateRef.current === 'IDLE' || stateRef.current === 'TRIMMING') return;

    if (stateRef.current === 'PREROLL') {
      audioEngine.stopPcmCapture();
      audioEngine.stopPlayback();
      stateRef.current = 'IDLE';
      setPrerollState('IDLE');
      setPrerollRemaining(0);
      setStatusText('Pre-roll cancelled');
      return;
    }

    stateRef.current = 'TRIMMING';
    setPrerollState('TRIMMING');
    setStatusText('Trimming & scoring take...');

    const postRollMs =
      configuredPrerollRef.current > 0 ? Math.round(config.postrollSeconds * 1000) : 0;

    window.setTimeout(() => {
      const stopTimeMs = performance.now();
      audioEngine.stopPlayback();
      const { samples: rawSamples, sampleRate } = audioEngine.stopPcmCapture();
      const targetDur =
        config.clampToClipLengthDub && mode === 'dub' && refAudio ? refAudio.durationSec : 0;

      const anchored = trimEndAnchored({
        rawSamples,
        sampleRate,
        goTimeMs: goStartMsRef.current,
        stopTimeMs,
        wallPrerollSec: configuredPrerollRef.current,
        latencyOffsetSec: config.latencyOffsetMs / 1000,
        outputLatencySec: audioEngine.getOutputLatencySec(),
        targetClipDuration: targetDur,
        fadeInMs: config.fadeInMs,
        nudgeMs: 0,
      });

      const fxPreset = config.fxPreset;
      const pipe = processTakePipeline(
        rawSamples,
        sampleRate,
        anchored.measuredPrerollSec +
          config.latencyOffsetMs / 1000 +
          audioEngine.getOutputLatencySec(),
        targetDur,
        0,
        fxPreset
      );

      const durSec = pipe.processed.length / Math.max(1, sampleRate);
      if (pipe.peakDb < config.deadMicThresholdDb) {
        setDeadMicBanner(`⚠ No mic audio detected! (${Math.round(pipe.peakDb)} dB)`);
        setStatusText('⚠ Silent Take');
      } else if (pipe.peakDb > -1) {
        setStatusText(`⚠ Clipped • Peak ${Math.round(pipe.peakDb)} dB`);
      } else {
        setStatusText(`✓ Trimmed ${durSec.toFixed(2)}s • Peak ${Math.round(pipe.peakDb)} dB`);
      }

      const clipId = currentClip.id;
      const newTake: TakeRecord = {
        id: `${clipId}_${Date.now()}`,
        clipId,
        takeNumber: 1,
        rawSamples,
        sampleRate,
        wallPrerollSec: configuredPrerollRef.current,
        measuredPrerollSec:
          anchored.measuredPrerollSec +
          config.latencyOffsetMs / 1000 +
          audioEngine.getOutputLatencySec(),
        targetClipDuration: targetDur,
        nudgeMs: 0,
        fxPreset,
        processedSamples: pipe.processed,
        peakDb: pipe.peakDb,
        durationSec: durSec,
        score: pipe.score,
        createdAt: Date.now(),
      };

      setTakesByClip((prev) => {
        const list = [...(prev[clipId] ?? []), newTake].slice(-MAX_TAKES_PER_CLIP);
        const renumbered = list.map((t, idx) => ({ ...t, takeNumber: idx + 1 }));
        setActiveTakeIdxByClip((idxPrev) => ({
          ...idxPrev,
          [clipId]: renumbered.length - 1,
        }));
        return { ...prev, [clipId]: renumbered };
      });

      stateRef.current = 'IDLE';
      setPrerollState('IDLE');
      setPlayheadNorm(0);
      setPlayingMode('none');
      playUiSfx('blip', config.hoverSfxEnabled);
    }, postRollMs);
  }, [
    config.clampToClipLengthDub,
    config.deadMicThresholdDb,
    config.fadeInMs,
    config.fxPreset,
    config.hoverSfxEnabled,
    config.latencyOffsetMs,
    config.postrollSeconds,
    currentClip,
    mode,
    processTakePipeline,
    refAudio,
  ]);

  // Start Pre-Roll -> GO -> Record
  const startRecording = useCallback(async () => {
    if (stateRef.current !== 'IDLE') return;
    audioEngine.stopPlayback();
    setPlayingMode('none');
    setDeadMicBanner(null);

    if (!micReady) {
      const ok = await audioEngine.warmupMic(config.inputDeviceId || undefined);
      setMicReady(ok);
      if (!ok) {
        setMicError(audioEngine.getMicState().error ?? 'Microphone unavailable');
        return;
      }
    }

    const preSec = config.enabled && config.prerollSeconds > 0 ? config.prerollSeconds : 0;
    configuredPrerollRef.current = preSec;
    audioEngine.startPcmCapture();

    if (preSec <= 0) {
      goStartMsRef.current = performance.now();
      stateRef.current = 'RECORDING';
      setPrerollState('RECORDING');
      setStatusText('Recording — direct capture');
      if (config.ghostGuideEnabled && refAudio) {
        const lin = Math.pow(10, config.ghostGuideDb / 20);
        audioEngine.playSamples(refAudio.samples, refAudio.sampleRate, { volumeLinear: lin });
      }
      return;
    }

    prerollStartMsRef.current = performance.now();
    lastBeatPipRef.current = Math.ceil(preSec) + 1;
    stateRef.current = 'PREROLL';
    setPrerollState('PREROLL');
    setPrerollRemaining(preSec);
    setStatusText(`Pre-roll ${preSec.toFixed(2)}s`);
    if (config.metronomeAudioEnabled) {
      lastBeatPipRef.current = Math.ceil(preSec);
      audioEngine.playPip(880, 0.045, 0.25);
    }
  }, [
    config.enabled,
    config.ghostGuideDb,
    config.ghostGuideEnabled,
    config.inputDeviceId,
    config.metronomeAudioEnabled,
    config.prerollSeconds,
    micReady,
    refAudio,
  ]);

  // Pre-roll tick loop
  useEffect(() => {
    if (prerollState !== 'PREROLL') return;
    let rafId = 0;
    const tick = () => {
      if (stateRef.current !== 'PREROLL') return;
      const elapsedSec = (performance.now() - prerollStartMsRef.current) / 1000;
      const rem = Math.max(0, configuredPrerollRef.current - elapsedSec);
      setPrerollRemaining(rem);

      if (config.metronomeAudioEnabled) {
        const beatNum = Math.ceil(rem);
        if (beatNum < lastBeatPipRef.current && beatNum >= 1) {
          lastBeatPipRef.current = beatNum;
          audioEngine.playPip(880, 0.045, 0.25);
        }
      }

      if (elapsedSec >= configuredPrerollRef.current) {
        goStartMsRef.current = performance.now();
        if (config.metronomeAudioEnabled) {
          audioEngine.playPip(1320, 0.065, 0.35);
        }
        stateRef.current = 'RECORDING';
        setPrerollState('RECORDING');
        setGoFlash(true);
        window.setTimeout(() => setGoFlash(false), 420);
        setStatusText('Recording — auto-trim armed');

        if (config.ghostGuideEnabled && refAudio) {
          const lin = Math.pow(10, config.ghostGuideDb / 20);
          audioEngine.playSamples(refAudio.samples, refAudio.sampleRate, { volumeLinear: lin });
        }
        return;
      }
      rafId = requestAnimationFrame(tick);
    };
    rafId = requestAnimationFrame(tick);
    return () => cancelAnimationFrame(rafId);
  }, [
    prerollState,
    config.metronomeAudioEnabled,
    config.ghostGuideEnabled,
    config.ghostGuideDb,
    refAudio,
  ]);

  // Reference playback (supports slow-mo)
  const togglePlayReference = useCallback(() => {
    if (!refAudio || stateRef.current !== 'IDLE') return;
    if (playingMode === 'ref') {
      audioEngine.stopPlayback();
      setPlayingMode('none');
      setPlayheadNorm(0);
      return;
    }
    const rate = slowMoOn ? config.slowMoSpeed : 1.0;
    setPlayingMode('ref');
    playStartMsRef.current = performance.now();
    playDurSecRef.current = refAudio.durationSec / rate;
    audioEngine.playSamples(refAudio.samples, refAudio.sampleRate, {
      playbackRate: rate,
      onEnded: () => {
        setPlayingMode('none');
        setPlayheadNorm(0);
      },
    });
  }, [config.slowMoSpeed, playingMode, refAudio, slowMoOn]);

  // Play current processed take
  const togglePlayTake = useCallback(() => {
    if (!activeTake || stateRef.current !== 'IDLE') return;
    if (playingMode === 'take') {
      audioEngine.stopPlayback();
      setPlayingMode('none');
      setPlayheadNorm(0);
      return;
    }
    setPlayingMode('take');
    playStartMsRef.current = performance.now();
    playDurSecRef.current = activeTake.durationSec;
    audioEngine.playSamples(activeTake.processedSamples, activeTake.sampleRate, {
      onEnded: () => {
        setPlayingMode('none');
        setPlayheadNorm(0);
      },
    });
  }, [activeTake, playingMode]);

  // A/B Compare: Original -> Your Take
  const playAbCompare = useCallback(() => {
    if (!refAudio || !activeTake || stateRef.current !== 'IDLE') return;
    setPlayingMode('ab');
    setStatusText('A/B: Original → Your Take');
    playStartMsRef.current = performance.now();
    playDurSecRef.current = refAudio.durationSec;
    audioEngine.playSamples(refAudio.samples, refAudio.sampleRate, {
      onEnded: () => {
        playStartMsRef.current = performance.now();
        playDurSecRef.current = activeTake.durationSec;
        audioEngine.playSamples(activeTake.processedSamples, activeTake.sampleRate, {
          onEnded: () => {
            setPlayingMode('none');
            setPlayheadNorm(0);
          },
        });
      },
    });
  }, [activeTake, refAudio]);

  // ⏮ 2s Context Preview (previous clip tail -> current take/ref)
  const playContextPreview = useCallback(() => {
    if (stateRef.current !== 'IDLE') return;
    const prevClip = clipIdx > 0 ? clips[clipIdx - 1] : currentClip;
    const prevRef = refAudioMap[prevClip.id];
    if (!prevRef) return;
    setPlayingMode('context');
    setStatusText('⏮ 2s context…');
    const offset = Math.max(0, prevRef.durationSec - 2.0);
    playStartMsRef.current = performance.now();
    playDurSecRef.current = Math.min(2.0, prevRef.durationSec);
    audioEngine.playSamples(prevRef.samples, prevRef.sampleRate, {
      offsetSec: offset,
      durationSec: 2.0,
      onEnded: () => {
        if (activeTake) {
          audioEngine.playSamples(activeTake.processedSamples, activeTake.sampleRate, {
            onEnded: () => {
              setPlayingMode('none');
              setPlayheadNorm(0);
            },
          });
        } else {
          setPlayingMode('none');
          setPlayheadNorm(0);
        }
      },
    });
  }, [activeTake, clipIdx, clips, currentClip, refAudioMap]);

  // Non-destructive Nudge or FX re-render on active take
  const reprocessActiveTake = useCallback(
    (newNudgeMs: number, newFx: VoiceFxPreset) => {
      if (!activeTake) return;
      const pipe = processTakePipeline(
        activeTake.rawSamples,
        activeTake.sampleRate,
        activeTake.measuredPrerollSec,
        activeTake.targetClipDuration,
        newNudgeMs,
        newFx
      );
      setTakesByClip((prev) => {
        const list = [...(prev[currentClip.id] ?? [])];
        const idx = list.findIndex((t) => t.id === activeTake.id);
        if (idx >= 0) {
          list[idx] = {
            ...list[idx],
            nudgeMs: newNudgeMs,
            fxPreset: newFx,
            processedSamples: pipe.processed,
            peakDb: pipe.peakDb,
            durationSec: pipe.processed.length / Math.max(1, activeTake.sampleRate),
            score: pipe.score,
          };
        }
        return { ...prev, [currentClip.id]: list };
      });
    },
    [activeTake, currentClip.id, processTakePipeline]
  );

  const handleStepNudge = (deltaMs: number) => {
    if (!activeTake) return;
    const next = Math.max(-200, Math.min(200, activeTake.nudgeMs + deltaMs));
    reprocessActiveTake(next, activeTake.fxPreset);
  };

  const handleChangeFx = (preset: VoiceFxPreset) => {
    onSetFxPreset(preset);
    if (activeTake) {
      reprocessActiveTake(activeTake.nudgeMs, preset);
    }
  };

  const handleDownloadTakeWav = () => {
    if (!activeTake) return;
    const blob = encodeWavBlob(activeTake.processedSamples, activeTake.sampleRate);
    const url = URL.createObjectURL(blob);
    const a = document.createElement('a');
    a.href = url;
    a.download = `${currentClip.character.replace(/[^a-z0-9]+/gi, '_')}_take${activeTake.takeNumber}.wav`;
    a.click();
    URL.revokeObjectURL(url);
  };

  const handleFinishAndOpenScore = useCallback(() => {
    audioEngine.stopPlayback();
    const sessionResults: SessionClipResult[] = [];
    clips.forEach((clip, idx) => {
      const list = takesByClip[clip.id];
      if (!list || !list.length) return;
      const selIdx = activeTakeIdxByClip[clip.id] ?? list.length - 1;
      const take = list[Math.max(0, Math.min(list.length - 1, selIdx))];
      if (!take?.score) return;
      sessionResults.push({
        ...take.score,
        clipId: clip.id,
        clipIndex: idx,
        character: clip.character,
        title: clip.title,
        nudgeMs: take.nudgeMs,
        fxPreset: take.fxPreset,
      });
    });
    onFinishSession(sessionResults);
  }, [activeTakeIdxByClip, clips, onFinishSession, takesByClip]);

  // Keyboard shortcuts (Space = Record/Stop, R = Replay Reference)
  useEffect(() => {
    const onKeyDown = (e: KeyboardEvent) => {
      if (e.repeat) return;
      const tag = (e.target as HTMLElement)?.tagName;
      if (tag === 'INPUT' || tag === 'TEXTAREA' || tag === 'SELECT') return;
      if (e.code === 'Space') {
        e.preventDefault();
        if (stateRef.current === 'IDLE') void startRecording();
        else finishRecording();
      } else if (e.code === 'KeyR') {
        e.preventDefault();
        togglePlayReference();
      }
    };
    window.addEventListener('keydown', onKeyDown);
    return () => window.removeEventListener('keydown', onKeyDown);
  }, [finishRecording, startRecording, togglePlayReference]);

  const completedClipsCount = clips.filter((c) => (takesByClip[c.id]?.length ?? 0) > 0).length;
  const hudTopOffset = config.hudLayoutPreset === 'Facecam Top-Left Safe' ? 220 : 12;

  const micLabelText = micClipping
    ? 'CLIP!'
    : micPeakDb <= -55
    ? 'SILENT'
    : micPeakDb > -3
    ? 'HOT'
    : micPeakDb > -12
    ? 'GOOD'
    : 'LOW';
  const micLabelColor =
    micClipping || micPeakDb > -3
      ? palette.redWarn
      : micPeakDb <= -55
      ? palette.muted
      : micPeakDb > -12
      ? palette.greenOk
      : palette.accent;

  return (
    <div className="relative flex h-full w-full gap-4 p-4 overflow-hidden">
      {/* Left Floating CV+ Assist HUD */}
      {config.showAssistHud && (
        <aside
          className="w-80 shrink-0 flex flex-col gap-3 z-20 transition-all"
          style={{ marginTop: `${hudTopOffset}px` }}
        >
          <div
            className="aero-sheen rounded-2xl border-2 p-3.5 backdrop-blur-md space-y-2.5"
            style={{
              background: palette.panel,
              borderColor: palette.borderSoft,
              boxShadow: '0 12px 30px rgba(0,0,0,0.34)',
            }}
          >
            {/* Header Row */}
            <div className="flex items-center justify-between gap-2">
              <div className="flex items-center gap-2">
                <span className="text-xs font-black tracking-wider" style={{ color: palette.strong }}>
                  CV+ ASSIST
                </span>
                <span
                  className="rounded px-1.5 py-0.5 text-[10px] font-black uppercase"
                  style={{
                    background: `${palette.border}33`,
                    color: palette.accent,
                    border: `1px solid ${palette.borderSoft}`,
                  }}
                >
                  {mode === 'match' ? 'MATCH' : 'DUB'}
                </span>
              </div>
              <button
                type="button"
                onClick={() => setHudCollapsed((v) => !v)}
                className="rounded-lg border p-1 transition hover:brightness-110"
                style={{ background: palette.sub, borderColor: palette.borderSoft, color: palette.body }}
              >
                {hudCollapsed ? <ChevronDown className="h-3.5 w-3.5" /> : <ChevronUp className="h-3.5 w-3.5" />}
              </button>
            </div>

            {!hudCollapsed && (
              <>
                {/* Mic Health Meter */}
                {config.showMicMeter && (
                  <div className="space-y-1">
                    <div className="flex items-center justify-between text-[11px]">
                      <span className="font-semibold" style={{ color: palette.muted }}>
                        Mic Input {micReady ? '• Live' : '• Standby'}
                      </span>
                      <span className="font-black tabular-nums" style={{ color: micLabelColor }}>
                        {micLabelText} {micPeakDb > -79 ? `${Math.round(micPeakDb)} dB` : ''}
                      </span>
                    </div>
                    <MicHealthMeter peakDb={micPeakDb} clipping={micClipping} palette={palette} />
                  </div>
                )}

                {/* Dead Mic / Permission Toast */}
                {(deadMicBanner || micError) && (
                  <div
                    className="flex items-center justify-between gap-2 rounded-lg border px-2.5 py-1.5 text-[11px] font-semibold"
                    style={{
                      background: 'rgba(127, 29, 29, 0.72)',
                      borderColor: palette.redWarn,
                      color: '#fee2e2',
                    }}
                  >
                    <span className="flex items-center gap-1.5">
                      <AlertTriangle className="h-3.5 w-3.5 shrink-0" />
                      {deadMicBanner ?? micError}
                    </span>
                    <button
                      type="button"
                      onClick={() => {
                        setDeadMicBanner(null);
                        void audioEngine.warmupMic(config.inputDeviceId || undefined).then(setMicReady);
                      }}
                      className="underline shrink-0"
                    >
                      Retry
                    </button>
                  </div>
                )}

                {/* Status + Live Score Pill */}
                <div className="flex items-center justify-between gap-2 text-xs">
                  <div className="flex items-center gap-1.5 min-w-0">
                    {prerollState === 'RECORDING' && (
                      <span className="h-2.5 w-2.5 shrink-0 rounded-full bg-red-500 animate-pulse" />
                    )}
                    <span className="truncate font-semibold" style={{ color: palette.body }}>
                      {statusText}
                    </span>
                  </div>
                  <span
                    className="shrink-0 rounded-lg border px-2 py-0.5 text-[11px] font-black tabular-nums"
                    style={{
                      background: palette.sub,
                      borderColor: activeTake?.score ? palette.glow : palette.borderSoft,
                      color: activeTake?.score ? palette.gold : palette.muted,
                    }}
                  >
                    {activeTake?.score
                      ? `${activeTake.score.rank} ${activeTake.score.scorePercent.toFixed(1)}% (${
                          activeTake.score.timingOffsetMs >= 0
                            ? `+${Math.round(activeTake.score.timingOffsetMs)}`
                            : Math.round(activeTake.score.timingOffsetMs)
                        }ms)`
                      : '—'}
                  </span>
                </div>

                {/* Pre-Roll Row + Slow-Mo Ref */}
                <div className="grid grid-cols-2 gap-1.5 text-xs">
                  <div
                    className="flex items-center justify-between rounded-lg border px-2 py-1"
                    style={{ background: palette.sub, borderColor: palette.borderSoft }}
                  >
                    <button
                      type="button"
                      onClick={() => onStepPreroll(-0.25)}
                      className="px-1 font-bold hover:opacity-75"
                      style={{ color: palette.body }}
                    >
                      −
                    </button>
                    <span className="font-bold tabular-nums" style={{ color: palette.accent }}>
                      Pre {config.enabled ? `${config.prerollSeconds.toFixed(2)}s` : 'OFF'}
                    </span>
                    <button
                      type="button"
                      onClick={() => onStepPreroll(0.25)}
                      className="px-1 font-bold hover:opacity-75"
                      style={{ color: palette.body }}
                    >
                      +
                    </button>
                  </div>

                  <button
                    type="button"
                    onClick={() => setSlowMoOn((v) => !v)}
                    className="inline-flex items-center justify-center gap-1 rounded-lg border px-2 py-1 font-bold transition"
                    style={{
                      background: slowMoOn ? palette.focus : palette.sub,
                      borderColor: slowMoOn ? palette.glow : palette.borderSoft,
                      color: slowMoOn ? palette.strong : palette.body,
                    }}
                  >
                    <Gauge className="h-3.5 w-3.5" />
                    {config.slowMoSpeed.toFixed(2)}x {slowMoOn ? 'ON' : 'OFF'}
                  </button>
                </div>

                {/* Voice FX Selector */}
                <div className="flex items-center justify-between gap-2 text-xs">
                  <span className="font-semibold shrink-0" style={{ color: palette.muted }}>
                    Voice FX
                  </span>
                  <select
                    value={activeTake?.fxPreset ?? config.fxPreset}
                    onChange={(e) => handleChangeFx(e.target.value as VoiceFxPreset)}
                    className="flex-1 rounded-lg border px-2 py-1 text-xs font-bold outline-none"
                    style={{
                      background: palette.sub,
                      borderColor: palette.borderSoft,
                      color: palette.strong,
                    }}
                  >
                    {VOICE_FX_PRESETS.map((p) => (
                      <option key={p} value={p} style={{ color: '#0f172a' }}>
                        {p}
                      </option>
                    ))}
                  </select>
                </div>

                {/* Studio Tools Toggle */}
                <button
                  type="button"
                  onClick={() => setStudioToolsOpen((v) => !v)}
                  className="w-full rounded-lg border py-1 text-xs font-bold transition hover:brightness-110"
                  style={{
                    background: palette.sub,
                    borderColor: palette.borderSoft,
                    color: palette.accent,
                  }}
                >
                  Studio Tools {studioToolsOpen ? '▴' : '▾'}
                </button>

                {studioToolsOpen && (
                  <div className="space-y-2 pt-0.5">
                    {/* Take Vault [1][2][3] */}
                    <div className="flex items-center justify-between gap-2 text-xs">
                      <span className="font-semibold" style={{ color: palette.muted }}>
                        Take Vault
                      </span>
                      <div className="flex gap-1">
                        {[0, 1, 2].map((idx) => {
                          const exists = idx < clipTakes.length;
                          const selected = idx === activeTakeIdx;
                          return (
                            <button
                              key={idx}
                              type="button"
                              disabled={!exists}
                              onClick={() =>
                                setActiveTakeIdxByClip((prev) => ({
                                  ...prev,
                                  [currentClip.id]: idx,
                                }))
                              }
                              className="w-8 rounded-lg border py-1 text-xs font-black transition disabled:opacity-35"
                              style={{
                                background: selected ? palette.focus : palette.sub,
                                borderColor: selected ? palette.glow : palette.borderSoft,
                                color: selected ? palette.strong : palette.body,
                              }}
                            >
                              {idx + 1}
                            </button>
                          );
                        })}
                      </div>
                    </div>

                    {/* Sync Nudge ±25ms */}
                    <div className="flex items-center justify-between gap-2 text-xs">
                      <span className="font-semibold" style={{ color: palette.muted }}>
                        Sync Nudge
                      </span>
                      <div className="flex items-center gap-1.5">
                        <button
                          type="button"
                          disabled={!activeTake}
                          onClick={() => handleStepNudge(-25)}
                          className="rounded-lg border px-2 py-0.5 font-bold disabled:opacity-35"
                          style={{ background: palette.sub, borderColor: palette.borderSoft, color: palette.body }}
                        >
                          −25ms
                        </button>
                        <span className="min-w-[50px] text-center font-bold tabular-nums" style={{ color: palette.accent }}>
                          {activeTake
                            ? `${activeTake.nudgeMs >= 0 ? `+${activeTake.nudgeMs}` : activeTake.nudgeMs}ms`
                            : '0ms'}
                        </span>
                        <button
                          type="button"
                          disabled={!activeTake}
                          onClick={() => handleStepNudge(25)}
                          className="rounded-lg border px-2 py-0.5 font-bold disabled:opacity-35"
                          style={{ background: palette.sub, borderColor: palette.borderSoft, color: palette.body }}
                        >
                          +25ms
                        </button>
                      </div>
                    </div>

                    {/* 2s Context + A/B Orig */}
                    <div className="grid grid-cols-2 gap-1.5 text-xs">
                      <button
                        type="button"
                        onClick={playContextPreview}
                        className="inline-flex items-center justify-center gap-1 rounded-lg border py-1.5 font-bold hover:brightness-110"
                        style={{ background: palette.sub, borderColor: palette.borderSoft, color: palette.body }}
                      >
                        <SkipBack className="h-3.5 w-3.5" /> 2s Context
                      </button>
                      <button
                        type="button"
                        disabled={!activeTake}
                        onClick={playAbCompare}
                        className="inline-flex items-center justify-center gap-1 rounded-lg border py-1.5 font-bold hover:brightness-110 disabled:opacity-35"
                        style={{ background: palette.sub, borderColor: palette.borderSoft, color: palette.body }}
                      >
                        A/B Orig
                      </button>
                    </div>
                  </div>
                )}

                {/* Score + Settings Action Row */}
                <div className="grid grid-cols-2 gap-1.5 pt-1 text-xs">
                  <button
                    type="button"
                    onClick={handleFinishAndOpenScore}
                    className="inline-flex items-center justify-center gap-1.5 rounded-xl border py-2 font-black transition hover:brightness-110"
                    style={{
                      background: `linear-gradient(180deg, ${palette.border}77, ${palette.border}33)`,
                      borderColor: palette.glow,
                      color: palette.strong,
                    }}
                  >
                    <BarChart3 className="h-3.5 w-3.5" /> Score
                  </button>
                  <button
                    type="button"
                    onClick={onOpenSettings}
                    className="inline-flex items-center justify-center gap-1.5 rounded-xl border py-2 font-bold transition hover:brightness-110"
                    style={{ background: palette.sub, borderColor: palette.borderSoft, color: palette.body }}
                  >
                    <Settings className="h-3.5 w-3.5" /> Settings
                  </button>
                </div>

                {config.showHotkeyBar && mode === 'dub' && (
                  <p className="text-center text-[10px] font-medium" style={{ color: palette.muted }}>
                    Hotkeys: [Space] Record/Stop • [R] Replay Reference
                  </p>
                )}
              </>
            )}
          </div>
        </aside>
      )}

      {/* Right / Center Main Studio Booth */}
      <main className="flex-1 flex flex-col gap-3 min-w-0">
        {/* Top Studio Bar */}
        <header
          className="aero-sheen flex items-center justify-between gap-3 rounded-2xl border-2 px-4 py-2.5 backdrop-blur-md"
          style={{ background: palette.panel, borderColor: palette.borderSoft }}
        >
          <div className="flex items-center gap-3 min-w-0">
            <button
              type="button"
              onClick={() => {
                audioEngine.stopPlayback();
                playUiSfx('back', config.hoverSfxEnabled);
                onExitToMenu();
              }}
              className="inline-flex items-center gap-1.5 rounded-xl border px-3 py-1.5 text-xs font-bold hover:brightness-110"
              style={{ background: palette.sub, borderColor: palette.borderSoft, color: palette.body }}
            >
              <ArrowLeft className="h-3.5 w-3.5" /> Packs
            </button>
            <div className="min-w-0">
              <h2 className="truncate text-sm font-black" style={{ color: palette.strong }}>
                {pack.title}
              </h2>
              <p className="text-xs" style={{ color: palette.muted }}>
                Clip {clipIdx + 1} / {clips.length} • {currentClip.character} •{' '}
                {completedClipsCount}/{clips.length} recorded
              </p>
            </div>
          </div>

          <div className="flex items-center gap-2">
            <button
              type="button"
              disabled={clipIdx <= 0 || prerollState !== 'IDLE'}
              onClick={() => {
                audioEngine.stopPlayback();
                setPlayingMode('none');
                setClipIdx((i) => Math.max(0, i - 1));
              }}
              className="rounded-xl border p-2 disabled:opacity-35"
              style={{ background: palette.sub, borderColor: palette.borderSoft, color: palette.body }}
            >
              <ChevronLeft className="h-4 w-4" />
            </button>
            <button
              type="button"
              disabled={clipIdx >= clips.length - 1 || prerollState !== 'IDLE'}
              onClick={() => {
                audioEngine.stopPlayback();
                setPlayingMode('none');
                setClipIdx((i) => Math.min(clips.length - 1, i + 1));
              }}
              className="rounded-xl border p-2 disabled:opacity-35"
              style={{ background: palette.sub, borderColor: palette.borderSoft, color: palette.body }}
            >
              <ChevronRight className="h-4 w-4" />
            </button>
            <button
              type="button"
              onClick={handleFinishAndOpenScore}
              className="rounded-xl border px-3.5 py-1.5 text-xs font-black transition hover:brightness-110"
              style={{
                background: `linear-gradient(180deg, ${palette.border}dd, ${palette.glow}99)`,
                borderColor: palette.sheen,
                color: '#061322',
              }}
            >
              Finish & Score ({completedClipsCount}/{clips.length})
            </button>
          </div>
        </header>

        {/* Stage / Television Screen */}
        <section
          className="relative flex-1 min-h-0 overflow-hidden rounded-2xl border-2 flex flex-col justify-between"
          style={{
            background: palette.sub,
            borderColor: prerollState === 'RECORDING' ? palette.redWarn : palette.borderSoft,
            boxShadow:
              prerollState === 'RECORDING'
                ? `0 0 28px ${palette.redWarn}44`
                : '0 14px 36px rgba(0,0,0,0.34)',
          }}
        >
          {/* Visual Frame */}
          <img
            src={currentClip.thumbnailUrl ?? pack.iconUrl ?? '/media/screens/preview_image_dub_standard.png'}
            alt={currentClip.title}
            className="absolute inset-0 h-full w-full object-cover opacity-85"
            draggable={false}
          />
          <div className="absolute inset-0 bg-gradient-to-t from-black/85 via-black/25 to-black/45" />

          {/* Hollywood ADR Streamer Overlay */}
          {config.prerollVisualStyle !== 'Classic Countdown' && (
            <AdrStreamerOverlay
              visible={prerollState === 'PREROLL'}
              progress={
                configuredPrerollRef.current > 0
                  ? 1 - prerollRemaining / configuredPrerollRef.current
                  : 0
              }
              goFlash={goFlash}
              palette={palette}
            />
          )}

          {/* Top Stage Info */}
          <div className="relative z-10 flex items-start justify-between p-4">
            <div
              className="rounded-xl border px-3 py-1.5 backdrop-blur-md"
              style={{ background: 'rgba(6, 19, 34, 0.72)', borderColor: palette.borderSoft }}
            >
              <div className="text-[11px] font-bold uppercase tracking-wider" style={{ color: palette.accent }}>
                {mode === 'dub' ? 'ADR Dubbing Booth' : 'Voice Match Stage'}
              </div>
              <div className="text-sm font-black text-white">{currentClip.character}</div>
            </div>

            {config.showCountdownRing && (
              <div
                className="flex items-center gap-2.5 rounded-xl border px-3 py-1.5 backdrop-blur-md"
                style={{ background: 'rgba(6, 19, 34, 0.78)', borderColor: palette.borderSoft }}
              >
                <CountdownRing
                  state={prerollState}
                  remainingSec={prerollRemaining}
                  totalSec={config.enabled ? config.prerollSeconds : 0}
                  palette={palette}
                />
                <div className="text-xs">
                  <div
                    className="font-black"
                    style={{
                      color:
                        prerollState === 'RECORDING'
                          ? palette.redWarn
                          : prerollState === 'PREROLL'
                          ? palette.accent
                          : '#ffffff',
                    }}
                  >
                    {prerollState === 'PREROLL'
                      ? 'READY'
                      : prerollState === 'RECORDING'
                      ? 'LIVE'
                      : config.enabled && config.prerollSeconds > 0
                      ? 'PRE-ROLL'
                      : 'VANILLA'}
                  </div>
                  <div className="text-[11px] text-sky-100/80">
                    {prerollState === 'PREROLL'
                      ? `${prerollRemaining.toFixed(2)}s`
                      : prerollState === 'RECORDING'
                      ? 'Auto-trim'
                      : config.enabled && config.prerollSeconds > 0
                      ? `${config.prerollSeconds.toFixed(2)}s lead`
                      : 'OFF'}
                  </div>
                </div>
              </div>
            )}
          </div>

          {/* Center Countdown Cue */}
          {config.showCountdownRing &&
            config.prerollVisualStyle !== 'Hollywood ADR Streamer' &&
            (prerollState === 'PREROLL' || goFlash) && (
              <div className="relative z-10 flex items-center justify-center">
                <div
                  className="rounded-2xl border-2 px-7 py-3 backdrop-blur-md shadow-2xl"
                  style={{
                    background: 'rgba(6, 19, 34, 0.82)',
                    borderColor: goFlash ? palette.greenOk : palette.glow,
                    boxShadow: `0 0 32px ${goFlash ? palette.greenOk : palette.glow}66`,
                  }}
                >
                  <span
                    className="text-3xl font-black tracking-wider"
                    style={{ color: goFlash ? palette.greenOk : '#ffffff' }}
                  >
                    {goFlash
                      ? 'GO!'
                      : `GET READY  —  ${Math.max(1, Math.ceil(prerollRemaining))}`}
                  </span>
                </div>
              </div>
            )}

          {/* Bottom Subtitle Cue */}
          <div className="relative z-10 p-5 text-center">
            <div className="mx-auto max-w-2xl rounded-xl border border-white/20 bg-black/65 px-5 py-3 backdrop-blur-md">
              <p className="text-lg font-bold text-white leading-snug">{currentClip.subtitle}</p>
              {activeTake?.score?.coachTips?.[0] && (
                <p className="mt-1 text-xs font-semibold" style={{ color: palette.accent }}>
                  Coach Tip: {activeTake.score.coachTips[0]}
                </p>
              )}
            </div>
          </div>
        </section>

        {/* Bottom Waveform & Transport Deck */}
        <footer
          className="aero-sheen rounded-2xl border-2 p-3.5 backdrop-blur-md space-y-3"
          style={{ background: palette.panel, borderColor: palette.borderSoft }}
        >
          {config.showWaveformTimeline && (
            <DualWaveformTimeline
              refPeaks={refAudio?.peaks ?? new Array(64).fill(0.08)}
              takePeaks={takePeaks}
              prerollSec={config.enabled ? config.prerollSeconds : 0}
              clipDurationSec={refAudio?.durationSec ?? 2.5}
              state={prerollState}
              prerollRemainingSec={prerollRemaining}
              playheadNorm={playheadNorm}
              palette={palette}
            />
          )}

          <div className="flex flex-wrap items-center justify-between gap-2.5">
            <div className="flex items-center gap-2">
              <button
                type="button"
                disabled={!refAudio || prerollState !== 'IDLE'}
                onClick={togglePlayReference}
                className="inline-flex items-center gap-1.5 rounded-xl border px-3.5 py-2 text-xs font-bold transition hover:brightness-110 disabled:opacity-40"
                style={{ background: palette.sub, borderColor: palette.borderSoft, color: palette.strong }}
              >
                {playingMode === 'ref' ? (
                  <>
                    <Pause className="h-3.5 w-3.5" /> Stop Ref
                  </>
                ) : (
                  <>
                    <Volume2 className="h-3.5 w-3.5" /> Hear Reference {slowMoOn ? `(${config.slowMoSpeed}x)` : ''}
                  </>
                )}
              </button>

              <button
                type="button"
                disabled={!activeTake || prerollState !== 'IDLE'}
                onClick={togglePlayTake}
                className="inline-flex items-center gap-1.5 rounded-xl border px-3.5 py-2 text-xs font-bold transition hover:brightness-110 disabled:opacity-40"
                style={{ background: palette.sub, borderColor: palette.borderSoft, color: palette.accent }}
              >
                {playingMode === 'take' ? (
                  <>
                    <Square className="h-3.5 w-3.5" /> Stop Take
                  </>
                ) : (
                  <>
                    <Play className="h-3.5 w-3.5" /> Play Take
                  </>
                )}
              </button>

              {activeTake && (
                <button
                  type="button"
                  onClick={handleDownloadTakeWav}
                  title="Export processed take as 16-bit WAV"
                  className="inline-flex items-center gap-1 rounded-xl border px-3 py-2 text-xs font-bold transition hover:brightness-110"
                  style={{ background: palette.sub, borderColor: palette.borderSoft, color: palette.body }}
                >
                  <Download className="h-3.5 w-3.5" /> WAV
                </button>
              )}
            </div>

            {/* Primary Record / Stop Button */}
            {prerollState === 'IDLE' ? (
              <button
                type="button"
                onClick={() => void startRecording()}
                className="inline-flex items-center gap-2 rounded-xl border-2 px-6 py-2.5 text-sm font-black shadow-lg transition hover:scale-[1.02]"
                style={{
                  background: 'linear-gradient(180deg, #ef4444, #b91c1c)',
                  borderColor: '#fca5a5',
                  color: '#ffffff',
                }}
              >
                <Mic className="h-4 w-4" />
                {activeTake ? 'Retake (Space)' : 'Record Take (Space)'}
              </button>
            ) : (
              <button
                type="button"
                onClick={finishRecording}
                disabled={prerollState === 'TRIMMING'}
                className="inline-flex items-center gap-2 rounded-xl border-2 px-6 py-2.5 text-sm font-black shadow-lg transition hover:scale-[1.02] disabled:opacity-50"
                style={{
                  background:
                    prerollState === 'PREROLL'
                      ? 'linear-gradient(180deg, #0284c7, #0369a1)'
                      : 'linear-gradient(180deg, #f97316, #c2410c)',
                  borderColor: '#ffffff',
                  color: '#ffffff',
                }}
              >
                {prerollState === 'PREROLL' ? (
                  <>
                    <RotateCcw className="h-4 w-4" /> Cancel Pre-Roll
                  </>
                ) : prerollState === 'TRIMMING' ? (
                  'Auto-Trimming...'
                ) : (
                  <>
                    <Square className="h-4 w-4 fill-current" /> Stop & Auto-Trim (Space)
                  </>
                )}
              </button>
            )}
          </div>
        </footer>
      </main>
    </div>
  );
};
