import React, { useCallback, useEffect, useMemo, useState } from 'react';
import { Palette, Settings, Sparkles, UploadCloud } from 'lucide-react';
import type {
  ModConfigState,
  PackEntry,
  SessionClipResult,
  StudioMode,
  ThemeName,
  VoiceFxPreset,
} from './types/cvplus';
import { BUNDLED_PACKS } from './data/bundledPacks';
import { getPalette, THEME_NAMES } from './theme/AeroTheme';
import {
  DEFAULT_MOD_CONFIG,
  loadModConfig,
  mergePackStats,
  playUiSfx,
  saveModConfig,
} from './state/ModConfig';
import { audioEngine } from './audio/AudioEngine';
import { installZipPack } from './packs/ZipPackInstaller';
import { rankForScore } from './audio/VoiceScoreAnalyzer';
import { AeroPackScroller } from './components/AeroPackScroller';
import { SpotlightPanel } from './components/SpotlightPanel';
import { StudioWorkspace } from './components/StudioWorkspace';
import { ModSettingsModal } from './components/ModSettingsModal';
import { SessionResultsModal } from './components/SessionResultsModal';

export function App() {
  const [config, setConfig] = useState<ModConfigState>(() => loadModConfig());
  const [packs, setPacks] = useState<PackEntry[]>(BUNDLED_PACKS);
  const [selectedPackId, setSelectedPackId] = useState<string>(BUNDLED_PACKS[1].id);
  const [mode, setMode] = useState<StudioMode>('dub');
  const [screen, setScreen] = useState<'scroller' | 'studio'>('scroller');
  const [studioClipJump, setStudioClipJump] = useState<number>(0);

  const [settingsOpen, setSettingsOpen] = useState(false);
  const [resultsData, setResultsData] = useState<{
    results: SessionClipResult[];
    isNewBest: boolean;
  } | null>(null);

  const [previewingPackId, setPreviewingPackId] = useState<string | null>(null);
  const [previewCursor, setPreviewCursor] = useState(0);
  const [dragOverZip, setDragOverZip] = useState(false);
  const [toastMsg, setToastMsg] = useState<{ text: string; ok: boolean } | null>(null);

  const palette = useMemo(() => getPalette(config.themeName), [config.themeName]);

  const updateConfig = useCallback((patch: Partial<ModConfigState>) => {
    setConfig((prev) => {
      const next = { ...prev, ...patch };
      saveModConfig(next);
      return next;
    });
  }, []);

  const showToast = useCallback((text: string, ok: boolean) => {
    setToastMsg({ text, ok });
    window.setTimeout(() => {
      setToastMsg((cur) => (cur?.text === text ? null : cur));
    }, 4500);
  }, []);

  // Keep "All Voice Packs" synced with all installed clips
  const resolvedPacks = useMemo(() => {
    const customClips = packs.filter((p) => !p.isAllPacks).flatMap((p) => p.clips);
    return packs.map((p) =>
      p.isAllPacks
        ? {
            ...p,
            clips: customClips.length ? customClips : p.clips,
            metaLine: `Shuffle across ${packs.length - 1} installed packs (${customClips.length} clips)`,
          }
        : p
    );
  }, [packs]);

  const selectedPack = useMemo(
    () => resolvedPacks.find((p) => p.id === selectedPackId) ?? resolvedPacks[0],
    [resolvedPacks, selectedPackId]
  );

  const handleStepPreroll = useCallback(
    (delta: number) => {
      const next = Math.max(0, Math.min(3, Math.round((config.prerollSeconds + delta) * 4) / 4));
      updateConfig({ prerollSeconds: next });
      playUiSfx(delta > 0 ? 'select' : 'decrease', config.hoverSfxEnabled);
    },
    [config.hoverSfxEnabled, config.prerollSeconds, updateConfig]
  );

  const handleToggleFavorite = useCallback(
    (packId: string) => {
      const exists = config.favoritePacks.includes(packId);
      const nextFavs = exists
        ? config.favoritePacks.filter((id) => id !== packId)
        : [...config.favoritePacks, packId];
      updateConfig({ favoritePacks: nextFavs });
      playUiSfx('select', config.hoverSfxEnabled);
    },
    [config.favoritePacks, config.hoverSfxEnabled, updateConfig]
  );

  const handleSelectPack = useCallback(
    (pack: PackEntry, addRecent = false) => {
      if (previewingPackId && previewingPackId !== pack.id) {
        audioEngine.stopPlayback();
        setPreviewingPackId(null);
      }
      setSelectedPackId(pack.id);
      if (addRecent && !pack.isAllPacks) {
        const nextRecent = [pack.id, ...config.recentPacks.filter((id) => id !== pack.id)].slice(
          0,
          15
        );
        updateConfig({ recentPacks: nextRecent });
      }
    },
    [config.recentPacks, previewingPackId, updateConfig]
  );

  const handleTogglePreview = useCallback(
    async (pack: PackEntry) => {
      if (previewingPackId === pack.id) {
        audioEngine.stopPlayback();
        setPreviewingPackId(null);
        return;
      }
      if (!pack.clips.length) return;
      const clip = pack.clips[previewCursor % pack.clips.length];
      setPreviewCursor((c) => c + 1);
      if (!clip.audioUrl) return;
      setPreviewingPackId(pack.id);
      try {
        const decoded = await audioEngine.decodeAudioUrl(clip.audioUrl);
        audioEngine.playSamples(decoded.samples, decoded.sampleRate, {
          onEnded: () => setPreviewingPackId(null),
        });
      } catch {
        setPreviewingPackId(null);
      }
    },
    [previewCursor, previewingPackId]
  );

  const handleStartSession = useCallback(
    (packToPlay: PackEntry) => {
      audioEngine.stopPlayback();
      setPreviewingPackId(null);
      setSelectedPackId(packToPlay.id);
      setStudioClipJump(0);
      if (!packToPlay.isAllPacks) {
        const nextRecent = [
          packToPlay.id,
          ...config.recentPacks.filter((id) => id !== packToPlay.id),
        ].slice(0, 15);
        const merged = mergePackStats(config.stats[packToPlay.id], {
          started: true,
          total: packToPlay.clips.length,
        });
        updateConfig({
          recentPacks: nextRecent,
          stats: { ...config.stats, [packToPlay.id]: merged },
        });
      }
      playUiSfx('select', config.hoverSfxEnabled);
      setScreen('studio');
    },
    [config.hoverSfxEnabled, config.recentPacks, config.stats, updateConfig]
  );

  const handleFinishSession = useCallback(
    (results: SessionClipResult[]) => {
      const avg = results.length
        ? results.reduce((s, r) => s + r.scorePercent, 0) / results.length
        : 0;
      const rank = rankForScore(avg);
      const prevBest = config.stats[selectedPack.id]?.bestScore ?? -1;
      const isNewBest = results.length > 0 && avg > prevBest;

      if (!selectedPack.isAllPacks && results.length > 0) {
        const merged = mergePackStats(config.stats[selectedPack.id], {
          dubbed: results.length,
          total: selectedPack.clips.length,
          completed: results.length >= selectedPack.clips.length,
          best: avg,
          bestRank: rank,
        });
        updateConfig({
          stats: { ...config.stats, [selectedPack.id]: merged },
        });
      }
      setResultsData({ results, isNewBest });
    },
    [config.stats, selectedPack, updateConfig]
  );

  const handleZipInstall = useCallback(
    async (file: File) => {
      const res = await installZipPack(file);
      if (res.ok) {
        setPacks((prev) => [...prev, res.pack]);
        setSelectedPackId(res.pack.id);
        showToast(res.message, true);
        playUiSfx('select', config.hoverSfxEnabled);
      } else {
        showToast(res.message, false);
        playUiSfx('back', config.hoverSfxEnabled);
      }
    },
    [config.hoverSfxEnabled, showToast]
  );

  // Window-level ZIP drag-and-drop (PackDrop.gd port)
  useEffect(() => {
    const onDragOver = (e: DragEvent) => {
      if (e.dataTransfer?.types.includes('Files')) {
        e.preventDefault();
        setDragOverZip(true);
      }
    };
    const onDragLeave = (e: DragEvent) => {
      if (e.clientX <= 0 || e.clientY <= 0) setDragOverZip(false);
    };
    const onDrop = (e: DragEvent) => {
      e.preventDefault();
      setDragOverZip(false);
      const files = Array.from(e.dataTransfer?.files ?? []);
      const zip = files.find((f) => f.name.toLowerCase().endsWith('.zip'));
      if (zip) void handleZipInstall(zip);
    };
    window.addEventListener('dragover', onDragOver);
    window.addEventListener('dragleave', onDragLeave);
    window.addEventListener('drop', onDrop);
    return () => {
      window.removeEventListener('dragover', onDragOver);
      window.removeEventListener('dragleave', onDragLeave);
      window.removeEventListener('drop', onDrop);
    };
  }, [handleZipInstall]);

  return (
    <div
      className="relative flex h-screen w-screen flex-col overflow-hidden transition-colors duration-300"
      style={{ background: palette.backdropGradient, color: palette.body }}
    >
      {/* Frutiger Aero Scanlines & Swooping Rings */}
      <div className="aero-scanlines pointer-events-none absolute inset-0 opacity-70" />
      <div
        className="pointer-events-none absolute -right-32 -top-32 h-96 w-96 rounded-full border-2 opacity-20"
        style={{ borderColor: palette.glow }}
      />
      <div
        className="pointer-events-none absolute -left-24 -bottom-24 h-80 w-80 rounded-full border-2 opacity-15"
        style={{ borderColor: palette.border }}
      />

      {/* Top Glossy Bevel Bar */}
      <header
        className="aero-sheen relative z-30 flex items-center justify-between gap-4 border-b-2 px-5 py-2.5 backdrop-blur-md"
        style={{
          background: palette.panel,
          borderColor: palette.borderSoft,
          boxShadow: '0 4px 18px rgba(0,0,0,0.22)',
        }}
      >
        <div className="flex items-center gap-3">
          <div
            className="flex items-center gap-2 rounded-xl border px-3 py-1 text-xs font-black tracking-wide"
            style={{
              background: palette.focus,
              borderColor: palette.glow,
              color: palette.strong,
              boxShadow: `0 0 14px ${palette.glow}44`,
            }}
          >
            <Sparkles className="h-3.5 w-3.5" style={{ color: palette.accent }} />
            CV+ v2.0
          </div>
          <div>
            <h1 className="text-sm font-black tracking-tight" style={{ color: palette.strong }}>
              The Choicer Voicer+ Studio
            </h1>
            <p className="text-[11px]" style={{ color: palette.muted }}>
              Universal Pre-Roll • Auto-Trim • 8 Voice FX • 5-Pillar Scoring
            </p>
          </div>
        </div>

        <div className="flex items-center gap-2">
          {/* Quick Theme Switcher */}
          <div
            className="hidden sm:flex items-center gap-1.5 rounded-xl border px-2.5 py-1 text-xs"
            style={{ background: palette.sub, borderColor: palette.borderSoft }}
          >
            <Palette className="h-3.5 w-3.5" style={{ color: palette.accent }} />
            <select
              value={config.themeName}
              onChange={(e) => updateConfig({ themeName: e.target.value as ThemeName })}
              className="bg-transparent font-bold outline-none cursor-pointer"
              style={{ color: palette.strong }}
            >
              {THEME_NAMES.map((name) => (
                <option key={name} value={name} style={{ color: '#0f172a' }}>
                  {name}
                </option>
              ))}
            </select>
          </div>

          <button
            type="button"
            onClick={() => setSettingsOpen(true)}
            className="inline-flex items-center gap-1.5 rounded-xl border px-3 py-1.5 text-xs font-bold transition hover:brightness-110"
            style={{
              background: palette.sub,
              borderColor: palette.borderSoft,
              color: palette.strong,
            }}
          >
            <Settings className="h-3.5 w-3.5" /> CV+ Settings
          </button>
        </div>
      </header>

      {/* Main Content Area */}
      <div className="relative z-10 flex-1 min-h-0">
        {screen === 'scroller' ? (
          <div className="grid h-full grid-cols-1 lg:grid-cols-12 gap-4 p-4">
            <div className="lg:col-span-5 h-full min-h-0">
              <AeroPackScroller
                packs={resolvedPacks}
                selectedPackId={selectedPack?.id ?? ''}
                config={config}
                palette={palette}
                previewingPackId={previewingPackId}
                onSelectPack={handleSelectPack}
                onActivatePack={handleStartSession}
                onToggleFavorite={handleToggleFavorite}
                onStepPreroll={handleStepPreroll}
                onTogglePreview={(p) => void handleTogglePreview(p)}
                onOpenSettings={() => setSettingsOpen(true)}
                onUploadZip={(f) => void handleZipInstall(f)}
              />
            </div>
            <div className="lg:col-span-7 h-full min-h-0">
              <SpotlightPanel
                pack={selectedPack}
                config={config}
                palette={palette}
                mode={mode}
                isPreviewing={Boolean(selectedPack && previewingPackId === selectedPack.id)}
                onModeChange={(m) => {
                  setMode(m);
                  playUiSfx('select', config.hoverSfxEnabled);
                }}
                onTogglePreview={() => selectedPack && void handleTogglePreview(selectedPack)}
                onStartSession={() => selectedPack && handleStartSession(selectedPack)}
                onOpenSettings={() => setSettingsOpen(true)}
              />
            </div>
          </div>
        ) : (
          <StudioWorkspace
            key={`${selectedPack.id}_${studioClipJump}`}
            pack={selectedPack}
            mode={mode}
            config={config}
            palette={palette}
            initialClipIndex={studioClipJump}
            onExitToMenu={() => setScreen('scroller')}
            onOpenSettings={() => setSettingsOpen(true)}
            onStepPreroll={handleStepPreroll}
            onSetFxPreset={(fx: VoiceFxPreset) => updateConfig({ fxPreset: fx })}
            onFinishSession={handleFinishSession}
          />
        )}
      </div>

      {/* ZIP Drop Overlay */}
      {dragOverZip && (
        <div
          className="fixed inset-0 z-50 flex items-center justify-center bg-black/70 backdrop-blur-sm pointer-events-none"
        >
          <div
            className="flex flex-col items-center gap-3 rounded-2xl border-2 border-dashed px-10 py-8 text-center"
            style={{ background: palette.panel, borderColor: palette.glow, color: palette.strong }}
          >
            <UploadCloud className="h-12 w-12" style={{ color: palette.accent }} />
            <p className="text-lg font-black">Drop .zip Voice Pack to Install</p>
            <p className="text-xs" style={{ color: palette.muted }}>
              Supports WAV / MP3 / OGG clips, PNG / JPG thumbnails, _author.txt & subtitles
            </p>
          </div>
        </div>
      )}

      {/* Toast Notification */}
      {toastMsg && (
        <div
          className="fixed bottom-5 right-5 z-50 rounded-xl border-2 px-4 py-2.5 text-xs font-bold shadow-xl backdrop-blur-md"
          style={{
            background: palette.panel,
            borderColor: toastMsg.ok ? palette.greenOk : palette.redWarn,
            color: palette.strong,
          }}
        >
          {toastMsg.text}
        </div>
      )}

      {/* Settings & Latency Calibration Modal */}
      {settingsOpen && (
        <ModSettingsModal
          config={config}
          palette={palette}
          onUpdateConfig={updateConfig}
          onResetDefaults={() => {
            const reset = {
              ...DEFAULT_MOD_CONFIG,
              favoritePacks: config.favoritePacks,
              recentPacks: config.recentPacks,
              stats: config.stats,
            };
            setConfig(reset);
            saveModConfig(reset);
          }}
          onClose={() => setSettingsOpen(false)}
        />
      )}

      {/* Session Results Modal */}
      {resultsData && (
        <SessionResultsModal
          packTitle={selectedPack.title}
          mode={mode}
          results={resultsData.results}
          totalClips={selectedPack.clips.length}
          isNewBest={resultsData.isNewBest}
          palette={palette}
          onJumpToClip={(idx) => {
            setStudioClipJump(idx);
            setScreen('studio');
          }}
          onClose={() => setResultsData(null)}
        />
      )}
    </div>
  );
}

export default App;
