import type {
  HudLayoutPreset,
  ModConfigState,
  PackStats,
  PrerollVisualStyle,
  ThemeName,
  VoiceFxPreset,
} from '../types/cvplus';
import { THEME_NAMES } from '../theme/AeroTheme';

export const CONFIG_STORAGE_KEY = 'cv_plus_config_v2';

export const HUD_LAYOUTS: HudLayoutPreset[] = [
  'Default Left',
  'Facecam Top-Left Safe',
  'Start Collapsed',
];

export const VISUAL_STYLES: PrerollVisualStyle[] = [
  'Classic Countdown',
  'Hollywood ADR Streamer',
  'Both',
];

export const SLOW_MO_SPEEDS: Array<0.6 | 0.75 | 0.85> = [0.6, 0.75, 0.85];

export const DEFAULT_MOD_CONFIG: ModConfigState = {
  enabled: true,
  themeName: 'Aero Cyan',
  hudLayoutPreset: 'Default Left',
  prerollVisualStyle: 'Classic Countdown',
  prerollSeconds: 1.5,
  postrollSeconds: 0.25,
  latencyOffsetMs: 0,
  fadeInMs: 6,
  metronomeAudioEnabled: false,
  clampToClipLengthDub: true,
  ghostGuideEnabled: false,
  ghostGuideDb: -14,
  autoLevelEnabled: true,
  voiceSafetyLimiter: true,
  voiceSafetyCeilingDb: -2,
  fxPreset: 'Clean',
  useAdvancedScoring: true,
  slowMoSpeed: 0.75,
  useAeroScroller: true,
  hoverSfxEnabled: true,
  showAssistHud: true,
  showWaveformTimeline: true,
  showCountdownRing: true,
  showMicMeter: true,
  showHotkeyBar: true,
  deadMicThresholdDb: -50,
  inputDeviceId: '',
  favoritePacks: [],
  recentPacks: [],
  stats: {},
};

export function loadModConfig(): ModConfigState {
  try {
    const raw = localStorage.getItem(CONFIG_STORAGE_KEY);
    if (!raw) return { ...DEFAULT_MOD_CONFIG };
    const parsed = JSON.parse(raw) as Partial<ModConfigState>;
    const themeName: ThemeName = THEME_NAMES.includes(parsed.themeName as ThemeName)
      ? (parsed.themeName as ThemeName)
      : DEFAULT_MOD_CONFIG.themeName;
    const hudLayoutPreset: HudLayoutPreset = HUD_LAYOUTS.includes(
      parsed.hudLayoutPreset as HudLayoutPreset
    )
      ? (parsed.hudLayoutPreset as HudLayoutPreset)
      : DEFAULT_MOD_CONFIG.hudLayoutPreset;
    const prerollVisualStyle: PrerollVisualStyle = VISUAL_STYLES.includes(
      parsed.prerollVisualStyle as PrerollVisualStyle
    )
      ? (parsed.prerollVisualStyle as PrerollVisualStyle)
      : DEFAULT_MOD_CONFIG.prerollVisualStyle;
    return {
      ...DEFAULT_MOD_CONFIG,
      ...parsed,
      themeName,
      hudLayoutPreset,
      prerollVisualStyle,
      prerollSeconds: Math.min(3, Math.max(0, Number(parsed.prerollSeconds ?? 1.5))),
      postrollSeconds: Math.min(0.75, Math.max(0, Number(parsed.postrollSeconds ?? 0.25))),
      latencyOffsetMs: Math.min(250, Math.max(-250, Number(parsed.latencyOffsetMs ?? 0))),
      ghostGuideDb: Math.min(-6, Math.max(-36, Number(parsed.ghostGuideDb ?? -14))),
      voiceSafetyCeilingDb: Math.min(
        -0.5,
        Math.max(-6, Number(parsed.voiceSafetyCeilingDb ?? -2))
      ),
      fxPreset: (parsed.fxPreset as VoiceFxPreset) ?? 'Clean',
      favoritePacks: Array.isArray(parsed.favoritePacks) ? parsed.favoritePacks : [],
      recentPacks: Array.isArray(parsed.recentPacks) ? parsed.recentPacks : [],
      stats: parsed.stats && typeof parsed.stats === 'object' ? parsed.stats : {},
    };
  } catch {
    return { ...DEFAULT_MOD_CONFIG };
  }
}

export function saveModConfig(config: ModConfigState): void {
  try {
    localStorage.setItem(CONFIG_STORAGE_KEY, JSON.stringify(config));
  } catch {
    // Ignore storage quota errors
  }
}

export function mergePackStats(
  existing: PackStats | undefined,
  update: {
    started?: boolean;
    dubbed?: number;
    total?: number;
    completed?: boolean;
    best?: number;
    bestRank?: string;
  }
): PackStats {
  const prev: PackStats = existing ?? {
    timesPlayed: 0,
    clipsDubbed: 0,
    totalClips: 0,
    dubCompleted: false,
    bestScore: -1,
    bestRank: '',
  };
  const incomingBest = update.best ?? -1;
  const bestScore = Math.max(prev.bestScore, Math.min(100, Math.max(-1, incomingBest)));
  const bestRank =
    incomingBest >= prev.bestScore && incomingBest >= 0 && update.bestRank
      ? update.bestRank
      : prev.bestRank;

  return {
    timesPlayed: prev.timesPlayed + (update.started ? 1 : 0),
    clipsDubbed: Math.max(prev.clipsDubbed, update.dubbed ?? 0),
    totalClips: Math.max(prev.totalClips, update.total ?? 0),
    dubCompleted: Boolean(update.completed || prev.dubCompleted),
    bestScore,
    bestRank,
  };
}

const sfxAudioCache = new Map<string, HTMLAudioElement>();

export function playUiSfx(
  kind: 'hover' | 'select' | 'back' | 'decrease' | 'countdown' | 'countdown_final' | 'blip',
  enabled: boolean = true
): void {
  if (!enabled) return;
  const fileMap: Record<typeof kind, string> = {
    hover: '/media/sfx/button_sfx_hover.wav',
    select: '/media/sfx/button_sfx_select.wav',
    back: '/media/sfx/button_sfx_back.wav',
    decrease: '/media/sfx/button_sfx_decrease.wav',
    countdown: '/media/sfx/audio_countdown.wav',
    countdown_final: '/media/sfx/audio_countdown_final.wav',
    blip: '/media/sfx/percentage_blip.wav',
  };
  const url = fileMap[kind];
  try {
    let audio = sfxAudioCache.get(url);
    if (!audio) {
      audio = new Audio(url);
      audio.volume = kind === 'hover' ? 0.25 : 0.45;
      sfxAudioCache.set(url, audio);
    }
    audio.currentTime = 0;
    void audio.play().catch(() => {});
  } catch {
    // Ignore autoplay rejections before user gesture
  }
}
