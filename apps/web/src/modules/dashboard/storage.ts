import { defaultAppearance, defaultDashboardState, defaultShortcuts, createId } from './defaults';
import type {
  DashboardAppearance,
  DashboardShortcut,
  DashboardState,
  ShortcutTargetKind,
} from './types';

export const DASHBOARD_STORAGE_KEY = 'tooldock.dashboard.v1';

const MAX_TITLE = 64;
const MAX_TARGET = 2048;
const MAX_ICON = 16;
const MAX_NOTES = 20_000;
const MAX_SHORTCUTS = 200;

export function detectKind(target: string): ShortcutTargetKind {
  const t = target.trim();
  if (!t) {
    return 'route';
  }
  if (/^https?:\/\//i.test(t) || /^mailto:/i.test(t)) {
    return 'url';
  }
  // Bare domains like github.com should become external URLs, not app routes.
  if (!t.startsWith('/') && /^(www\.)?[a-z0-9-]+(\.[a-z0-9-]+)+([/:?#].*)?$/i.test(t)) {
    return 'url';
  }
  return 'route';
}

export function normalizeTarget(target: string, kind?: ShortcutTargetKind): string {
  const raw = String(target ?? '').trim();
  if (!raw) {
    return '';
  }
  const resolvedKind = kind ?? detectKind(raw);
  if (resolvedKind === 'url') {
    if (/^https?:\/\//i.test(raw) || /^mailto:/i.test(raw)) {
      return raw.slice(0, MAX_TARGET);
    }
    // bare domain → https
    return `https://${raw}`.slice(0, MAX_TARGET);
  }
  // route
  if (raw.startsWith('/')) {
    return raw.slice(0, MAX_TARGET);
  }
  return `/${raw}`.slice(0, MAX_TARGET);
}

export function normalizeShortcut(input: Partial<DashboardShortcut> | null | undefined): DashboardShortcut | null {
  if (!input) {
    return null;
  }
  const title = String(input.title ?? '').trim().slice(0, MAX_TITLE);
  const kind = input.kind === 'url' || input.kind === 'route' ? input.kind : detectKind(String(input.target ?? ''));
  const target = normalizeTarget(String(input.target ?? ''), kind);
  if (!title || !target) {
    return null;
  }
  const id = String(input.id ?? '').trim() || createId();
  const icon = String(input.icon ?? '').trim().slice(0, MAX_ICON);
  const color = String(input.color ?? '').trim().slice(0, 32);
  return {
    id,
    title,
    target,
    kind,
    icon: icon || undefined,
    color: color || undefined,
    openInNewTab: kind === 'url' ? input.openInNewTab !== false : false,
  };
}

export function normalizeAppearance(partial?: Partial<DashboardAppearance> | null): DashboardAppearance {
  const base = defaultAppearance();
  if (!partial) {
    return base;
  }
  const mode = partial.wallpaperMode;
  return {
    wallpaperMode: mode === 'none' || mode === 'solid' || mode === 'gradient' || mode === 'image' ? mode : base.wallpaperMode,
    solidColor: String(partial.solidColor ?? base.solidColor).slice(0, 32) || base.solidColor,
    gradientFrom: String(partial.gradientFrom ?? base.gradientFrom).slice(0, 32) || base.gradientFrom,
    gradientTo: String(partial.gradientTo ?? base.gradientTo).slice(0, 32) || base.gradientTo,
    imageUrl: String(partial.imageUrl ?? base.imageUrl).slice(0, MAX_TARGET),
    overlay: clampOverlay(partial.overlay ?? base.overlay),
    columns: clampColumns(partial.columns ?? base.columns),
    showClock: partial.showClock !== false,
    showNotes: partial.showNotes !== false,
    showSearchHint: partial.showSearchHint !== false,
  };
}

export function clampColumns(n: number): number {
  if (!Number.isFinite(n)) {
    return 6;
  }
  return Math.max(3, Math.min(10, Math.floor(n)));
}

export function clampOverlay(n: number): number {
  if (!Number.isFinite(n)) {
    return 0.35;
  }
  return Math.max(0, Math.min(0.85, Number(n)));
}

export function normalizeState(raw?: Partial<DashboardState> | null): DashboardState {
  const base = defaultDashboardState();
  if (!raw) {
    return base;
  }
  const shortcutsIn = Array.isArray(raw.shortcuts) ? raw.shortcuts : null;
  const shortcuts = (shortcutsIn ?? defaultShortcuts())
    .map(s => normalizeShortcut(s))
    .filter((s): s is DashboardShortcut => Boolean(s))
    .slice(0, MAX_SHORTCUTS);

  // If user emptied intentionally, keep empty; only fall back when input was invalid/missing.
  const finalShortcuts = shortcutsIn ? shortcuts : defaultShortcuts();

  return {
    version: 1,
    shortcuts: finalShortcuts,
    appearance: normalizeAppearance(raw.appearance),
    notes: String(raw.notes ?? '').slice(0, MAX_NOTES),
  };
}

export function loadDashboardState(): DashboardState {
  if (typeof localStorage === 'undefined') {
    return defaultDashboardState();
  }
  try {
    const raw = localStorage.getItem(DASHBOARD_STORAGE_KEY);
    if (!raw) {
      return defaultDashboardState();
    }
    const parsed = JSON.parse(raw) as Partial<DashboardState>;
    return normalizeState(parsed);
  }
  catch {
    return defaultDashboardState();
  }
}

export function saveDashboardState(state: DashboardState): void {
  if (typeof localStorage === 'undefined') {
    return;
  }
  const payload = normalizeState(state);
  localStorage.setItem(DASHBOARD_STORAGE_KEY, JSON.stringify(payload));
}

export function wallpaperCss(appearance: DashboardAppearance): Record<string, string> {
  if (appearance.wallpaperMode === 'none') {
    return {};
  }

  const style: Record<string, string> = {};
  const overlay = appearance.overlay > 0
    ? `linear-gradient(rgba(0,0,0,${appearance.overlay}), rgba(0,0,0,${appearance.overlay}))`
    : '';

  if (appearance.wallpaperMode === 'image' && appearance.imageUrl) {
    const image = `url(${JSON.stringify(appearance.imageUrl).slice(1, -1)})`;
    style.backgroundImage = overlay ? `${overlay}, ${image}` : image;
    style.backgroundSize = 'cover';
    style.backgroundPosition = 'center';
    style.backgroundRepeat = 'no-repeat';
    return style;
  }

  if (appearance.wallpaperMode === 'solid') {
    if (appearance.solidColor) {
      style.backgroundColor = appearance.solidColor;
    }
    if (overlay) {
      style.backgroundImage = overlay;
    }
    return style;
  }

  const gradient = `linear-gradient(135deg, ${appearance.gradientFrom}, ${appearance.gradientTo})`;
  style.backgroundImage = overlay ? `${overlay}, ${gradient}` : gradient;
  style.backgroundSize = 'cover';
  style.backgroundPosition = 'center';
  return style;
}
