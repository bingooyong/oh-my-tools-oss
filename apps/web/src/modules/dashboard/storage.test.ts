import { beforeEach, describe, expect, it } from 'vitest';
import {
  DASHBOARD_STORAGE_KEY,
  detectKind,
  loadDashboardState,
  normalizeShortcut,
  normalizeState,
  saveDashboardState,
  wallpaperCss,
} from './storage';
import { defaultDashboardState } from './defaults';

function installMemoryLocalStorage() {
  const store = new Map<string, string>();
  const memory = {
    getItem: (k: string) => (store.has(k) ? store.get(k)! : null),
    setItem: (k: string, v: string) => { store.set(k, String(v)); },
    removeItem: (k: string) => { store.delete(k); },
    clear: () => { store.clear(); },
    key: (i: number) => Array.from(store.keys())[i] ?? null,
    get length() { return store.size; },
  };
  Object.defineProperty(globalThis, 'localStorage', {
    value: memory,
    configurable: true,
  });
}

describe('dashboard.storage', () => {
  beforeEach(() => {
    installMemoryLocalStorage();
  });

  it('detects url vs route kinds', () => {
    expect(detectKind('https://example.com')).toBe('url');
    expect(detectKind('/uuid-generator')).toBe('route');
    expect(detectKind('uuid-generator')).toBe('route');
  });

  it('normalizes shortcut create fields', () => {
    const sc = normalizeShortcut({
      title: '  GitHub  ',
      target: 'github.com',
      icon: '🐙',
    });
    expect(sc?.title).toBe('GitHub');
    expect(sc?.kind).toBe('url');
    expect(sc?.target).toBe('https://github.com');
    expect(sc?.openInNewTab).toBe(true);
  });

  it('rejects empty title/target', () => {
    expect(normalizeShortcut({ title: '', target: '/x' })).toBeNull();
    expect(normalizeShortcut({ title: 'x', target: '' })).toBeNull();
  });

  it('persists and reloads dashboard state', () => {
    const state = defaultDashboardState();
    state.notes = 'hello notes';
    state.shortcuts = [
      {
        id: 'a',
        title: 'UUID',
        target: '/uuid-generator',
        kind: 'route',
        icon: 'U',
      },
    ];
    state.appearance.columns = 8;
    saveDashboardState(state);

    const loaded = loadDashboardState();
    expect(loaded.notes).toBe('hello notes');
    expect(loaded.shortcuts).toHaveLength(1);
    expect(loaded.shortcuts[0].title).toBe('UUID');
    expect(loaded.appearance.columns).toBe(8);
    expect(localStorage.getItem(DASHBOARD_STORAGE_KEY)).toContain('"version":1');
  });

  it('keeps intentional empty shortcut list', () => {
    const normalized = normalizeState({
      version: 1,
      shortcuts: [],
      appearance: { columns: 4 } as any,
      notes: '',
    });
    expect(normalized.shortcuts).toEqual([]);
    expect(normalized.appearance.columns).toBe(4);
  });

  it('uses empty wallpaper css in theme-follow mode', () => {
    const css = wallpaperCss(defaultDashboardState().appearance);
    expect(css).toEqual({});
  });

  it('builds wallpaper css for gradient mode', () => {
    const css = wallpaperCss({
      ...defaultDashboardState().appearance,
      wallpaperMode: 'gradient',
      gradientFrom: '#111',
      gradientTo: '#222',
    });
    expect(css.backgroundImage).toContain('linear-gradient');
  });
});
