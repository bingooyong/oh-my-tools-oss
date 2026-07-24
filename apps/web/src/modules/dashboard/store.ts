import { defineStore } from 'pinia';
import { defaultAppearance, defaultDashboardState, defaultShortcuts, createId } from './defaults';
import {
  loadDashboardState,
  normalizeAppearance,
  normalizeShortcut,
  saveDashboardState,
  wallpaperCss,
} from './storage';
import type {
  DashboardAppearance,
  DashboardShortcut,
  DashboardState,
  ShortcutDraft,
} from './types';

export const useDashboardStore = defineStore('tooldock-dashboard', () => {
  const state = ref<DashboardState>(loadDashboardState());

  function persist() {
    saveDashboardState(state.value);
  }

  function reload() {
    state.value = loadDashboardState();
  }

  function setShortcuts(list: DashboardShortcut[]) {
    state.value = {
      ...state.value,
      shortcuts: list
        .map(s => normalizeShortcut(s))
        .filter((s): s is DashboardShortcut => Boolean(s)),
    };
    persist();
  }

  function addShortcut(draft: ShortcutDraft): DashboardShortcut | null {
    const next = normalizeShortcut({
      id: createId(),
      title: draft.title,
      target: draft.target,
      icon: draft.icon,
      color: draft.color,
      openInNewTab: draft.openInNewTab,
    });
    if (!next) {
      return null;
    }
    state.value = {
      ...state.value,
      shortcuts: [...state.value.shortcuts, next],
    };
    persist();
    return next;
  }

  function updateShortcut(id: string, draft: ShortcutDraft): boolean {
    const idx = state.value.shortcuts.findIndex(s => s.id === id);
    if (idx < 0) {
      return false;
    }
    const next = normalizeShortcut({
      ...state.value.shortcuts[idx],
      title: draft.title,
      target: draft.target,
      icon: draft.icon,
      color: draft.color,
      openInNewTab: draft.openInNewTab,
    });
    if (!next) {
      return false;
    }
    const list = [...state.value.shortcuts];
    list[idx] = next;
    state.value = { ...state.value, shortcuts: list };
    persist();
    return true;
  }

  function removeShortcut(id: string) {
    state.value = {
      ...state.value,
      shortcuts: state.value.shortcuts.filter(s => s.id !== id),
    };
    persist();
  }

  function reorderShortcuts(list: DashboardShortcut[]) {
    setShortcuts(list);
  }

  function updateAppearance(partial: Partial<DashboardAppearance>) {
    state.value = {
      ...state.value,
      appearance: normalizeAppearance({ ...state.value.appearance, ...partial }),
    };
    persist();
  }

  function setNotes(notes: string) {
    state.value = {
      ...state.value,
      notes: String(notes ?? '').slice(0, 20_000),
    };
    persist();
  }

  function resetDefaults() {
    state.value = defaultDashboardState();
    persist();
  }

  function resetShortcutsOnly() {
    state.value = {
      ...state.value,
      shortcuts: defaultShortcuts(),
    };
    persist();
  }

  function resetAppearanceOnly() {
    state.value = {
      ...state.value,
      appearance: defaultAppearance(),
    };
    persist();
  }

  const wallpaperStyle = computed(() => wallpaperCss(state.value.appearance));
  const columns = computed(() => state.value.appearance.columns);

  return {
    state,
    shortcuts: computed(() => state.value.shortcuts),
    appearance: computed(() => state.value.appearance),
    notes: computed(() => state.value.notes),
    wallpaperStyle,
    columns,
    reload,
    addShortcut,
    updateShortcut,
    removeShortcut,
    reorderShortcuts,
    updateAppearance,
    setNotes,
    resetDefaults,
    resetShortcutsOnly,
    resetAppearanceOnly,
  };
});
