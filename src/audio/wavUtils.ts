/**
 * Port of WavTrimmer.gd & VoiceSafetyLimiter.gd to Float32 PCM in the browser.
 * Preserves exact dB math, soft-knee limiting, end-anchored pre-roll trimming,
 * ±nudge ms re-slicing, and WAV RIFF export.
 */

export const AUTO_LEVEL_TARGET_DB = -2.0;
export const AUTO_LEVEL_MAX_GAIN_DB = 12.0;
export const SOFT_LIMIT_KNEE_DB = -4.0;
export const SOFT_LIMIT_CEILING_LIN = 27500 / 32768; // ~0.8392

export function dbToLinear(db: number): number {
  return Math.pow(10, db / 20);
}

export function linearToDb(linear: number): number {
  return 20 * Math.log10(Math.max(linear, 0.00001));
}

export function measureLevels(
  samples: Float32Array,
  rmsStep: number = 32
): { peakDb: number; rmsDb: number; peakLinear: number; rmsLinear: number } {
  if (!samples.length) {
    return { peakDb: -80, rmsDb: -80, peakLinear: 0, rmsLinear: 0 };
  }
  let peakLinear = 0;
  let rmsSum = 0;
  let rmsCount = 0;
  const step = Math.max(1, rmsStep);
  for (let i = 0; i < samples.length; i++) {
    const abs = Math.abs(samples[i]);
    if (abs > peakLinear) peakLinear = abs;
    if (i % step === 0) {
      rmsSum += samples[i] * samples[i];
      rmsCount++;
    }
  }
  const rmsLinear = Math.sqrt(rmsSum / Math.max(1, rmsCount));
  return {
    peakDb: peakLinear > 0 ? Math.max(-80, linearToDb(peakLinear)) : -80,
    rmsDb: rmsLinear > 0 ? Math.max(-80, linearToDb(rmsLinear)) : -80,
    peakLinear,
    rmsLinear,
  };
}

export function fadeInSamples(
  samples: Float32Array,
  sampleRate: number,
  fadeInMs: number
): Float32Array {
  if (!samples.length || fadeInMs <= 0 || sampleRate <= 0) return samples;
  const out = new Float32Array(samples);
  const fadeFrames = Math.min(out.length, Math.round((fadeInMs * sampleRate) / 1000));
  if (fadeFrames <= 0) return out;
  for (let i = 0; i < fadeFrames; i++) {
    out[i] *= i / fadeFrames;
  }
  return out;
}

export function trimPreroll(
  rawSamples: Float32Array,
  sampleRate: number,
  actualPrerollSec: number,
  latencyOffsetSec: number,
  targetClipDuration: number = 0,
  fadeInMs: number = 6,
  nudgeMs: number = 0,
  padToDuration: boolean = false
): Float32Array {
  if (!rawSamples.length || sampleRate <= 0) return rawSamples;
  const startFrame = Math.round(
    (actualPrerollSec + latencyOffsetSec + nudgeMs * 0.001) * sampleRate
  );

  let sliced: Float32Array;
  if (padToDuration && targetClipDuration > 0) {
    const length = Math.max(1, Math.round(targetClipDuration * sampleRate));
    sliced = new Float32Array(length);
    const destOffset = startFrame < 0 ? Math.min(-startFrame, length) : 0;
    const srcStart = Math.max(startFrame, 0);
    const copyCount = Math.min(rawSamples.length - srcStart, length - destOffset);
    if (copyCount > 0) {
      sliced.set(rawSamples.subarray(srcStart, srcStart + copyCount), destOffset);
    }
  } else {
    const clampedStart = Math.max(startFrame, 0);
    if (clampedStart >= rawSamples.length) {
      return new Float32Array(Math.min(rawSamples.length, Math.round(sampleRate * 0.1)));
    }
    let end = rawSamples.length;
    if (targetClipDuration > 0) {
      end = Math.min(end, clampedStart + Math.max(1, Math.round(targetClipDuration * sampleRate)));
    }
    sliced = rawSamples.slice(clampedStart, end);
  }
  return fadeInSamples(sliced, sampleRate, fadeInMs);
}

export function trimEndAnchored(params: {
  rawSamples: Float32Array;
  sampleRate: number;
  goTimeMs: number;
  stopTimeMs: number;
  wallPrerollSec: number;
  latencyOffsetSec: number;
  outputLatencySec: number;
  targetClipDuration: number;
  fadeInMs?: number;
  nudgeMs?: number;
}): {
  samples: Float32Array;
  rawDurationSec: number;
  activeDurationSec: number;
  measuredPrerollSec: number;
  trimSec: number;
  outputDurationSec: number;
} {
  const {
    rawSamples,
    sampleRate,
    goTimeMs,
    stopTimeMs,
    wallPrerollSec,
    latencyOffsetSec,
    outputLatencySec,
    targetClipDuration,
    fadeInMs = 6,
    nudgeMs = 0,
  } = params;

  const rawDurationSec = rawSamples.length / Math.max(1, sampleRate);
  const activeDurationSec = Math.max(0, (stopTimeMs - goTimeMs) / 1000);
  let measuredPrerollSec = Math.max(0, rawDurationSec - activeDurationSec);
  if (rawDurationSec <= activeDurationSec + 0.02) {
    measuredPrerollSec = Math.max(0, wallPrerollSec);
  }
  const trimSec = Math.max(0, measuredPrerollSec + latencyOffsetSec + outputLatencySec);
  const samples = trimPreroll(
    rawSamples,
    sampleRate,
    trimSec,
    0,
    targetClipDuration,
    fadeInMs,
    nudgeMs,
    targetClipDuration > 0
  );
  const outputDurationSec =
    targetClipDuration > 0
      ? targetClipDuration
      : Math.max(0, rawDurationSec - trimSec);

  return {
    samples,
    rawDurationSec,
    activeDurationSec,
    measuredPrerollSec,
    trimSec,
    outputDurationSec,
  };
}

function softLimitAndFade(
  samples: Float32Array,
  sampleRate: number,
  gain: number,
  fadeOutMs: number
): Float32Array {
  if (!samples.length) return samples;
  const out = new Float32Array(samples.length);
  const fadeFrames = Math.min(samples.length, Math.max(0, Math.round(fadeOutMs * sampleRate * 0.001)));
  const knee = dbToLinear(SOFT_LIMIT_KNEE_DB);
  const kneeRange = Math.max(0.0001, SOFT_LIMIT_CEILING_LIN - knee);

  for (let i = 0; i < samples.length; i++) {
    let level = gain;
    if (fadeFrames > 0 && i >= samples.length - fadeFrames) {
      level *= (samples.length - i - 1) / fadeFrames;
    }
    let sample = samples[i] * level;
    const mag = Math.abs(sample);
    if (mag > knee) {
      const limited = Math.min(
        SOFT_LIMIT_CEILING_LIN,
        knee + kneeRange * Math.tanh((mag - knee) / kneeRange)
      );
      sample = Math.sign(sample) * limited;
    }
    out[i] = Math.max(-SOFT_LIMIT_CEILING_LIN, Math.min(SOFT_LIMIT_CEILING_LIN, sample));
  }
  return out;
}

export function autoLevelSamples(
  samples: Float32Array,
  sampleRate: number,
  fadeOutMs: number = 8
): Float32Array {
  const levels = measureLevels(samples);
  if (levels.rmsLinear <= 0.00001) return samples;
  const gain = dbToLinear(Math.min(AUTO_LEVEL_MAX_GAIN_DB, AUTO_LEVEL_TARGET_DB - levels.peakDb));
  return softLimitAndFade(samples, sampleRate, gain, fadeOutMs);
}

/**
 * VoiceSafetyLimiter.gd port: hard ceiling (-2 dBFS default), soft knee, exact bypass below ceiling.
 */
export function applyVoiceSafetyLimiter(
  samples: Float32Array,
  ceilingDb: number = -2.0,
  enabled: boolean = true
): Float32Array {
  if (!enabled || !samples.length) return samples;
  const ceiling = Math.min(0.95, Math.max(0.01, dbToLinear(ceilingDb)));
  let peak = 0;
  for (let i = 0; i < samples.length; i++) {
    const a = Math.abs(samples[i]);
    if (a > peak) peak = a;
  }
  if (peak <= ceiling || !Number.isFinite(peak)) return samples;

  const gain = ceiling / peak;
  const knee = ceiling * 0.55;
  const kneeRange = Math.max(0.0001, ceiling - knee);
  const out = new Float32Array(samples.length);
  for (let i = 0; i < samples.length; i++) {
    let v = samples[i] * gain;
    const mag = Math.abs(v);
    if (mag > knee) {
      v = Math.sign(v) * (knee + kneeRange * Math.tanh((mag - knee) / kneeRange));
    }
    out[i] = Math.max(-0.999, Math.min(0.999, v));
  }
  return out;
}

export function encodeWavBlob(samples: Float32Array, sampleRate: number): Blob {
  const buffer = new ArrayBuffer(44 + samples.length * 2);
  const view = new DataView(buffer);
  const writeStr = (offset: number, s: string) => {
    for (let i = 0; i < s.length; i++) view.setUint8(offset + i, s.charCodeAt(i));
  };
  writeStr(0, 'RIFF');
  view.setUint32(4, 36 + samples.length * 2, true);
  writeStr(8, 'WAVE');
  writeStr(12, 'fmt ');
  view.setUint32(16, 16, true);
  view.setUint16(20, 1, true); // PCM
  view.setUint16(22, 1, true); // mono
  view.setUint32(24, sampleRate, true);
  view.setUint32(28, sampleRate * 2, true);
  view.setUint16(32, 2, true);
  view.setUint16(34, 16, true);
  writeStr(36, 'data');
  view.setUint32(40, samples.length * 2, true);

  let pos = 44;
  for (let i = 0; i < samples.length; i++) {
    const s = Math.max(-1, Math.min(1, samples[i]));
    view.setInt16(pos, s < 0 ? Math.round(s * 32768) : Math.round(s * 32767), true);
    pos += 2;
  }
  return new Blob([buffer], { type: 'audio/wav' });
}

export function extractPeaks(samples: Float32Array, binCount: number): number[] {
  if (!samples.length || binCount <= 0) return new Array(binCount).fill(0);
  const peaks: number[] = new Array(binCount).fill(0);
  const step = samples.length / binCount;
  for (let b = 0; b < binCount; b++) {
    const start = Math.floor(b * step);
    const end = Math.min(samples.length, Math.max(start + 1, Math.floor((b + 1) * step)));
    let maxAmp = 0;
    const stride = Math.max(1, Math.floor((end - start) / 24));
    for (let i = start; i < end; i += stride) {
      const a = Math.abs(samples[i]);
      if (a > maxAmp) maxAmp = a;
    }
    peaks[b] = maxAmp;
  }
  return peaks;
}
