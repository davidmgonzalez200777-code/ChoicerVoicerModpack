import type { VoiceFxPreset } from '../types/cvplus';

export const VOICE_FX_PRESETS: VoiceFxPreset[] = [
  'Clean',
  'Phone / Radio',
  'Megaphone',
  'Muffled / Underwater',
  'Cave / Reverb',
  'High Pitch',
  'Deep Pitch',
  'Crispy 360 Mic',
];

const TAU = Math.PI * 2;

export function processVoiceFx(
  samples: Float32Array,
  sampleRate: number,
  preset: VoiceFxPreset
): Float32Array {
  if (preset === 'Clean' || !samples.length || sampleRate <= 0) {
    return samples;
  }
  const out = new Float32Array(samples);
  switch (preset) {
    case 'Phone / Radio':
      applyBandpass(out, sampleRate, 420, 2900, false, false);
      break;
    case 'Megaphone':
      applyBandpass(out, sampleRate, 650, 2700, true, false);
      break;
    case 'Crispy 360 Mic':
      applyBandpass(out, sampleRate, 390, 2450, false, true);
      break;
    case 'Muffled / Underwater':
      applyUnderwater(out, sampleRate);
      break;
    case 'Cave / Reverb':
      applyCave(out, sampleRate);
      break;
    case 'High Pitch':
      applyPitchShift(out, sampleRate, 1.3);
      break;
    case 'Deep Pitch':
      applyPitchShift(out, sampleRate, 0.76);
      break;
  }
  return out;
}

function applyBandpass(
  data: Float32Array,
  rate: number,
  lowHz: number,
  highHz: number,
  megaphone: boolean,
  crush: boolean
): void {
  const hp = Math.exp((-TAU * lowHz) / rate);
  const lp = 1 - Math.exp((-TAU * highHz) / rate);
  const dcCut = 1 - Math.exp((-TAU * 90) / rate);
  const delay = Math.max(1, Math.round(rate * 0.035));
  const driveBias = Math.tanh(0.22);

  let low = 0;
  let mid = 0;
  let dc = 0;
  let phase = rate;
  let held = 0;
  let seed = 7919;

  for (let i = 0; i < data.length; i++) {
    const x = data[i];
    low = x + hp * (low - x);
    mid += lp * (x - low - mid);

    if (crush) {
      if (phase >= rate) {
        phase -= rate;
        held = (Math.max(-32, Math.min(31, Math.round(Math.tanh(mid * 8) * 44))) * 1024) / 32768;
      }
      phase += Math.min(rate, 7500);
      data[i] = held;
      continue;
    }

    let y: number;
    if (megaphone) {
      const driven = Math.tanh(4.8 * mid + 0.22) - driveBias;
      dc += dcCut * (driven - dc);
      y = (driven - dc) * 0.8;
      if (i >= delay) {
        y += data[i - delay] * 0.14;
      }
    } else {
      seed = (1664525 * seed + 1013904223) >>> 0;
      const hiss = (seed / 2147483648 - 1) * 0.0009;
      y = Math.tanh(mid * 1.8) * 0.86 + hiss;
    }
    data[i] = Math.max(-1, Math.min(1, y));
  }
}

function applyUnderwater(data: Float32Array, rate: number): void {
  const k = Math.tan(Math.PI * Math.min(520 / rate, 0.45));
  const norm = 1 / (1 + Math.SQRT2 * k + k * k);
  const b0 = k * k * norm;
  const a1 = 2 * (k * k - 1) * norm;
  const a2 = (1 - Math.SQRT2 * k + k * k) * norm;
  let z1 = 0;
  let z2 = 0;
  for (let i = 0; i < data.length; i++) {
    const input = data[i] * b0;
    const y = input + z1;
    z1 = 2 * input + z2 - a1 * y;
    z2 = input - a2 * y;
    data[i] = Math.tanh(y * 1.45) * (29300 / 32768);
  }
}

function applyCave(data: Float32Array, rate: number): void {
  const tapA = Math.max(1, Math.round(rate * 0.0413));
  const tapB = Math.max(1, Math.round(rate * 0.0737));
  const tapC = Math.max(1, Math.round(rate * 0.1091));
  const tapD = Math.max(1, Math.round(rate * 0.1477));
  const damp = 1 - Math.exp((-TAU * 4000) / rate);
  const tail = Math.max(1, Math.round(rate * 0.008));

  const a = new Float32Array(tapA);
  const b = new Float32Array(tapB);
  const c = new Float32Array(tapC);
  const d = new Float32Array(tapD);
  let fa = 0;
  let fb = 0;
  let fc = 0;
  let fd = 0;

  for (let i = 0; i < data.length; i++) {
    const x = data[i];
    const ia = i % tapA;
    const ib = i % tapB;
    const ic = i % tapC;
    const id = i % tapD;
    fa += damp * (a[ia] - fa);
    fb += damp * (b[ib] - fb);
    fc += damp * (c[ic] - fc);
    fd += damp * (d[id] - fd);
    a[ia] = x + fa * 0.84;
    b[ib] = x + fb * 0.74;
    c[ic] = x + fc * 0.64;
    d[id] = x + fd * 0.55;
    let wet = (fa + fb + fc + fd) * 0.2;
    if (data.length - i <= tail) {
      wet *= Math.max(0, data.length - i - 1) / tail;
    }
    let y = 0.82 * x + wet;
    if (Math.abs(y) > 0.85) {
      y = Math.sign(y) * (0.85 + 0.15 * Math.tanh((Math.abs(y) - 0.85) / 0.15));
    }
    data[i] = Math.max(-1, Math.min(1, y));
  }
}

function applyPitchShift(data: Float32Array, rate: number, ratio: number): void {
  const frames = data.length;
  if (frames < 2) return;
  const hop = Math.min(Math.max(1, Math.round((rate * 0.022) / 50)) * 50, frames);
  const advance = Math.round(hop * ratio);
  const radius = Math.min(Math.round(rate * 0.0055), Math.floor(hop * 0.3));
  const coarseStep = Math.max(1, Math.round(rate / 8000));
  const pad = 2 * hop + 2;

  const src = new Float32Array(frames + 2 * pad);
  src.set(data, pad);

  const blend = new Float32Array(hop);
  for (let j = 0; j < hop; j++) {
    blend[j] = 0.5 - 0.5 * Math.cos((Math.PI * j) / hop);
  }

  let outgoing = pad;
  for (let block = 0; block < frames; block += hop) {
    const nominal = pad + block + hop - advance;
    const incoming = matchGrain(src, outgoing, nominal, radius, coarseStep, advance);
    const limit = Math.min(hop, frames - block);
    for (let j = 0; j < limit; j++) {
      const pos = j * ratio;
      const whole = Math.floor(pos);
      const frac = pos - whole;
      const ia = outgoing + whole;
      const ib = incoming + whole;
      const a = src[ia] + (src[ia + 1] - src[ia]) * frac;
      const b = src[ib] + (src[ib + 1] - src[ib]) * frac;
      data[block + j] = a + (b - a) * blend[j];
    }
    outgoing = incoming + advance;
  }
}

function matchGrain(
  src: Float32Array,
  reference: number,
  nominal: number,
  radius: number,
  stepInit: number,
  span: number
): number {
  if (radius < 2) return nominal;
  const first = Math.floor(span * 0.25);
  const last = Math.floor(span * 0.75);
  const skip = Math.max(1, Math.floor(span / 96));
  let best = nominal;
  let bestCost = Infinity;
  let start = -radius;
  let end = radius;
  let step = stepInit;

  for (let pass = 0; pass < 2; pass++) {
    for (let offset = start; offset <= end; offset += step) {
      let diff = 0;
      let energy = 1e-6;
      for (let i = first; i < last; i += skip) {
        const a = src[reference + i] ?? 0;
        const b = src[nominal + offset + i] ?? 0;
        diff += (a - b) * (a - b);
        energy += a * a + b * b;
      }
      const cost = diff / energy + 0.08 * ((offset * offset) / (radius * radius));
      if (cost < bestCost) {
        best = nominal + offset;
        bestCost = cost;
      }
    }
    if (step === 1) break;
    start = Math.max(-radius, best - nominal - step);
    end = Math.min(radius, best - nominal + step);
    step = 1;
  }
  return best;
}
