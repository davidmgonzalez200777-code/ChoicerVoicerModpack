import JSZip from 'jszip';
import type { PackEntry, VoiceClip } from '../types/cvplus';

const AUDIO_EXTS = new Set(['wav', 'mp3', 'ogg']);
const IMAGE_EXTS = new Set(['png', 'jpg', 'jpeg', 'webp']);
const RESERVED_AUDIO = new Set(['_backing_track', '_ignore_', '_dubrecord_freestyle']);
const MAX_MEMBERS = 8192;

function isSafePath(path: string): boolean {
  const clean = path.replace(/\\/g, '/').replace(/\/+$/, '');
  if (!clean || clean.length > 1024) return false;
  const parts = clean.split('/');
  if (parts.length > 24) return false;
  for (const p of parts) {
    if (!p || p === '.' || p === '..' || p.length > 255) return false;
    if (/[<>:"|?*]/.test(p)) return false;
  }
  return true;
}

export async function installZipPack(
  file: File
): Promise<{ ok: true; pack: PackEntry; message: string } | { ok: false; message: string }> {
  if (!file.name.toLowerCase().endsWith('.zip')) {
    return { ok: false, message: 'Drop a .zip voice or dub pack.' };
  }

  let zip: JSZip;
  try {
    zip = await JSZip.loadAsync(await file.arrayBuffer());
  } catch {
    return { ok: false, message: 'Invalid or damaged ZIP archive.' };
  }

  const entries = Object.values(zip.files);
  if (entries.length === 0 || entries.length > MAX_MEMBERS) {
    return { ok: false, message: 'Use a single ZIP with 1–8192 entries.' };
  }

  let author = 'Community Pack';
  let subtitle = 'Installed via CV+ ZIP Drop';
  let iconUrl: string | null = null;
  const textSubs = new Map<string, string>();
  const images = new Map<string, string>();
  const audioItems: Array<{ stem: string; filename: string; ext: string; entry: JSZip.JSZipObject }> = [];

  for (const entry of entries) {
    if (entry.dir) continue;
    const clean = entry.name.replace(/\\/g, '/');
    if (clean.startsWith('__MACOSX/') || clean.toLowerCase().endsWith('.ds_store')) continue;
    if (!isSafePath(clean)) {
      return { ok: false, message: `Unsafe path in ZIP: ${clean}` };
    }
    const filename = clean.split('/').pop() ?? '';
    const dot = filename.lastIndexOf('.');
    const stem = dot > 0 ? filename.slice(0, dot) : filename;
    const ext = dot > 0 ? filename.slice(dot + 1).toLowerCase() : '';

    if (filename.toLowerCase() === '_author.txt') {
      author = (await entry.async('text')).trim() || author;
    } else if (filename.toLowerCase() === '_subtitle.txt') {
      subtitle = (await entry.async('text')).trim() || subtitle;
    } else if (ext === 'txt') {
      textSubs.set(stem.toLowerCase(), (await entry.async('text')).trim());
    } else if (IMAGE_EXTS.has(ext)) {
      const blob = await entry.async('blob');
      const url = URL.createObjectURL(blob);
      images.set(stem.toLowerCase(), url);
      if (!iconUrl) iconUrl = url;
    } else if (AUDIO_EXTS.has(ext)) {
      if (!RESERVED_AUDIO.has(stem.toLowerCase())) {
        audioItems.push({ stem, filename, ext, entry });
      }
    }
  }

  if (audioItems.length === 0) {
    return { ok: false, message: 'No voice clips found. Include WAV, MP3, or OGG audio.' };
  }

  audioItems.sort((a, b) => a.filename.localeCompare(b.filename, undefined, { numeric: true }));

  const clips: VoiceClip[] = [];
  for (let i = 0; i < audioItems.length; i++) {
    const item = audioItems[i];
    const blob = await item.entry.async('blob');
    const url = URL.createObjectURL(blob);
    const thumb = images.get(item.stem.toLowerCase()) ?? iconUrl ?? undefined;
    const lineSub = textSubs.get(item.stem.toLowerCase()) ?? item.stem;
    clips.push({
      id: `zip_${Date.now()}_${i}`,
      title: item.stem,
      character: item.stem,
      subtitle: lineSub,
      audioUrl: url,
      thumbnailUrl: thumb,
    });
  }

  const packName = file.name.replace(/\.zip$/i, '');
  const pack: PackEntry = {
    id: `custom:${packName}:${Date.now()}`,
    title: packName,
    subtitle,
    authors: [author],
    metaLine: `${clips.length} clips  •  ${author}`,
    iconUrl: iconUrl ?? '/media/screens/preview_image_dub_standard.png',
    isAllPacks: false,
    isCustomZip: true,
    modeSupport: ['dub', 'match'],
    clips,
  };

  return {
    ok: true,
    pack,
    message: `✓ Installed pack: ${packName} (${clips.length} clips)!`,
  };
}
