import { linearToDb } from './wavUtils';

/**
 * Web Audio Engine managing:
 * - Shared AudioContext + master output limiter
 * - Real microphone stream capture (frame-accurate Float32 PCM)
 * - Live dB / clipping metering
 * - Audio clip fetching & decoding cache
 * - Synthesized metronome & calibration ticks
 */
class StudioAudioEngine {
  private ctx: AudioContext | null = null;
  private stream: MediaStream | null = null;
  private source: MediaStreamAudioSourceNode | null = null;
  private analyser: AnalyserNode | null = null;
  private processor: ScriptProcessorNode | null = null;
  private silentGain: GainNode | null = null;
  private decodedCache = new Map<string, { samples: Float32Array; sampleRate: number; durationSec: number }>();

  private recordingActive = false;
  private recordedChunks: Float32Array[] = [];
  private activeSourceNode: AudioBufferSourceNode | null = null;
  private currentPeakDb = -80;
  private currentRmsDb = -80;
  private currentClipping = false;
  private selectedDeviceId = '';
  private micError: string | null = null;

  public ensureContext(): AudioContext {
    if (!this.ctx || this.ctx.state === 'closed') {
      const AudioCtx = window.AudioContext || (window as unknown as { webkitAudioContext: typeof AudioContext }).webkitAudioContext;
      this.ctx = new AudioCtx();
    }
    if (this.ctx.state === 'suspended') {
      void this.ctx.resume();
    }
    return this.ctx;
  }

  public getSampleRate(): number {
    return this.ctx?.sampleRate ?? 48000;
  }

  public getOutputLatencySec(): number {
    if (!this.ctx) return 0;
    const anyCtx = this.ctx as AudioContext & { outputLatency?: number; baseLatency?: number };
    return Math.max(0, (anyCtx.outputLatency ?? 0) + (anyCtx.baseLatency ?? 0));
  }

  public getMicState(): {
    ready: boolean;
    peakDb: number;
    rmsDb: number;
    clipping: boolean;
    error: string | null;
  } {
    if (this.analyser) {
      const buf = new Float32Array(this.analyser.fftSize);
      this.analyser.getFloatTimeDomainData(buf);
      let peak = 0;
      let sum = 0;
      for (let i = 0; i < buf.length; i++) {
        const a = Math.abs(buf[i]);
        if (a > peak) peak = a;
        sum += buf[i] * buf[i];
      }
      const rms = Math.sqrt(sum / Math.max(1, buf.length));
      this.currentPeakDb = peak > 0 ? Math.max(-80, linearToDb(peak)) : -80;
      this.currentRmsDb = rms > 0 ? Math.max(-80, linearToDb(rms)) : -80;
      this.currentClipping = this.currentPeakDb > -0.5;
    }
    return {
      ready: Boolean(this.stream && this.analyser),
      peakDb: this.currentPeakDb,
      rmsDb: this.currentRmsDb,
      clipping: this.currentClipping,
      error: this.micError,
    };
  }

  public async listInputDevices(): Promise<MediaDeviceInfo[]> {
    if (!navigator.mediaDevices?.enumerateDevices) return [];
    try {
      const devices = await navigator.mediaDevices.enumerateDevices();
      return devices.filter((d) => d.kind === 'audioinput');
    } catch {
      return [];
    }
  }

  public async warmupMic(deviceId?: string): Promise<boolean> {
    if (deviceId !== undefined) this.selectedDeviceId = deviceId;
    const ctx = this.ensureContext();
    if (!navigator.mediaDevices?.getUserMedia) {
      this.micError = 'Microphone API unavailable in this browser.';
      return false;
    }
    try {
      if (this.stream) {
        this.teardownMicNodes();
        this.stream.getTracks().forEach((t) => t.stop());
      }
      const audioConstraints: MediaTrackConstraints = {
        echoCancellation: false,
        noiseSuppression: false,
        autoGainControl: false,
      };
      if (this.selectedDeviceId) {
        audioConstraints.deviceId = { exact: this.selectedDeviceId };
      }
      this.stream = await navigator.mediaDevices.getUserMedia({ audio: audioConstraints });
      this.source = ctx.createMediaStreamSource(this.stream);
      this.analyser = ctx.createAnalyser();
      this.analyser.fftSize = 1024;
      this.processor = ctx.createScriptProcessor(2048, 1, 1);
      this.silentGain = ctx.createGain();
      this.silentGain.gain.value = 0;

      this.processor.onaudioprocess = (ev) => {
        if (!this.recordingActive) return;
        const input = ev.inputBuffer.getChannelData(0);
        this.recordedChunks.push(new Float32Array(input));
      };

      this.source.connect(this.analyser);
      this.analyser.connect(this.processor);
      this.processor.connect(this.silentGain);
      this.silentGain.connect(ctx.destination);
      this.micError = null;
      return true;
    } catch (err) {
      this.micError =
        err instanceof Error ? err.message : 'Microphone permission denied or unavailable.';
      return false;
    }
  }

  private teardownMicNodes(): void {
    try {
      this.source?.disconnect();
      this.analyser?.disconnect();
      this.processor?.disconnect();
      this.silentGain?.disconnect();
    } catch {
      // ignore
    }
    this.source = null;
    this.analyser = null;
    this.processor = null;
    this.silentGain = null;
  }

  public async resetMic(): Promise<boolean> {
    return this.warmupMic(this.selectedDeviceId);
  }

  public startPcmCapture(): void {
    this.recordedChunks = [];
    this.recordingActive = true;
  }

  public stopPcmCapture(): { samples: Float32Array; sampleRate: number } {
    this.recordingActive = false;
    const total = this.recordedChunks.reduce((acc, c) => acc + c.length, 0);
    const out = new Float32Array(total);
    let offset = 0;
    for (const chunk of this.recordedChunks) {
      out.set(chunk, offset);
      offset += chunk.length;
    }
    this.recordedChunks = [];
    return { samples: out, sampleRate: this.getSampleRate() };
  }

  public async decodeAudioUrl(
    url: string
  ): Promise<{ samples: Float32Array; sampleRate: number; durationSec: number }> {
    const cached = this.decodedCache.get(url);
    if (cached) return cached;
    const ctx = this.ensureContext();
    const res = await fetch(url);
    const arr = await res.arrayBuffer();
    const decoded = await ctx.decodeAudioData(arr);
    const mono = new Float32Array(decoded.length);
    if (decoded.numberOfChannels === 1) {
      mono.set(decoded.getChannelData(0));
    } else {
      const ch0 = decoded.getChannelData(0);
      const ch1 = decoded.getChannelData(1);
      for (let i = 0; i < decoded.length; i++) {
        mono[i] = 0.5 * (ch0[i] + ch1[i]);
      }
    }
    const entry = {
      samples: mono,
      sampleRate: decoded.sampleRate,
      durationSec: decoded.duration,
    };
    this.decodedCache.set(url, entry);
    return entry;
  }

  public stopPlayback(): void {
    if (this.activeSourceNode) {
      try {
        this.activeSourceNode.stop();
        this.activeSourceNode.disconnect();
      } catch {
        // ignore
      }
      this.activeSourceNode = null;
    }
  }

  public playSamples(
    samples: Float32Array,
    sampleRate: number,
    options?: {
      playbackRate?: number;
      volumeLinear?: number;
      offsetSec?: number;
      durationSec?: number;
      onEnded?: () => void;
    }
  ): void {
    this.stopPlayback();
    if (!samples.length || sampleRate <= 0) {
      options?.onEnded?.();
      return;
    }
    const ctx = this.ensureContext();
    const buf = ctx.createBuffer(1, samples.length, sampleRate);
    buf.getChannelData(0).set(samples);

    const src = ctx.createBufferSource();
    src.buffer = buf;
    src.playbackRate.value = options?.playbackRate ?? 1.0;

    const gain = ctx.createGain();
    gain.gain.value = options?.volumeLinear ?? 1.0;

    src.connect(gain);
    gain.connect(ctx.destination);
    src.onended = () => {
      if (this.activeSourceNode === src) this.activeSourceNode = null;
      options?.onEnded?.();
    };
    this.activeSourceNode = src;
    const offset = Math.max(0, options?.offsetSec ?? 0);
    if (options?.durationSec !== undefined) {
      src.start(0, offset, options.durationSec);
    } else {
      src.start(0, offset);
    }
  }

  public playPip(freqHz: number = 880, durationSec: number = 0.045, gainVal: number = 0.25): void {
    const ctx = this.ensureContext();
    const osc = ctx.createOscillator();
    const gain = ctx.createGain();
    osc.type = 'sine';
    osc.frequency.value = freqHz;
    const now = ctx.currentTime;
    gain.gain.setValueAtTime(gainVal, now);
    gain.gain.exponentialRampToValueAtTime(0.001, now + durationSec);
    osc.connect(gain);
    gain.connect(ctx.destination);
    osc.start(now);
    osc.stop(now + durationSec + 0.01);
  }
}

export const audioEngine = new StudioAudioEngine();
