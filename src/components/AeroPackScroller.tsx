import React, { useEffect, useMemo, useRef, useState } from 'react';
import { Dices, Minus, Plus, Search, Settings, Square, Volume2, Upload } from 'lucide-react';
import type { AeroPalette, ModConfigState, PackEntry } from '../types/cvplus';
import { AeroPackCard } from './AeroPackCard';
import { playUiSfx } from '../state/ModConfig';

interface AeroPackScrollerProps {
  packs: PackEntry[];
  selectedPackId: string;
  config: ModConfigState;
  palette: AeroPalette;
  previewingPackId: string | null;
  onSelectPack: (pack: PackEntry, addRecent?: boolean) => void;
  onActivatePack: (pack: PackEntry) => void;
  onToggleFavorite: (packId: string) => void;
  onStepPreroll: (delta: number) => void;
  onTogglePreview: (pack: PackEntry) => void;
  onOpenSettings: () => void;
  onUploadZip: (file: File) => void;
}

const CARD_SPACING_Y = 92;

export const AeroPackScroller: React.FC<AeroPackScrollerProps> = ({
  packs,
  selectedPackId,
  config,
  palette,
  previewingPackId,
  onSelectPack,
  onActivatePack,
  onToggleFavorite,
  onStepPreroll,
  onTogglePreview,
  onOpenSettings,
  onUploadZip,
}) => {
  const [query, setQuery] = useState('');
  const [filterMode, setFilterMode] = useState<'all' | 'fav' | 'recent'>('all');
  const [scrollPos, setScrollPos] = useState(0);
  const [targetScroll, setTargetScroll] = useState(0);
  const [spinning, setSpinning] = useState(false);

  const animRef = useRef<number | null>(null);
  const scrollRef = useRef(0);
  const targetRef = useRef(0);
  const dragStartRef = useRef<{ y: number; scroll: number; moved: boolean } | null>(null);
  const fileInputRef = useRef<HTMLInputElement | null>(null);

  const filtered = useMemo(() => {
    const q = query.trim().toLowerCase();
    let list = packs.filter((p) => {
      if (q) {
        const hay = `${p.title} ${p.subtitle} ${p.authors.join(' ')}`.toLowerCase();
        if (!hay.includes(q)) return false;
      }
      if (filterMode === 'fav') {
        return !p.isAllPacks && config.favoritePacks.includes(p.id);
      }
      if (filterMode === 'recent') {
        return !p.isAllPacks && config.recentPacks.includes(p.id);
      }
      return true;
    });
    if (filterMode === 'recent') {
      list = [...list].sort(
        (a, b) => config.recentPacks.indexOf(a.id) - config.recentPacks.indexOf(b.id)
      );
    }
    return list;
  }, [packs, query, filterMode, config.favoritePacks, config.recentPacks]);

  const focusedIndex = useMemo(() => {
    if (!filtered.length) return -1;
    const idx = filtered.findIndex((p) => p.id === selectedPackId);
    return idx >= 0 ? idx : 0;
  }, [filtered, selectedPackId]);

  useEffect(() => {
    if (focusedIndex >= 0 && !spinning) {
      targetRef.current = focusedIndex;
      setTargetScroll(focusedIndex);
    }
  }, [focusedIndex, spinning]);

  // Smooth spring animation loop
  useEffect(() => {
    let last = performance.now();
    const tick = (now: number) => {
      const dt = Math.min(0.05, (now - last) / 1000);
      last = now;
      const diff = targetRef.current - scrollRef.current;
      if (Math.abs(diff) > 0.002) {
        scrollRef.current += diff * Math.min(1, dt * 14);
        setScrollPos(scrollRef.current);
      } else if (scrollRef.current !== targetRef.current) {
        scrollRef.current = targetRef.current;
        setScrollPos(scrollRef.current);
      }
      animRef.current = requestAnimationFrame(tick);
    };
    animRef.current = requestAnimationFrame(tick);
    return () => {
      if (animRef.current) cancelAnimationFrame(animRef.current);
    };
  }, []);

  const focusIdx = (idx: number, addRecent = false) => {
    if (!filtered.length) return;
    const clamped = Math.max(0, Math.min(filtered.length - 1, idx));
    targetRef.current = clamped;
    setTargetScroll(clamped);
    onSelectPack(filtered[clamped], addRecent);
    playUiSfx('hover', config.hoverSfxEnabled);
  };

  const handleWheel = (e: React.WheelEvent) => {
    if (!filtered.length) return;
    e.preventDefault();
    const step = e.deltaY > 0 ? 1 : -1;
    const next = Math.max(0, Math.min(filtered.length - 1, Math.round(targetRef.current) + step));
    focusIdx(next, false);
  };

  const handlePointerDown = (e: React.PointerEvent) => {
    if ((e.target as HTMLElement).closest('button, input')) return;
    dragStartRef.current = { y: e.clientY, scroll: scrollRef.current, moved: false };
  };

  const handlePointerMove = (e: React.PointerEvent) => {
    const d = dragStartRef.current;
    if (!d) return;
    if (Math.abs(e.clientY - d.y) > 8) d.moved = true;
    if (d.moved && filtered.length) {
      const next = Math.max(
        -0.3,
        Math.min(filtered.length - 0.7, d.scroll - (e.clientY - d.y) / CARD_SPACING_Y)
      );
      scrollRef.current = next;
      targetRef.current = next;
      setScrollPos(next);
    }
  };

  const handlePointerUp = () => {
    const d = dragStartRef.current;
    dragStartRef.current = null;
    if (d?.moved && filtered.length) {
      const snapped = Math.max(0, Math.min(filtered.length - 1, Math.round(scrollRef.current)));
      focusIdx(snapped, false);
    }
  };

  const handleRandomSpin = () => {
    if (!filtered.length) return;
    playUiSfx('select', config.hoverSfxEnabled);
    let target = Math.floor(Math.random() * filtered.length);
    if (filtered.length > 1 && target === focusedIndex) {
      target = (target + 1 + Math.floor(Math.random() * (filtered.length - 1))) % filtered.length;
    }
    setSpinning(true);
    const startPos = scrollRef.current;
    const totalTravel = Math.max(filtered.length * 1.4, 5);
    const duration = 780;
    const t0 = performance.now();

    const stepSpin = (now: number) => {
      const p = Math.min(1, (now - t0) / duration);
      const ease = 1 - Math.pow(1 - p, 3);
      const v = (startPos + totalTravel * ease) % filtered.length;
      scrollRef.current = v;
      targetRef.current = v;
      setScrollPos(v);
      if (p < 1) {
        requestAnimationFrame(stepSpin);
      } else {
        setSpinning(false);
        scrollRef.current = target;
        targetRef.current = target;
        setScrollPos(target);
        setTargetScroll(target);
        onSelectPack(filtered[target], true);
      }
    };
    requestAnimationFrame(stepSpin);
  };

  const focusedPack = focusedIndex >= 0 ? filtered[focusedIndex] : undefined;
  const isPlayingThis = Boolean(focusedPack && previewingPackId === focusedPack.id);

  return (
    <div
      className="aero-sheen flex h-full flex-col rounded-2xl border-2 p-3.5 backdrop-blur-md"
      style={{
        background: palette.panel,
        borderColor: palette.borderSoft,
        boxShadow: `0 14px 36px rgba(0,0,0,0.34), inset 0 1px 0 rgba(255,255,255,0.14)`,
      }}
    >
      {/* Top Bar */}
      <div className="space-y-2.5 shrink-0">
        {/* Search Row */}
        <div className="flex items-center gap-2">
          <div
            className="flex flex-1 items-center gap-2 rounded-xl border px-3 py-1.5"
            style={{
              background: palette.sub,
              borderColor: palette.borderSoft,
            }}
          >
            <Search className="h-4 w-4 shrink-0" style={{ color: palette.muted }} />
            <input
              type="text"
              value={query}
              onChange={(e) => setQuery(e.target.value)}
              placeholder="Search voice packs, authors, lines..."
              className="w-full bg-transparent text-sm outline-none"
              style={{ color: palette.strong }}
            />
          </div>

          <button
            type="button"
            onClick={() => focusedPack && onTogglePreview(focusedPack)}
            disabled={!focusedPack || !focusedPack.clips.length}
            title={isPlayingThis ? 'Stop preview' : 'Preview pack audio clip'}
            className="rounded-xl border px-2.5 py-2 transition hover:brightness-110 disabled:opacity-40"
            style={{
              background: isPlayingThis ? palette.focus : palette.sub,
              borderColor: isPlayingThis ? palette.glow : palette.borderSoft,
              color: palette.strong,
            }}
          >
            {isPlayingThis ? <Square className="h-4 w-4" /> : <Volume2 className="h-4 w-4" />}
          </button>

          <button
            type="button"
            onClick={() => fileInputRef.current?.click()}
            title="Install .zip Voice Pack"
            className="rounded-xl border px-2.5 py-2 transition hover:brightness-110"
            style={{
              background: palette.sub,
              borderColor: palette.borderSoft,
              color: palette.accent,
            }}
          >
            <Upload className="h-4 w-4" />
          </button>
          <input
            ref={fileInputRef}
            type="file"
            accept=".zip"
            className="hidden"
            onChange={(e) => {
              const f = e.target.files?.[0];
              if (f) onUploadZip(f);
              e.target.value = '';
            }}
          />

          <button
            type="button"
            onClick={() => {
              playUiSfx('select', config.hoverSfxEnabled);
              onOpenSettings();
            }}
            title="CV+ Settings & Latency Calibration"
            className="rounded-xl border px-2.5 py-2 transition hover:brightness-110"
            style={{
              background: palette.sub,
              borderColor: palette.borderSoft,
              color: palette.strong,
            }}
          >
            <Settings className="h-4 w-4" />
          </button>
        </div>

        {/* Filter Row */}
        <div className="flex items-center gap-1.5">
          {(['all', 'fav', 'recent'] as const).map((mode) => {
            const active = filterMode === mode;
            const label = mode === 'all' ? 'All' : mode === 'fav' ? '★ Favorites' : 'Recent';
            return (
              <button
                key={mode}
                type="button"
                onClick={() => {
                  playUiSfx('select', config.hoverSfxEnabled);
                  setFilterMode(mode);
                }}
                className="rounded-lg border px-2.5 py-1 text-xs font-bold transition"
                style={{
                  background: active
                    ? `linear-gradient(180deg, ${palette.border}66, ${palette.border}33)`
                    : palette.sub,
                  borderColor: active ? palette.glow : palette.borderSoft,
                  color: active ? palette.strong : palette.body,
                }}
              >
                {label}
              </button>
            );
          })}
          <button
            type="button"
            onClick={handleRandomSpin}
            disabled={!filtered.length}
            className="ml-auto inline-flex items-center gap-1 rounded-lg border px-2.5 py-1 text-xs font-bold transition hover:brightness-110 disabled:opacity-40"
            style={{
              background: palette.sub,
              borderColor: palette.borderSoft,
              color: palette.accent,
            }}
          >
            <Dices className="h-3.5 w-3.5" /> Spin
          </button>
        </div>

        {/* Quick Pre-Roll + Counter Row */}
        <div className="flex items-center justify-between text-xs">
          <div
            className="inline-flex items-center gap-1.5 rounded-lg border px-2 py-1"
            style={{ background: palette.sub, borderColor: palette.borderSoft }}
          >
            <span className="font-semibold" style={{ color: palette.muted }}>
              Pre-Roll:
            </span>
            <button
              type="button"
              onClick={() => onStepPreroll(-0.25)}
              className="rounded p-0.5 hover:bg-white/10"
              style={{ color: palette.body }}
            >
              <Minus className="h-3 w-3" />
            </button>
            <span className="min-w-[44px] text-center font-bold" style={{ color: palette.accent }}>
              {config.enabled && config.prerollSeconds > 0
                ? `${config.prerollSeconds.toFixed(2)}s`
                : 'OFF'}
            </span>
            <button
              type="button"
              onClick={() => onStepPreroll(0.25)}
              className="rounded p-0.5 hover:bg-white/10"
              style={{ color: palette.body }}
            >
              <Plus className="h-3 w-3" />
            </button>
          </div>

          <span className="font-semibold tabular-nums" style={{ color: palette.muted }}>
            {filtered.length ? `${Math.max(1, focusedIndex + 1)} / ${filtered.length}` : `0 / ${packs.length}`}
          </span>
        </div>
      </div>

      {/* Curved Cover-Arc Carousel */}
      <div
        onWheel={handleWheel}
        onPointerDown={handlePointerDown}
        onPointerMove={handlePointerMove}
        onPointerUp={handlePointerUp}
        onPointerLeave={handlePointerUp}
        className="relative mt-3 flex-1 overflow-hidden rounded-xl"
        style={{ touchAction: 'none' }}
      >
        {!filtered.length ? (
          <div
            className="flex h-full flex-col items-center justify-center text-center p-6"
            style={{ color: palette.muted }}
          >
            <p className="text-sm font-semibold">No matching packs found</p>
            <p className="mt-1 text-xs opacity-80">
              Try clearing your search or drop a .zip voice pack onto the window.
            </p>
          </div>
        ) : (
          <div className="relative h-full w-full">
            {filtered.map((pack, i) => {
              const offset = i - scrollPos;
              const dist = Math.abs(offset);
              if (dist > 3.8) return null;

              const scale = Math.max(0.78, 1 - dist * 0.075);
              const arcIndent = Math.pow(Math.min(dist, 3), 1.45) * 13;
              const opacity = Math.max(0.22, 1 - Math.max(0, dist - 0.55) * 0.28);
              const isFocused = i === Math.round(targetScroll);

              return (
                <AeroPackCard
                  key={pack.id}
                  pack={pack}
                  stats={config.stats[pack.id]}
                  isFavorite={config.favoritePacks.includes(pack.id)}
                  isFocused={isFocused}
                  isPreviewing={previewingPackId === pack.id}
                  palette={palette}
                  onSelect={() => focusIdx(i, true)}
                  onDoubleClick={() => onActivatePack(pack)}
                  onToggleFavorite={(e) => {
                    e.stopPropagation();
                    onToggleFavorite(pack.id);
                  }}
                  style={{
                    position: 'absolute',
                    left: `${8 + arcIndent}px`,
                    right: '8px',
                    top: `calc(38% + ${offset * CARD_SPACING_Y}px - 41px)`,
                    height: '82px',
                    transform: `scale(${scale})`,
                    transformOrigin: 'left center',
                    opacity,
                    zIndex: 20 - Math.round(dist * 4),
                  }}
                />
              );
            })}
          </div>
        )}
      </div>
    </div>
  );
};
