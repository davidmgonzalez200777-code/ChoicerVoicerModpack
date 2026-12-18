import React from 'react';
import type { AeroPalette, PrerollState } from '../types/cvplus';

interface MicHealthMeterProps {
  peakDb: number;
  clipping: boolean;
  palette: AeroPalette;
}

export const MicHealthMeter: React.FC<MicHealthMeterProps> = ({
  peakDb,
  clipping,
  palette,
}) => {
  const segments = 16;
  // Map -60 dB .. 0 dB to 0..1
  const norm = Math.max(0, Math.min(1, (peakDb + 60) / 60));
  const lit = Math.round(norm * segments);

  return (
    <div className="flex items-center gap-1" aria-label={`Mic level ${Math.round(peakDb)} dB`}>
      {Array.from({ length: segments }).map((_, i) => {
        const active = i < lit;
        let color = palette.greenOk;
        if (i >= 13) color = palette.redWarn;
        else if (i >= 10) color = palette.gold;
        return (
          <div
            key={i}
            className="h-2.5 flex-1 rounded-sm transition-colors duration-75"
            style={{
              background: active
                ? clipping && i >= 13
                  ? '#ef4444'
                  : color
                : `${palette.muted}24`,
              boxShadow: active && i >= 10 ? `0 0 6px ${color}88` : 'none',
            }}
          />
        );
      })}
    </div>
  );
};

interface CountdownRingProps {
  state: PrerollState;
  remainingSec: number;
  totalSec: number;
  palette: AeroPalette;
}

export const CountdownRing: React.FC<CountdownRingProps> = ({
  state,
  remainingSec,
  totalSec,
  palette,
}) => {
  const size = 44;
  const stroke = 4;
  const r = (size - stroke) / 2;
  const circ = 2 * Math.PI * r;
  const progress =
    state === 'PREROLL' && totalSec > 0
      ? Math.max(0, Math.min(1, 1 - remainingSec / totalSec))
      : state === 'RECORDING'
      ? 1
      : 0;
  const dashOffset = circ * (1 - progress);

  const label =
    state === 'PREROLL'
      ? String(Math.max(1, Math.ceil(remainingSec)))
      : state === 'RECORDING'
      ? 'REC'
      : state === 'TRIMMING'
      ? '...'
      : totalSec > 0
      ? `${totalSec.toFixed(1)}`
      : '0';

  const ringColor =
    state === 'RECORDING'
      ? palette.redWarn
      : state === 'PREROLL'
      ? palette.accent
      : palette.border;

  return (
    <div className="relative flex items-center justify-center shrink-0" style={{ width: size, height: size }}>
      <svg width={size} height={size} className="-rotate-90">
        <circle
          cx={size / 2}
          cy={size / 2}
          r={r}
          fill="none"
          stroke={`${palette.muted}33`}
          strokeWidth={stroke}
        />
        <circle
          cx={size / 2}
          cy={size / 2}
          r={r}
          fill="none"
          stroke={ringColor}
          strokeWidth={stroke}
          strokeDasharray={circ}
          strokeDashoffset={dashOffset}
          strokeLinecap="round"
        />
      </svg>
      <span
        className="absolute text-[11px] font-black tabular-nums"
        style={{ color: state === 'RECORDING' ? palette.redWarn : palette.strong }}
      >
        {label}
      </span>
    </div>
  );
};

interface AdrStreamerOverlayProps {
  visible: boolean;
  progress: number; // 0..1 during preroll
  goFlash: boolean;
  palette: AeroPalette;
}

export const AdrStreamerOverlay: React.FC<AdrStreamerOverlayProps> = ({
  visible,
  progress,
  goFlash,
  palette,
}) => {
  if (!visible && !goFlash) return null;
  const clamped = Math.max(0, Math.min(1, progress));
  return (
    <div className="pointer-events-none absolute inset-0 overflow-hidden z-20">
      {/* Vertical sweeping ADR streamer bar */}
      {!goFlash && (
        <div
          className="absolute inset-y-0 w-2.5"
          style={{
            left: `calc(${clamped * 100}% - 5px)`,
            background: `linear-gradient(90deg, transparent, ${palette.glow}, #ffffff, ${palette.glow}, transparent)`,
            boxShadow: `0 0 24px ${palette.glow}`,
          }}
        />
      )}
      {/* Right-side target anchor line */}
      <div
        className="absolute inset-y-0 right-2 w-0.5 opacity-60"
        style={{ background: palette.greenOk }}
      />
      {/* GO Flash */}
      {goFlash && (
        <div
          className="absolute inset-0 transition-opacity duration-200"
          style={{
            background: `radial-gradient(circle, ${palette.greenOk}44, transparent 70%)`,
            border: `3px solid ${palette.greenOk}`,
          }}
        />
      )}
    </div>
  );
};

interface DualWaveformProps {
  refPeaks: number[];
  takePeaks: number[];
  prerollSec: number;
  clipDurationSec: number;
  state: PrerollState;
  prerollRemainingSec: number;
  playheadNorm: number; // 0..1 across clip
  palette: AeroPalette;
}

export const DualWaveformTimeline: React.FC<DualWaveformProps> = ({
  refPeaks,
  takePeaks,
  prerollSec,
  clipDurationSec,
  state,
  prerollRemainingSec,
  playheadNorm,
  palette,
}) => {
  const preFraction =
    prerollSec > 0 && clipDurationSec > 0
      ? Math.min(0.35, prerollSec / (prerollSec + clipDurationSec))
      : 0;

  const prerollSweep =
    state === 'PREROLL' && prerollSec > 0
      ? Math.max(0, Math.min(1, 1 - prerollRemainingSec / prerollSec))
      : state === 'RECORDING'
      ? 1
      : 0;

  return (
    <div
      className="relative h-24 w-full overflow-hidden rounded-xl border"
      style={{
        background: palette.sub,
        borderColor: palette.borderSoft,
      }}
    >
      <div className="flex h-full w-full">
        {/* Pre-Roll Lead-In Zone */}
        {preFraction > 0 && (
          <div
            className="relative h-full border-r flex flex-col justify-between p-1.5"
            style={{
              width: `${preFraction * 100}%`,
              background: `${palette.border}18`,
              borderColor: palette.glow,
            }}
          >
            <span className="text-[10px] font-bold" style={{ color: palette.accent }}>
              PRE-ROLL (-{prerollSec.toFixed(1)}s)
            </span>
            <div className="text-[10px] font-black text-right" style={{ color: palette.greenOk }}>
              0:00 →
            </div>
            {state === 'PREROLL' && (
              <div
                className="absolute inset-y-0 left-0 pointer-events-none"
                style={{
                  width: `${prerollSweep * 100}%`,
                  background: `${palette.accent}28`,
                  borderRight: `2px solid ${palette.glow}`,
                }}
              />
            )}
          </div>
        )}

        {/* Dual Track Waveforms */}
        <div className="relative flex-1 flex flex-col justify-center gap-1 px-2 py-1.5">
          {/* Reference Waveform (Top) */}
          <div className="flex-1 flex items-center gap-[2px]">
            {refPeaks.map((amp, i) => (
              <div
                key={`ref_${i}`}
                className="flex-1 rounded-full transition-all"
                style={{
                  height: `${Math.max(10, Math.min(100, amp * 100))}%`,
                  background: palette.border,
                  opacity: 0.85,
                }}
              />
            ))}
          </div>

          <div className="h-[1px] w-full opacity-30" style={{ background: palette.muted }} />

          {/* Player Take Waveform (Bottom) */}
          <div className="flex-1 flex items-center gap-[2px]">
            {takePeaks.length ? (
              takePeaks.map((amp, i) => (
                <div
                  key={`take_${i}`}
                  className="flex-1 rounded-full transition-all"
                  style={{
                    height: `${Math.max(8, Math.min(100, amp * 100))}%`,
                    background: palette.greenOk,
                    opacity: 0.9,
                  }}
                />
              ))
            ) : (
              <div className="w-full text-center text-[11px] font-medium" style={{ color: palette.muted }}>
                Press SPACE or Record to capture your take
              </div>
            )}
          </div>

          {/* Playhead */}
          {playheadNorm > 0 && playheadNorm <= 1 && (
            <div
              className="pointer-events-none absolute inset-y-0 w-0.5"
              style={{
                left: `${playheadNorm * 100}%`,
                background: palette.gold,
                boxShadow: `0 0 8px ${palette.gold}`,
              }}
            />
          )}
        </div>
      </div>
    </div>
  );
};
