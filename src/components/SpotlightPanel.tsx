import React from 'react';
import { Mic, Play, Sparkles, Square, Volume2, Film, Users, Sliders } from 'lucide-react';
import type { AeroPalette, ModConfigState, PackEntry, StudioMode } from '../types/cvplus';

interface SpotlightPanelProps {
  pack: PackEntry | undefined;
  config: ModConfigState;
  palette: AeroPalette;
  mode: StudioMode;
  isPreviewing: boolean;
  onModeChange: (mode: StudioMode) => void;
  onTogglePreview: () => void;
  onStartSession: () => void;
  onOpenSettings: () => void;
}

export const SpotlightPanel: React.FC<SpotlightPanelProps> = ({
  pack,
  config,
  palette,
  mode,
  isPreviewing,
  onModeChange,
  onTogglePreview,
  onStartSession,
  onOpenSettings,
}) => {
  if (!pack) {
    return (
      <div
        className="aero-sheen flex h-full items-center justify-center rounded-2xl border-2 p-8 backdrop-blur-md"
        style={{ background: palette.panel, borderColor: palette.borderSoft, color: palette.muted }}
      >
        Select a voice pack from the Cover-Arc scroller to preview.
      </div>
    );
  }

  const stats = config.stats[pack.id];

  return (
    <div
      className="aero-sheen flex h-full flex-col justify-between rounded-2xl border-2 p-5 backdrop-blur-md overflow-y-auto"
      style={{
        background: palette.panel,
        borderColor: palette.borderSoft,
        boxShadow: '0 16px 40px rgba(0,0,0,0.32), inset 0 1px 0 rgba(255,255,255,0.14)',
      }}
    >
      {/* Top Spotlight Header + Hero Preview */}
      <div className="space-y-4">
        <div className="flex flex-wrap items-center justify-between gap-2">
          <div className="flex items-center gap-2">
            <span
              className="rounded-lg border px-2.5 py-1 text-xs font-extrabold tracking-wider uppercase"
              style={{
                background: `${palette.border}28`,
                borderColor: palette.borderSoft,
                color: palette.accent,
              }}
            >
              LIVE SPOTLIGHT
            </span>
            {pack.authors.length > 0 && (
              <span className="text-xs font-semibold" style={{ color: palette.muted }}>
                by {pack.authors.join(', ')}
              </span>
            )}
          </div>

          {/* Mode Toggle */}
          <div
            className="inline-flex rounded-xl border p-1"
            style={{ background: palette.sub, borderColor: palette.borderSoft }}
          >
            <button
              type="button"
              onClick={() => onModeChange('dub')}
              className="inline-flex items-center gap-1.5 rounded-lg px-3 py-1 text-xs font-bold transition"
              style={{
                background: mode === 'dub' ? palette.focus : 'transparent',
                color: mode === 'dub' ? palette.strong : palette.muted,
                border: mode === 'dub' ? `1px solid ${palette.glow}` : '1px solid transparent',
              }}
            >
              <Film className="h-3.5 w-3.5" /> Dub Mode
            </button>
            <button
              type="button"
              onClick={() => onModeChange('match')}
              className="inline-flex items-center gap-1.5 rounded-lg px-3 py-1 text-xs font-bold transition"
              style={{
                background: mode === 'match' ? palette.focus : 'transparent',
                color: mode === 'match' ? palette.strong : palette.muted,
                border: mode === 'match' ? `1px solid ${palette.glow}` : '1px solid transparent',
              }}
            >
              <Users className="h-3.5 w-3.5" /> Voice Match
            </button>
          </div>
        </div>

        {/* Hero Visual Stage */}
        <div
          className="relative overflow-hidden rounded-2xl border-2"
          style={{
            borderColor: palette.borderSoft,
            background: palette.sub,
            aspectRatio: '16 / 7',
          }}
        >
          {pack.iconUrl && (
            <img
              src={pack.iconUrl}
              alt={pack.title}
              className="h-full w-full object-cover"
              draggable={false}
            />
          )}
          <div className="absolute inset-0 bg-gradient-to-t from-black/80 via-black/25 to-transparent" />
          <div className="absolute inset-x-0 bottom-0 p-4 flex items-end justify-between gap-4">
            <div className="min-w-0">
              <h2 className="truncate text-2xl font-black tracking-tight text-white drop-shadow">
                {pack.title}
              </h2>
              <p className="mt-0.5 line-clamp-2 text-sm text-sky-100/90 drop-shadow">
                {pack.subtitle}
              </p>
            </div>
            <button
              type="button"
              onClick={onTogglePreview}
              disabled={!pack.clips.length}
              className="shrink-0 inline-flex items-center gap-2 rounded-xl border px-3.5 py-2 text-xs font-bold text-white backdrop-blur-md transition hover:scale-105 disabled:opacity-40"
              style={{
                background: isPreviewing ? 'rgba(239, 68, 68, 0.72)' : 'rgba(14, 165, 233, 0.65)',
                borderColor: 'rgba(255,255,255,0.45)',
              }}
            >
              {isPreviewing ? (
                <>
                  <Square className="h-3.5 w-3.5" /> Stop Teaser
                </>
              ) : (
                <>
                  <Volume2 className="h-3.5 w-3.5" /> Audio Teaser
                </>
              )}
            </button>
          </div>
        </div>

        {/* Clip Lineup Preview */}
        <div
          className="rounded-xl border p-3.5"
          style={{ background: palette.sub, borderColor: palette.borderSoft }}
        >
          <div className="flex items-center justify-between mb-2">
            <span className="text-xs font-bold uppercase tracking-wide" style={{ color: palette.accent }}>
              Voice Lines ({pack.clips.length})
            </span>
            {stats && stats.bestScore >= 0 && (
              <span className="text-xs font-bold" style={{ color: palette.gold }}>
                Personal Best: {stats.bestRank} ({stats.bestScore.toFixed(1)}%)
              </span>
            )}
          </div>
          <div className="grid grid-cols-1 sm:grid-cols-2 gap-1.5 max-h-36 overflow-y-auto pr-1">
            {pack.clips.map((clip, i) => (
              <div
                key={clip.id}
                className="flex items-center gap-2 rounded-lg border px-2.5 py-1.5 text-xs"
                style={{
                  background: palette.card,
                  borderColor: palette.borderSoft,
                }}
              >
                <span
                  className="flex h-5 w-5 shrink-0 items-center justify-center rounded-md text-[10px] font-black"
                  style={{ background: `${palette.border}30`, color: palette.accent }}
                >
                  {i + 1}
                </span>
                <div className="min-w-0 flex-1">
                  <div className="truncate font-bold" style={{ color: palette.strong }}>
                    {clip.character}
                  </div>
                  <div className="truncate text-[11px]" style={{ color: palette.muted }}>
                    {clip.subtitle}
                  </div>
                </div>
              </div>
            ))}
          </div>
        </div>
      </div>

      {/* Bottom Launch Bar */}
      <div className="mt-4 pt-3 border-t flex flex-wrap items-center justify-between gap-3" style={{ borderColor: palette.borderSoft }}>
        <div className="flex flex-wrap items-center gap-2 text-xs" style={{ color: palette.body }}>
          <span
            className="inline-flex items-center gap-1 rounded-lg border px-2.5 py-1"
            style={{ background: palette.sub, borderColor: palette.borderSoft }}
          >
            <Sparkles className="h-3.5 w-3.5" style={{ color: palette.accent }} />
            Pre-Roll: <strong>{config.enabled ? `${config.prerollSeconds.toFixed(2)}s` : 'OFF'}</strong>
          </span>
          <span
            className="inline-flex items-center gap-1 rounded-lg border px-2.5 py-1"
            style={{ background: palette.sub, borderColor: palette.borderSoft }}
          >
            <Sliders className="h-3.5 w-3.5" style={{ color: palette.accent }} />
            FX: <strong>{config.fxPreset}</strong>
          </span>
          <button
            type="button"
            onClick={onOpenSettings}
            className="rounded-lg border px-2.5 py-1 font-semibold hover:brightness-110 transition"
            style={{ background: palette.sub, borderColor: palette.borderSoft, color: palette.accent }}
          >
            Calibrate / Settings
          </button>
        </div>

        <button
          type="button"
          onClick={onStartSession}
          className="aero-sheen inline-flex items-center gap-2.5 rounded-xl border-2 px-6 py-3 text-sm font-black tracking-wide shadow-lg transition hover:scale-[1.02] active:scale-[0.99]"
          style={{
            background: `linear-gradient(180deg, ${palette.border}dd, ${palette.glow}aa)`,
            borderColor: palette.sheen,
            color: '#061322',
            boxShadow: `0 0 24px ${palette.glow}66`,
          }}
        >
          <Mic className="h-4 w-4" />
          <Play className="h-4 w-4 fill-current" />
          ENTER {mode === 'dub' ? 'DUB BOOTH' : 'VOICE MATCH'}
        </button>
      </div>
    </div>
  );
};
