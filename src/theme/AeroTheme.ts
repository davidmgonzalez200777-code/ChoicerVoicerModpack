import type { AeroPalette, ThemeName } from '../types/cvplus';

export const THEME_NAMES: ThemeName[] = [
  'Aero Cyan',
  'Wii Classic White',
  'PS3 XMB Smoked Glass',
  'Frutiger Eco',
];

function hexToRgba(hex8: string): string {
  const clean = hex8.replace('#', '');
  const r = parseInt(clean.slice(0, 2), 16);
  const g = parseInt(clean.slice(2, 4), 16);
  const b = parseInt(clean.slice(4, 6), 16);
  const a = clean.length >= 8 ? parseInt(clean.slice(6, 8), 16) / 255 : 1;
  return `rgba(${r}, ${g}, ${b}, ${a.toFixed(3)})`;
}

export const AERO_PALETTES: Record<ThemeName, AeroPalette> = {
  'Aero Cyan': {
    name: 'Aero Cyan',
    isLight: false,
    panel: hexToRgba('0a1729db'),
    sub: hexToRgba('0f243be0'),
    card: hexToRgba('0d1c30d6'),
    focus: hexToRgba('143659f0'),
    border: '#38bdf8',
    borderSoft: 'rgba(56, 189, 248, 0.54)',
    glow: '#8ae6ff',
    strong: '#ffffff',
    body: '#d6e8f7',
    muted: '#abc9de',
    accent: '#8ae6ff',
    sheen: '#dcf9ff',
    gold: '#ffda55',
    redWarn: '#ff8585',
    greenOk: '#5bedac',
    backdropGradient:
      'radial-gradient(circle at 18% 15%, rgba(56, 189, 248, 0.24), transparent 48%), radial-gradient(circle at 82% 80%, rgba(14, 165, 233, 0.20), transparent 52%), linear-gradient(155deg, #061322 0%, #0b223b 48%, #07192d 100%)',
  },
  'Wii Classic White': {
    name: 'Wii Classic White',
    isLight: true,
    panel: hexToRgba('f8fafceb'),
    sub: hexToRgba('f1f8ffed'),
    card: hexToRgba('ffffffea'),
    focus: hexToRgba('daf1fffa'),
    border: '#38bdf8',
    borderSoft: 'rgba(56, 189, 248, 0.54)',
    glow: '#0895d2',
    strong: '#0f172a',
    body: '#172b42',
    muted: '#405976',
    accent: '#075985',
    sheen: '#ffffff',
    gold: '#915100',
    redWarn: '#aa1536',
    greenOk: '#076446',
    backdropGradient:
      'radial-gradient(circle at 15% 12%, rgba(56, 189, 248, 0.24), transparent 50%), radial-gradient(circle at 85% 85%, rgba(14, 165, 233, 0.16), transparent 55%), linear-gradient(160deg, #e7f3fc 0%, #f5faff 50%, #dfeefb 100%)',
  },
  'PS3 XMB Smoked Glass': {
    name: 'PS3 XMB Smoked Glass',
    isLight: false,
    panel: hexToRgba('090d16e0'),
    sub: hexToRgba('151c28e8'),
    card: hexToRgba('101723da'),
    focus: hexToRgba('1c304bf5'),
    border: '#cbd5e1',
    borderSoft: 'rgba(203, 213, 225, 0.50)',
    glow: '#60a5fa',
    strong: '#f8fafc',
    body: '#dce4f0',
    muted: '#b3bfce',
    accent: '#9acfff',
    sheen: '#edf4ff',
    gold: '#ffda55',
    redWarn: '#ff8585',
    greenOk: '#5bedac',
    backdropGradient:
      'radial-gradient(circle at 22% 18%, rgba(96, 165, 250, 0.22), transparent 50%), radial-gradient(circle at 78% 76%, rgba(148, 163, 184, 0.16), transparent 52%), linear-gradient(150deg, #050811 0%, #101827 52%, #070b14 100%)',
  },
  'Frutiger Eco': {
    name: 'Frutiger Eco',
    isLight: false,
    panel: hexToRgba('042827e8'),
    sub: hexToRgba('083d38ed'),
    card: hexToRgba('08322fe0'),
    focus: hexToRgba('095044f5'),
    border: '#10b981',
    borderSoft: 'rgba(16, 185, 129, 0.54)',
    glow: '#84cc16',
    strong: '#f3fffa',
    body: '#d3f9e7',
    muted: '#a2d8c9',
    accent: '#bdff62',
    sheen: '#c0ffda',
    gold: '#ffda55',
    redWarn: '#ff8585',
    greenOk: '#5bedac',
    backdropGradient:
      'radial-gradient(circle at 18% 16%, rgba(132, 204, 22, 0.22), transparent 48%), radial-gradient(circle at 82% 82%, rgba(16, 185, 129, 0.24), transparent 52%), linear-gradient(155deg, #021d1c 0%, #063832 50%, #042522 100%)',
  },
};

export function getPalette(name: ThemeName): AeroPalette {
  return AERO_PALETTES[name] ?? AERO_PALETTES['Aero Cyan'];
}
