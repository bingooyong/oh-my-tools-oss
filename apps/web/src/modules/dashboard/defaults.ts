import type { DashboardAppearance, DashboardShortcut, DashboardState } from './types';

export function createId(prefix = 'sc'): string {
  if (typeof crypto !== 'undefined' && typeof crypto.randomUUID === 'function') {
    return `${prefix}_${crypto.randomUUID()}`;
  }
  return `${prefix}_${Date.now().toString(36)}_${Math.random().toString(36).slice(2, 8)}`;
}

export function defaultAppearance(): DashboardAppearance {
  return {
    wallpaperMode: 'gradient',
    solidColor: '#0f172a',
    gradientFrom: '#0f172a',
    gradientTo: '#1d4ed8',
    imageUrl: '',
    overlay: 0.35,
    columns: 6,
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
      color: '#0ea5e9',
    },
    {
      id: createId(),
      title: 'UUID',
      target: '/uuid-generator',
      kind: 'route',
      icon: '🧬',
      color: '#8b5cf6',
    },
    {
      id: createId(),
      title: 'JSON 查看',
      target: '/json-viewer',
      kind: 'route',
      icon: '{}',
      color: '#f59e0b',
    },
    {
      id: createId(),
      title: 'CPA 转换台',
      target: '/cpa-sub2api-converter',
      kind: 'route',
      icon: '🔁',
      color: '#10b981',
    },
    {
      id: createId(),
      title: 'Workflows',
      target: '/workflows',
      kind: 'route',
      icon: '⚡',
      color: '#6366f1',
    },
    {
      id: createId(),
      title: '全部工具',
      target: '/',
      kind: 'route',
      icon: '🧰',
      color: '#64748b',
    },
    {
      id: createId(),
      title: 'GitHub',
      target: 'https://github.com',
      kind: 'url',
      icon: '🐙',
      color: '#111827',
      openInNewTab: true,
    },
    {
      id: createId(),
      title: 'ChatGPT',
      target: 'https://chatgpt.com',
      kind: 'url',
      icon: '🤖',
      color: '#10a37f',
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
