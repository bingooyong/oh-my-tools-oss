import type { DashboardAppearance, DashboardShortcut, DashboardState } from './types';

export function createId(prefix = 'sc'): string {
  if (typeof crypto !== 'undefined' && typeof crypto.randomUUID === 'function') {
    return `${prefix}_${crypto.randomUUID()}`;
  }
  return `${prefix}_${Date.now().toString(36)}_${Math.random().toString(36).slice(2, 8)}`;
}

export function defaultAppearance(): DashboardAppearance {
  return {
    // Match IT-Tools shell: no immersive wallpaper by default.
    wallpaperMode: 'none',
    solidColor: '',
    gradientFrom: '#18a058',
    gradientTo: '#2080f0',
    imageUrl: '',
    overlay: 0,
    columns: 4,
    showClock: true,
    showNotes: true,
    showSearchHint: true,
  };
}

/** Seed shortcuts for a useful first open (user can fully CRUD). */
export function defaultShortcuts(): DashboardShortcut[] {
  return [
    {
      id: createId(),
      title: '密码生成',
      target: '/password-generator',
      kind: 'route',
      icon: '🔑',
      color: '',
    },
    {
      id: createId(),
      title: 'UUID',
      target: '/uuid-generator',
      kind: 'route',
      icon: '🧬',
      color: '',
    },
    {
      id: createId(),
      title: 'JSON 查看',
      target: '/json-viewer',
      kind: 'route',
      icon: '{}',
      color: '',
    },
    {
      id: createId(),
      title: 'CPA 转换台',
      target: '/cpa-sub2api-converter',
      kind: 'route',
      icon: '🔁',
      color: '',
    },
    {
      id: createId(),
      title: 'Workflows',
      target: '/workflows',
      kind: 'route',
      icon: '⚡',
      color: '',
    },
    {
      id: createId(),
      title: '全部工具',
      target: '/',
      kind: 'route',
      icon: '🧰',
      color: '',
    },
    {
      id: createId(),
      title: 'GitHub',
      target: 'https://github.com',
      kind: 'url',
      icon: '🐙',
      color: '',
      openInNewTab: true,
    },
    {
      id: createId(),
      title: 'ChatGPT',
      target: 'https://chatgpt.com',
      kind: 'url',
      icon: '🤖',
      color: '',
      openInNewTab: true,
    },
  ];
}

export function defaultDashboardState(): DashboardState {
  return {
    version: 1,
    shortcuts: defaultShortcuts(),
    appearance: defaultAppearance(),
    notes: '',
  };
}
