import React from 'react';
import { Star, CheckCircle2 } from 'lucide-react';
import type { AeroPalette, PackEntry, PackStats } from '../types/cvplus';

interface AeroPackCardProps {
  pack: PackEntry;
  stats?: PackStats;
  isFavorite: boolean;
  isFocused: boolean;
  isPreviewing: boolean;
  palette: AeroPalette;
  style?: React.CSSProperties;
  onSelect: () => void;
  onDoubleClick: () => void;
  onToggleFavorite: (e: React.MouseEvent) => void;
}

export const AeroPackCard: React.FC<AeroPackCardProps> = ({
  pack,
  stats,
  isFavorite,
  isFocused,
  isPreviewing,
  palette,
  style,
  onSelect,
  onDoubleClick,
  onToggleFavorite,
}) => {
  const hasStats = Boolean(stats && (stats.bestScore >= 0 || stats.clipsDubbed > 0 || stats.dubCompleted));
  const bestLabel =
    stats && stats.bestScore >= 0
      ? `Best: ${stats.bestRank || '?'} (${Math.round(stats.bestScore)}%)`
      : null;

  return (
    <div
      onClick={onSelect}
      onDoubleClick={onDoubleClick}
      style={{
        ...style,
        background: isFocused ? palette.focus : palette.card,
        borderColor: isFocused ? palette.glow : palette.borderSoft,
        boxShadow: isFocused
          ? `0 0 20px ${palette.glow}55, 0 8px 20px rgba(0,0,0,0.35)`
          : '0 4px 12px rgba(0,0,0,0.22)',
      }}
      className={`aero-sheen cursor-pointer rounded-xl border-2 px-3 py-2 transition-colors duration-150 select-none ${
        isFocused ? 'ring-1 ring-white/25' : ''
      }`}
    >
      <div className="flex items-center gap-3 h-full">
        {/* 16:9 Thumbnail */}
        <div
          className="relative shrink-0 overflow-hidden rounded-lg border"
          style={{
            width: 88,
            height: 54,
            borderColor: isFocused ? palette.glow : palette.borderSoft,
            background: palette.sub,
          }}
        >
          {pack.iconUrl ? (
            <img
              src={pack.iconUrl}
              alt={pack.title}
              className="h-full w-full object-cover"
              draggable={false}
            />
          ) : (
            <div
              className="flex h-full w-full items-center justify-center text-xs font-bold"
              style={{ color: palette.accent }}
            >
              {pack.isAllPacks ? 'ALL' : 'PACK'}
            </div>
          )}
          <div className="pointer-events-none absolute inset-x-0 top-0 h-1/2 bg-gradient-to-b from-white/20 to-transparent" />
        </div>

        {/* Title & Meta */}
        <div className="min-w-0 flex-1">
          <div className="flex items-center gap-1.5">
            <h3
              className="truncate text-sm font-bold leading-tight"
              style={{ color: isFocused ? palette.strong : palette.body }}
              title={pack.title}
            >
              {pack.title}
            </h3>
            {pack.isCustomZip && (
              <span
                className="shrink-0 rounded px-1.5 py-0.5 text-[10px] font-bold uppercase"
                style={{
                  background: `${palette.border}28`,
                  color: palette.accent,
                  border: `1px solid ${palette.borderSoft}`,
                }}
              >
                ZIP
              </span>
            )}
          </div>

          <div className="mt-0.5 flex items-center gap-2 text-xs" style={{ color: palette.muted }}>
            {isPreviewing && (
              <span className="inline-flex items-end gap-0.5 h-3 mr-0.5" aria-label="Playing preview">
                <span className="w-0.5 h-full rounded-full animate-eq-1" style={{ background: palette.accent }} />
                <span className="w-0.5 h-full rounded-full animate-eq-2" style={{ background: palette.accent }} />
                <span className="w-0.5 h-full rounded-full animate-eq-3" style={{ background: palette.accent }} />
              </span>
            )}
            <span className="truncate">{pack.metaLine}</span>
          </div>

          {hasStats && (
            <div className="mt-1 flex flex-wrap items-center gap-1.5 text-[10px] font-semibold">
              {bestLabel && (
                <span
                  className="rounded px-1.5 py-0.5"
                  style={{
                    background: `${palette.gold}22`,
                    color: palette.gold,
                    border: `1px solid ${palette.gold}55`,
                  }}
                >
                  {bestLabel}
                </span>
              )}
              {stats?.dubCompleted && (
                <span
                  className="inline-flex items-center gap-0.5 rounded px-1.5 py-0.5"
                  style={{
                    background: `${palette.greenOk}20`,
                    color: palette.greenOk,
                    border: `1px solid ${palette.greenOk}55`,
                  }}
                >
                  <CheckCircle2 className="w-2.5 h-2.5" /> DUBBED
                </span>
              )}
              {stats && !stats.dubCompleted && stats.clipsDubbed > 0 && (
                <span
                  className="rounded px-1.5 py-0.5"
                  style={{
                    background: `${palette.accent}1a`,
                    color: palette.accent,
                  }}
                >
                  {stats.clipsDubbed}/{Math.max(stats.totalClips, pack.clips.length)}
                </span>
              )}
            </div>
          )}
        </div>

        {/* Favorite Star */}
        {!pack.isAllPacks && (
          <button
            type="button"
            onClick={onToggleFavorite}
            title={isFavorite ? 'Remove favorite' : 'Add to favorites'}
            className="shrink-0 rounded-lg p-1.5 transition hover:scale-110"
            style={{
              color: isFavorite ? palette.gold : palette.muted,
              background: isFavorite ? `${palette.gold}1a` : 'transparent',
            }}
          >
            <Star className="h-4 w-4" fill={isFavorite ? palette.gold : 'none'} />
          </button>
        )}
      </div>
    </div>
  );
};
