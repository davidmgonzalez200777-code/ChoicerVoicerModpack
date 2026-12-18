export type ThemeName =
  | 'Aero Cyan'
  | 'Wii Classic White'
  | 'PS3 XMB Smoked Glass'
  | 'Frutiger Eco';

export type HudLayoutPreset =
  | 'Default Left'
  | 'Facecam Top-Left Safe'
  | 'Start Collapsed';

export type PrerollVisualStyle =
  | 'Classic Countdown'
  | 'Hollywood ADR Streamer'
  | 'Both';

export type VoiceFxPreset =
  | 'Clean'
  | 'Phone / Radio'
  | 'Megaphone'
  | 'Muffled / Underwater'
  | 'Cave / Reverb'
  | 'High Pitch'
  | 'Deep Pitch'
  | 'Crispy 360 Mic';

export type StudioMode = 'dub' | 'match';

export type PrerollState = 'IDLE' | 'PREROLL' | 'RECORDING' | 'TRIMMING';

export interface AeroPalette {
  name: ThemeName;
  isLight: boolean;
  panel: string;
  sub: string;
  card: string;
  focus: string;
  border: string;
  borderSoft: string;
  glow: string;
  strong: string;
  body: string;
  muted: string;
  accent: string;
  sheen: string;
  gold: string;
  redWarn: string;
  greenOk: string;
  backdropGradient: string;
}

export interface PackStats {
  timesPlayed: number;
  clipsDubbed: number;
  totalClips: number;
  dubCompleted: boolean;
  bestScore: number;
  bestRank: string;
}

export interface ModConfigState {
  enabled: boolean;
  themeName: ThemeName;
  hudLayoutPreset: HudLayoutPreset;
  prerollVisualStyle: PrerollVisualStyle;
  prerollSeconds: number;
  postrollSeconds: number;
  latencyOffsetMs: number;
  fadeInMs: number;
  metronomeAudioEnabled: boolean;
  clampToClipLengthDub: boolean;
  ghostGuideEnabled: boolean;
  ghostGuideDb: number;
  autoLevelEnabled: boolean;
  voiceSafetyLimiter: boolean;
  voiceSafetyCeilingDb: number;
  fxPreset: VoiceFxPreset;
  useAdvancedScoring: boolean;
  slowMoSpeed: 0.6 | 0.75 | 0.85;
  useAeroScroller: boolean;
  hoverSfxEnabled: boolean;
  showAssistHud: boolean;
  showWaveformTimeline: boolean;
  showCountdownRing: boolean;
  showMicMeter: boolean;
  showHotkeyBar: boolean;
  deadMicThresholdDb: number;
  inputDeviceId: string;
  favoritePacks: string[];
  recentPacks: string[];
  stats: Record<string, PackStats>;
}

export interface VoiceClip {
  id: string;
  title: string;
  character: string;
  subtitle: string;
  audioUrl?: string;
  audioData?: Float32Array;
  sampleRate?: number;
  durationSec?: number;
  thumbnailUrl?: string;
}

export interface PackEntry {
  id: string;
  title: string;
  subtitle: string;
  authors: string[];
  metaLine: string;
  iconUrl: string | null;
  isAllPacks: boolean;
  isCustomZip?: boolean;
  modeSupport: ('dub' | 'match')[];
  clips: VoiceClip[];
}

export interface VoiceScoreResult {
  scorePercent: number;
  rank: string;
  timing: number;
  pitch: number;
  energy: number;
  timbre: number;
  cleanliness: number;
  timingOffsetMs: number;
  clipped: boolean;
  silent: boolean;
  durationMs: number;
  coachTips: string[];
}

export interface TakeRecord {
  id: string;
  clipId: string;
  takeNumber: number;
  rawSamples: Float32Array;
  sampleRate: number;
  wallPrerollSec: number;
  measuredPrerollSec: number;
  targetClipDuration: number;
  nudgeMs: number;
  fxPreset: VoiceFxPreset;
  processedSamples: Float32Array;
  peakDb: number;
  durationSec: number;
  score?: VoiceScoreResult;
  createdAt: number;
}

export interface SessionClipResult extends VoiceScoreResult {
  clipId: string;
  clipIndex: number;
  character: string;
  title: string;
  nudgeMs: number;
  fxPreset: VoiceFxPreset;
}
