import React, { useEffect, useState } from 'react';
import { Check, RotateCcw, Sparkles, Star, Trophy, Zap } from 'lucide-react';
import type { AeroPalette, SessionClipResult, StudioMode } from '../types/cvplus';
import { rankForScore } from '../audio/VoiceScoreAnalyzer';
import { audioEngine } from '../audio/AudioEngine';

interface SessionResultsModalProps {
  packTitle: string;
  mode: StudioMode;
  results: SessionClipResult[];
  totalClips: number;
  isNewBest: boolean;
  palette: AeroPalette;
  onJumpToClip: (clipIndex: number) => void;
  onClose: () => void;
}

const CATEGORIES: Array<{ key: keyof SessionClipResult; label: string; color: string }> = [
  { key: 'timing', label: 'Timing & Cadence', color: '#38bdf8' },
  { key: 'pitch', label: 'Pitch & Intonation', color: '#818cf8' },
  { key: 'energy', label: 'Energy & Emotion', color: '#fbbf24' },
  { key: 'timbre', label: 'Vocal Tone', color: '#22d3ee' },
  { key: 'cleanliness', label: 'Clean Delivery', color: '#34d399' },
];

export const SessionResultsModal: React.FC<SessionResultsModalProps> = ({
  packTitle,
  mode,
  results,
  totalClips,
  isNewBest,
  palette,
  onJumpToClip,
  onClose,
}) => {
  const overallScore = results.length
    ? results.reduce((sum, r) => sum + r.scorePercent, 0) / results.length
    : 0;
  const overallRank = rankForScore(overallScore);

  const [displayScore, setDisplayScore] = useState(0);
  const [barProgress, setBarProgress] = useState(0);
  const [showEmblem, setShowEmblem] = useState(false);

  // Entrance count-up & reveal chime
  useEffect(() => {
    const t0 = performance.now();
    let raf = 0;
    const animate = (now: number) => {
      const elapsed = (now - t0) / 1000;
      const p = Math.min(1, elapsed / 0.75);
      const ease = 1 - Math.pow(1 - p, 3);
      setDisplayScore(overallScore * ease);
      setBarProgress(ease);
      if (p < 1) {
        raf = requestAnimationFrame(animate);
      } else {
        setShowEmblem(true);
        audioEngine.playPip(880, 0.08, 0.14);
        window.setTimeout(() => audioEngine.playPip(1320, 0.1, 0.12), 70);
      }
    };
    raf = requestAnimationFrame(animate);
    return () => cancelAnimationFrame(raf);
  }, [overallScore]);

  useEffect(() => {
    const onEsc = (e: KeyboardEvent) => {
      if (e.key === 'Escape') onClose();
    };
    window.addEventListener('keydown', onEsc);
    return () => window.removeEventListener('keydown', onEsc);
  }, [onClose]);

  const categoryAvg = (key: keyof SessionClipResult) => {
    if (!results.length) return 0;
    const sum = results.reduce((acc, r) => acc + Number(r[key] ?? 0), 0);
    return sum / results.length;
  };

  let bestClip: SessionClipResult | null = null;
  let worstClip: SessionClipResult | null = null;
  for (const r of results) {
    if (!bestClip || r.scorePercent > bestClip.scorePercent) bestClip = r;
    if (!worstClip || r.scorePercent < worstClip.scorePercent) worstClip = r;
  }

  const avgOffset = results.length
    ? Math.round(results.reduce((s, r) => s + r.timingOffsetMs, 0) / results.length)
    : 0;
  const coachTip =
    worstClip?.coachTips?.[0] ??
    (results.length
      ? 'Keep matching the reference rhythm and placement.'
      : 'Record at least one line to unlock your 5-pillar vocal breakdown.');

  const rankColor =
    overallRank === 'S+' || overallRank === 'S'
      ? palette.gold
      : overallRank.startsWith('A')
      ? palette.accent
      : overallRank.startsWith('B')
      ? palette.greenOk
      : overallRank === 'C'
      ? '#ffb74d'
      : palette.redWarn;

  return (
    <div
      className="fixed inset-0 z-50 flex items-center justify-center bg-black/65 p-4 backdrop-blur-sm"
      onClick={(e) => {
        if (e.target === e.currentTarget) onClose();
      }}
    >
      <div
        className="aero-sheen flex w-full max-w-4xl max-h-[88vh] flex-col gap-4 rounded-2xl border-2 p-6 shadow-2xl overflow-y-auto"
        style={{ background: palette.panel, borderColor: palette.border, color: palette.body }}
      >
        {/* Header with Rank Emblem */}
        <div className="flex flex-wrap items-center gap-5">
          <div
            className="relative flex h-28 w-28 shrink-0 items-center justify-center rounded-2xl border-2"
            style={{
              background: palette.focus,
              borderColor: palette.glow,
              boxShadow: showEmblem ? `0 0 32px ${rankColor}66` : 'none',
            }}
          >
            <span
              className="text-5xl font-black transition-transform duration-300"
              style={{
                color: rankColor,
                transform: showEmblem ? 'scale(1)' : 'scale(0.8)',
              }}
            >
              {overallRank}
            </span>
          </div>

          <div className="min-w-0 flex-1 space-y-1">
            <div className="flex flex-wrap items-center gap-2">
              <h2 className="truncate text-2xl font-black" style={{ color: palette.strong }}>
                {packTitle}
              </h2>
              {isNewBest && (
                <span
                  className="inline-flex items-center gap-1 rounded-lg border px-2 py-0.5 text-xs font-black"
                  style={{
                    background: `${palette.gold}22`,
                    borderColor: palette.gold,
                    color: palette.gold,
                  }}
                >
                  <Star className="h-3 w-3 fill-current" /> NEW PERSONAL BEST!
                </span>
              )}
            </div>
            <p className="text-xs font-semibold" style={{ color: palette.muted }}>
              {mode === 'dub' ? 'Dub' : 'Voice Match'} Session • {results.length} /{' '}
              {Math.max(totalClips, results.length)} clips scored
            </p>
            <div className="text-4xl font-black tabular-nums" style={{ color: palette.strong }}>
              {displayScore.toFixed(1)}%
            </div>
          </div>
        </div>

        {/* 5-Pillar Category Bars */}
        <div className="space-y-2">
          {CATEGORIES.map((cat) => {
            const val = categoryAvg(cat.key);
            return (
              <div key={String(cat.key)} className="flex items-center gap-3 text-xs">
                <span className="w-36 shrink-0 font-bold" style={{ color: palette.body }}>
                  {cat.label}
                </span>
                <div
                  className="h-3.5 flex-1 overflow-hidden rounded-full"
                  style={{ background: `${palette.muted}28` }}
                >
                  <div
                    className="h-full rounded-full transition-all duration-150"
                    style={{
                      width: `${Math.max(0, Math.min(100, val * barProgress))}%`,
                      background: cat.color,
                    }}
                  />
                </div>
                <span className="w-14 text-right font-black tabular-nums" style={{ color: palette.strong }}>
                  {(val * barProgress).toFixed(1)}%
                </span>
              </div>
            );
          })}
        </div>

        {/* 3 Insight Cards */}
        <div className="grid grid-cols-1 md:grid-cols-3 gap-3">
          <div
            className="rounded-xl border p-3 space-y-1"
            style={{ background: palette.sub, borderColor: palette.borderSoft }}
          >
            <div className="flex items-center gap-1.5 text-xs font-black" style={{ color: palette.gold }}>
              <Trophy className="h-3.5 w-3.5" /> Best Line
            </div>
            <p className="text-xs font-semibold" style={{ color: palette.body }}>
              {bestClip
                ? `Clip ${bestClip.clipIndex + 1} · ${bestClip.character} • ${bestClip.rank} ${bestClip.scorePercent.toFixed(1)}%`
                : 'Complete a take to see your top line.'}
            </p>
          </div>

          <div
            className="rounded-xl border p-3 space-y-1.5"
            style={{ background: palette.sub, borderColor: palette.borderSoft }}
          >
            <div className="flex items-center gap-1.5 text-xs font-black" style={{ color: palette.accent }}>
              <Zap className="h-3.5 w-3.5" /> Room to Improve
            </div>
            <p className="text-xs font-semibold" style={{ color: palette.body }}>
              {worstClip
                ? `Clip ${worstClip.clipIndex + 1} · ${worstClip.character} • ${worstClip.rank} ${worstClip.scorePercent.toFixed(1)}%`
                : 'No lines scored yet.'}
            </p>
            {worstClip && (
              <button
                type="button"
                onClick={() => {
                  onJumpToClip(worstClip.clipIndex);
                  onClose();
                }}
                className="rounded-lg border px-2.5 py-1 text-[11px] font-bold hover:brightness-110"
                style={{ background: palette.card, borderColor: palette.borderSoft, color: palette.accent }}
              >
                Jump & Retake
              </button>
            )}
          </div>

          <div
            className="rounded-xl border p-3 space-y-1"
            style={{ background: palette.sub, borderColor: palette.borderSoft }}
          >
            <div className="flex items-center gap-1.5 text-xs font-black" style={{ color: palette.greenOk }}>
              <Sparkles className="h-3.5 w-3.5" /> Coach Insight
            </div>
            <p className="text-xs leading-relaxed" style={{ color: palette.body }}>
              {coachTip} Average timing offset:{' '}
              <strong>{avgOffset >= 0 ? `+${avgOffset}` : avgOffset}ms</strong>.
            </p>
          </div>
        </div>

        {/* Per-Clip Table */}
        {results.length > 0 && (
          <div
            className="rounded-xl border divide-y max-h-48 overflow-y-auto"
            style={{ background: palette.sub, borderColor: palette.borderSoft }}
          >
            {results.map((r) => (
              <div
                key={r.clipId}
                className="flex items-center justify-between gap-3 px-3 py-2 text-xs"
                style={{ borderColor: palette.borderSoft }}
              >
                <div className="flex items-center gap-3 min-w-0">
                  <span className="w-6 font-black" style={{ color: palette.muted }}>
                    {r.clipIndex + 1}
                  </span>
                  <span className="truncate font-bold" style={{ color: palette.strong }}>
                    {r.character}
                  </span>
                </div>
                <div className="flex items-center gap-3 shrink-0">
                  <span className="font-black tabular-nums" style={{ color: palette.accent }}>
                    {r.rank} {r.scorePercent.toFixed(1)}%
                  </span>
                  <span className="w-16 text-right tabular-nums" style={{ color: palette.muted }}>
                    {r.timingOffsetMs >= 0 ? `+${Math.round(r.timingOffsetMs)}` : Math.round(r.timingOffsetMs)}ms
                  </span>
                  <button
                    type="button"
                    onClick={() => {
                      onJumpToClip(r.clipIndex);
                      onClose();
                    }}
                    className="rounded-lg border px-2.5 py-1 text-[11px] font-bold hover:brightness-110"
                    style={{ background: palette.card, borderColor: palette.borderSoft, color: palette.body }}
                  >
                    Retake
                  </button>
                </div>
              </div>
            ))}
          </div>
        )}

        {/* Footer */}
        <div className="flex flex-wrap items-center justify-between gap-2 pt-2 border-t" style={{ borderColor: palette.borderSoft }}>
          {worstClip ? (
            <button
              type="button"
              onClick={() => {
                onJumpToClip(worstClip.clipIndex);
                onClose();
              }}
              className="inline-flex items-center gap-1.5 rounded-xl border px-4 py-2 text-xs font-bold hover:brightness-110"
              style={{ background: palette.sub, borderColor: palette.borderSoft, color: palette.body }}
            >
              <RotateCcw className="h-3.5 w-3.5" /> Retake Lowest
            </button>
          ) : (
            <div />
          )}

          <button
            type="button"
            onClick={onClose}
            className="inline-flex items-center gap-1.5 rounded-xl border px-5 py-2 text-xs font-black hover:brightness-110"
            style={{ background: palette.focus, borderColor: palette.glow, color: palette.strong }}
          >
            <Check className="h-3.5 w-3.5" /> Close
          </button>
        </div>
      </div>
    </div>
  );
};
