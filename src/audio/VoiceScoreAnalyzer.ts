import type { VoiceScoreResult } from '../types/cvplus';
import { linearToDb } from './wavUtils';

const ANALYSIS_RATE = 8000;
const PITCH_RATE = 4000;
const ENVELOPE_HOP = 160; // 20 ms at 8 kHz
const MAX_LAG_FRAMES = 12; // ±240 ms
const WEIGHTS = [0.25, 0.25, 0.2, 0.2, 0.1] as const;

export function rankForScore(score: number): string {
  if (score >= 95) return 'S+';
  if (score >= 90) return 'S';
  if (score >= 85) return 'A+';
  if (score >= 80) return 'A';
  if (score >= 75) return 'B+';
  if (score >= 70) return 'B';
  if (score >= 55) return 'C';
  return 'D';
}

export function resampleMono(
  samples: Float32Array,
  sourceRate: number,
  targetRate: number = ANALYSIS_RATE
): Float32Array {
  if (!samples.length || sourceRate <= 0) return new Float32Array(0);
  if (sourceRate === targetRate) return samples;
  const outCount = Math.max(1, Math.round((samples.length * targetRate) / sourceRate));
  const out = new Float32Array(outCount);
  const step = sourceRate / targetRate;
  for (let i = 0; i < outCount; i++) {
    const pos = i * step;
    const idx = Math.min(Math.floor(pos), samples.length - 1);
    const next = Math.min(idx + 1, samples.length - 1);
    out[i] = samples[idx] + (samples[next] - samples[idx]) * (pos - idx);
  }
  return out;
}

export function analyzeVoiceTake(
  referenceRaw: Float32Array,
  referenceRate: number,
  playerRaw: Float32Array,
  playerRate: number
): VoiceScoreResult {
  const started = performance.now();
  const reference = resampleMono(referenceRaw, referenceRate, ANALYSIS_RATE);
  const player = resampleMono(playerRaw, playerRate, ANALYSIS_RATE);

  if (reference.length < ENVELOPE_HOP || player.length < ENVELOPE_HOP) {
    return emptyResult('Record a complete take to receive a score.', started);
  }

  const refEnv = computeEnvelope(reference);
  const playerEnv = computeEnvelope(player);
  const refActive = computeActivityMask(refEnv);
  const playerActive = computeActivityMask(playerEnv);

  if (!refActive.length || !playerActive.length) {
    return emptyResult('No clear voice detected in this take.', started);
  }

  const timing = computeTimingScore(refEnv, playerEnv, refActive, playerActive);
  const offsetFrames = timing.lag;
  const offsetMs = offsetFrames * 20;
  const pitch = computePitchScore(reference, player, refActive, playerActive, offsetFrames);
  const energy = computeEnergyScore(refEnv, playerEnv, offsetFrames);
  const timbre = computeTimbreScore(reference, player);
  const cleanliness = computeCleanliness(player);

  const raw =
    timing.score * WEIGHTS[0] +
    pitch.score * WEIGHTS[1] +
    energy * WEIGHTS[2] +
    timbre * WEIGHTS[3] +
    cleanliness.score * WEIGHTS[4];

  let total = Math.max(0, Math.min(100, raw));
  if (cleanliness.silent) {
    total = Math.min(total, 4);
  }

  const roundTenth = (v: number) => Math.round(v * 10) / 10;
  const result: VoiceScoreResult = {
    scorePercent: roundTenth(total),
    rank: rankForScore(total),
    timing: roundTenth(timing.score),
    pitch: roundTenth(pitch.score),
    energy: roundTenth(energy),
    timbre: roundTenth(timbre),
    cleanliness: roundTenth(cleanliness.score),
    timingOffsetMs: offsetMs,
    clipped: cleanliness.clipped,
    silent: cleanliness.silent,
    durationMs: Math.round((performance.now() - started) * 10) / 10,
    coachTips: [],
  };
  result.coachTips = buildCoachTips(result, pitch.registerDiff, cleanliness);
  return result;
}

function emptyResult(message: string, startedMs: number): VoiceScoreResult {
  return {
    scorePercent: 0,
    rank: 'D',
    timing: 0,
    pitch: 0,
    energy: 0,
    timbre: 0,
    cleanliness: 0,
    timingOffsetMs: 0,
    clipped: false,
    silent: true,
    durationMs: Math.round((performance.now() - startedMs) * 10) / 10,
    coachTips: [message],
  };
}

function computeEnvelope(samples: Float32Array): Float32Array {
  const count = Math.floor(samples.length / ENVELOPE_HOP);
  const env = new Float32Array(count);
  for (let i = 0; i < count; i++) {
    let sum = 0;
    const start = i * ENVELOPE_HOP;
    for (let j = 0; j < ENVELOPE_HOP; j++) {
      const v = samples[start + j];
      sum += v * v;
    }
    env[i] = Math.sqrt(sum / ENVELOPE_HOP);
  }
  return env;
}

function computeActivityMask(env: Float32Array): Uint8Array {
  if (!env.length) return new Uint8Array(0);
  const sorted = Array.from(env).sort((a, b) => a - b);
  const noise = sorted[Math.floor(sorted.length * 0.2)] ?? 0;
  const loud = sorted[Math.min(sorted.length - 1, Math.floor(sorted.length * 0.95))] ?? 0;
  const threshold = Math.max(0.0025, Math.max(noise * 3.5, loud * 0.075));
  const mask = new Uint8Array(env.length);
  let active = 0;
  for (let i = 0; i < env.length; i++) {
    mask[i] = env[i] >= threshold ? 1 : 0;
    active += mask[i];
  }
  if (active < 2 || loud < 0.003) return new Uint8Array(0);
  return mask;
}

function computeTimingScore(
  refEnv: Float32Array,
  playerEnv: Float32Array,
  refMask: Uint8Array,
  playerMask: Uint8Array
): { score: number; lag: number } {
  let bestLag = 0;
  let bestCorrelation = -1;
  for (let lag = -MAX_LAG_FRAMES; lag <= MAX_LAG_FRAMES; lag++) {
    const a: number[] = [];
    const b: number[] = [];
    for (let i = 0; i < refEnv.length; i++) {
      const j = i + lag;
      if (j < 0 || j >= playerEnv.length) continue;
      if (refMask[i] === 0 && playerMask[j] === 0) continue;
      a.push(refEnv[i]);
      b.push(playerEnv[j]);
    }
    const corr = correlation(a, b);
    if (corr > bestCorrelation) {
      bestCorrelation = corr;
      bestLag = lag;
    }
  }
  let both = 0;
  let total = 0;
  for (let i = 0; i < refMask.length; i++) {
    const j = i + bestLag;
    if (j < 0 || j >= playerMask.length) continue;
    if (refMask[i] === 1 || playerMask[j] === 1) {
      total++;
      if (refMask[i] === 1 && playerMask[j] === 1) both++;
    }
  }
  const coverage = both / Math.max(1, total);
  const score = Math.max(0, Math.min(100, (bestCorrelation * 0.78 + coverage * 0.22) * 100));
  return { score, lag: bestLag };
}

function correlation(a: number[], b: number[]): number {
  if (a.length < 2 || a.length !== b.length) return 0;
  let meanA = 0;
  let meanB = 0;
  for (let i = 0; i < a.length; i++) {
    meanA += a[i];
    meanB += b[i];
  }
  meanA /= a.length;
  meanB /= b.length;
  let dot = 0;
  let ea = 0;
  let eb = 0;
  for (let i = 0; i < a.length; i++) {
    const da = a[i] - meanA;
    const db = b[i] - meanB;
    dot += da * db;
    ea += da * da;
    eb += db * db;
  }
  if (ea < 1e-7 || eb < 1e-7) return 0;
  return Math.max(-1, Math.min(1, dot / Math.sqrt(ea * eb)));
}

function computePitchScore(
  reference: Float32Array,
  player: Float32Array,
  refMask: Uint8Array,
  playerMask: Uint8Array,
  lag: number
): { score: number; registerDiff: number } {
  const refPitch = pitchContour(reference, refMask, lag, false);
  const playerPitch = pitchContour(player, playerMask, lag, true);
  const refVals: number[] = [];
  const playerVals: number[] = [];
  const count = Math.min(refPitch.length, playerPitch.length);
  for (let i = 0; i < count; i++) {
    if (refPitch[i] > 0 && playerPitch[i] > 0) {
      refVals.push((12 * Math.log(refPitch[i] / 440)) / Math.LN2);
      playerVals.push((12 * Math.log(playerPitch[i] / 440)) / Math.LN2);
    }
  }
  if (refVals.length < 3) {
    return { score: 85, registerDiff: 0 };
  }
  const inflection = (correlation(refVals, playerVals) * 0.5 + 0.5) * 100;
  const registerDiff = Math.abs(median(refVals) - median(playerVals));
  const register = Math.max(0, Math.min(100, 100 - registerDiff * 7.5));
  return { score: inflection * 0.7 + register * 0.3, registerDiff };
}

function pitchContour(
  samples: Float32Array,
  mask: Uint8Array,
  lag: number,
  isPlayer: boolean
): Float32Array {
  const ratio = ANALYSIS_RATE / PITCH_RATE;
  const frameSize = 120; // 30 ms at 4 kHz
  const maskOffset = isPlayer ? lag * (ENVELOPE_HOP / ratio) : 0;
  const frameCount = Math.max(0, Math.floor(((samples.length / ANALYSIS_RATE) * PITCH_RATE) / frameSize));
  const pitch = new Float32Array(frameCount);
  const frame = new Float32Array(frameSize);

  for (let fi = 0; fi < frameCount; fi++) {
    let envIdx = Math.floor((fi * frameSize) / (ENVELOPE_HOP / ratio));
    if (isPlayer) envIdx -= lag;
    if (envIdx < 0 || envIdx >= mask.length || mask[envIdx] === 0) continue;
    const start = fi * frameSize * ratio + maskOffset * ratio;
    if (start < 0 || start + frameSize * ratio > samples.length) continue;

    let energy = 0;
    for (let i = 0; i < frameSize; i++) {
      let sum = 0;
      for (let j = 0; j < ratio; j++) sum += samples[start + i * ratio + j];
      frame[i] = sum / ratio;
      energy += frame[i] * frame[i];
    }
    if (energy / frameSize < 0.00002) continue;
    pitch[fi] = autocorrelationF0(frame);
  }
  return pitch;
}

function autocorrelationF0(frame: Float32Array): number {
  const minLag = 7; // 550 Hz
  const maxLag = Math.min(53, frame.length - 2); // 75 Hz
  if (maxLag <= minLag) return 0;
  let bestLag = 0;
  let bestCorr = 0;
  for (let lag = minLag; lag <= maxLag; lag++) {
    let dot = 0;
    let le = 0;
    let re = 0;
    for (let i = 0; i < frame.length - lag; i++) {
      const a = frame[i];
      const b = frame[i + lag];
      dot += a * b;
      le += a * a;
      re += b * b;
    }
    const denom = Math.sqrt(le * re);
    if (denom < 1e-6) continue;
    const corr = dot / denom;
    if (corr > bestCorr) {
      bestCorr = corr;
      bestLag = lag;
    }
  }
  if (bestLag === 0 || bestCorr < 0.34) return 0;
  return PITCH_RATE / bestLag;
}

function median(values: number[]): number {
  const sorted = [...values].sort((a, b) => a - b);
  return sorted[Math.floor(sorted.length / 2)] ?? 0;
}

function computeEnergyScore(
  refEnv: Float32Array,
  playerEnv: Float32Array,
  lag: number
): number {
  let refPeak = 0;
  let playerPeak = 0;
  for (const v of refEnv) if (v > refPeak) refPeak = v;
  for (const v of playerEnv) if (v > playerPeak) playerPeak = v;
  if (refPeak < 0.0001 || playerPeak < 0.0001) return 0;

  let dot = 0;
  let ea = 0;
  let eb = 0;
  let count = 0;
  for (let i = 0; i < refEnv.length; i++) {
    const j = i + lag;
    if (j < 0 || j >= playerEnv.length) continue;
    const a = refEnv[i] / refPeak;
    const b = playerEnv[j] / playerPeak;
    dot += a * b;
    ea += a * a;
    eb += b * b;
    count++;
  }
  if (count < 2 || ea < 1e-6 || eb < 1e-6) return 0;
  return Math.max(0, Math.min(100, (dot / Math.sqrt(ea * eb)) * 100));
}

function computeTimbreScore(reference: Float32Array, player: Float32Array): number {
  const ra = timbreFeatures(reference);
  const rb = timbreFeatures(player);
  let dot = 0;
  let ea = 0;
  let eb = 0;
  for (let i = 0; i < ra.length; i++) {
    dot += ra[i] * rb[i];
    ea += ra[i] * ra[i];
    eb += rb[i] * rb[i];
  }
  if (ea < 1e-6 || eb < 1e-6) return 0;
  return Math.max(0, Math.min(100, (dot / Math.sqrt(ea * eb)) * 100));
}

function timbreFeatures(samples: Float32Array): number[] {
  const TAU = Math.PI * 2;
  const step = samples.length > 8000 ? 2 : 1;
  const a300 = 1 - Math.exp((-TAU * 300) / ANALYSIS_RATE);
  const a900 = 1 - Math.exp((-TAU * 900) / ANALYSIS_RATE);
  const a2800 = 1 - Math.exp((-TAU * 2800) / ANALYSIS_RATE);

  let low = 0;
  let midLow = 0;
  let midHigh = 0;
  let lowE = 0;
  let b1E = 0;
  let b2E = 0;
  let b3E = 0;
  let zcr = 0;
  let prev = samples[0] ?? 0;

  for (let i = 0; i < samples.length; i += step) {
    const v = samples[i];
    low += a300 * (v - low);
    midLow += a900 * (v - midLow);
    midHigh += a2800 * (v - midHigh);
    const b1 = midLow - low;
    const b2 = midHigh - midLow;
    const b3 = v - midHigh;
    lowE += low * low;
    b1E += b1 * b1;
    b2E += b2 * b2;
    b3E += b3 * b3;
    if (v >= 0 !== prev >= 0) zcr += 1;
    prev = v;
  }
  const total = lowE + b1E + b2E + b3E * 2 + 1e-6;
  const count = Math.max(1, samples.length);
  return [
    Math.sqrt(lowE / total),
    Math.sqrt(b1E / total),
    Math.sqrt(b2E / total),
    Math.sqrt(b3E / total),
    Math.max(0, Math.min(1, ((zcr * step) / count) * 8)),
  ];
}

function computeCleanliness(samples: Float32Array): {
  score: number;
  silent: boolean;
  clipped: boolean;
  rmsDb: number;
  peakDb: number;
} {
  let sum = 0;
  let peak = 0;
  let clipped = 0;
  for (let i = 0; i < samples.length; i++) {
    const mag = Math.abs(samples[i]);
    sum += samples[i] * samples[i];
    if (mag > peak) peak = mag;
    if (mag >= 0.995) clipped++;
  }
  const rms = Math.sqrt(sum / samples.length);
  const rmsDb = linearToDb(rms);
  const peakDb = linearToDb(peak);
  const clippedRatio = clipped / samples.length;
  const silent = rmsDb < -50;
  let score = 100;
  if (rmsDb < -36) {
    score = Math.max(0, Math.min(100, ((rmsDb + 50) / 14) * 100));
  } else if (peakDb > -1) {
    score = Math.max(45, Math.min(100, 100 - (peakDb + 1) * 20));
  }
  if (clippedRatio > 0.02) {
    score = Math.min(score, Math.max(0, Math.min(45, 45 - (clippedRatio - 0.02) * 250)));
  }
  return {
    score,
    silent,
    clipped: clippedRatio > 0.02 || peakDb > -0.5,
    rmsDb,
    peakDb,
  };
}

function buildCoachTips(
  result: VoiceScoreResult,
  registerDiff: number,
  cleanliness: { silent: boolean; clipped: boolean }
): string[] {
  const tips: string[] = [];
  if (cleanliness.silent) {
    return ['No voice was detected. Check the selected input and speak closer to the mic.'];
  }
  if (cleanliness.clipped) {
    tips.push('Lower the mic input or move back slightly to remove hard clipping.');
  }
  const scores: Array<[string, number]> = [
    ['Timing & Cadence', result.timing],
    ['Pitch & Intonation', result.pitch],
    ['Energy & Emotion', result.energy],
    ['Vocal Tone', result.timbre],
    ['Clean Delivery', result.cleanliness],
  ];
  scores.sort((a, b) => a[1] - b[1]);
  const lowest = scores[0][0];
  const offset = Math.round(result.timingOffsetMs);

  switch (lowest) {
    case 'Timing & Cadence':
      if (Math.abs(offset) >= 25) {
        tips.push(
          `You entered about ${offset >= 0 ? `+${offset}` : offset}ms. Use Sync Nudge and aim for the 0:00 cue.`
        );
      } else {
        tips.push('Match the reference pauses and sentence rhythm more closely.');
      }
      break;
    case 'Pitch & Intonation':
      if (registerDiff > 4) {
        tips.push('Try a register closer to the original, or focus on copying its rises and falls.');
      } else {
        tips.push('Follow the original pitch rises and falls more closely.');
      }
      break;
    case 'Energy & Emotion':
      tips.push('Copy the loud and quiet moments: builds, whispers, and emotional peaks.');
      break;
    case 'Vocal Tone':
      tips.push('Relax your mouth and throat to get closer to the original vocal color.');
      break;
    default:
      tips.push('Aim for a clear, steady voice without background noise or clipping.');
      break;
  }

  if (Math.abs(offset) >= 20 && lowest !== 'Timing & Cadence') {
    tips.push(`Average timing offset: ${offset >= 0 ? `+${offset}` : offset}ms.`);
  }
  if (!tips.length) {
    tips.push('Excellent take. Keep that same energy and placement.');
  }
  return tips.slice(0, 3);
}
