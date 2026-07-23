import { describe, expect, it, beforeEach } from 'vitest';
import {
  WORKFLOWS_STORAGE_KEY,
  defaultPreferences,
  loadWorkflowPreferences,
  mergePreferences,
  passwordParamsFromPref,
  saveWorkflowPreferences,
} from './workflows.storage';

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

describe('workflows.storage', () => {
  beforeEach(() => {
    installMemoryLocalStorage();
  });

  it('defaults all workflows enabled with alfred password params', () => {
    const prefs = defaultPreferences();
    expect(prefs.password.enabled).toBe(true);
    expect(passwordParamsFromPref(prefs.password)).toEqual({ letters: 10, digits: 3, symbols: 3 });
    expect(prefs.uuid.enabled).toBe(true);
  });

  it('persists and reloads preferences', () => {
    const prefs = defaultPreferences();
    prefs.uuid.enabled = false;
    prefs.password.letters = 12;
    prefs.password.digits = 1;
    prefs.password.symbols = 1;
    saveWorkflowPreferences(prefs);

    const loaded = loadWorkflowPreferences();
    expect(loaded.uuid.enabled).toBe(false);
    expect(passwordParamsFromPref(loaded.password)).toEqual({ letters: 12, digits: 1, symbols: 1 });
    expect(localStorage.getItem(WORKFLOWS_STORAGE_KEY)).toContain('"version":1');
  });

  it('merges partial safely', () => {
    const merged = mergePreferences({
      password: { enabled: true, letters: 20 },
    } as any);
    expect(merged.password.letters).toBe(20);
    expect(merged.password.digits).toBe(3);
    expect(merged.token.enabled).toBe(true);
  });
});
