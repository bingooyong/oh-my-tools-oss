import type { PasswordWorkflowParams, WorkflowId } from './workflows.registry';
import { WORKFLOW_CATALOG } from './workflows.registry';

export const WORKFLOWS_STORAGE_KEY = 'tooldock.workflows.v1';

export interface WorkflowPreference {
  enabled: boolean
  /** Password composition defaults (password workflow only) */
  letters?: number
  digits?: number
  symbols?: number
}

export type WorkflowPreferencesMap = Record<WorkflowId, WorkflowPreference>;

export interface WorkflowsStateFile {
  version: 1
  workflows: WorkflowPreferencesMap
}

const MAX_COMPONENT = 128;

export function clampCount(n: number, fallback: number): number {
  if (!Number.isFinite(n)) {
    return fallback;
  }
  return Math.max(0, Math.min(MAX_COMPONENT, Math.floor(n)));
}

export function defaultPreferences(): WorkflowPreferencesMap {
  const map = {} as WorkflowPreferencesMap;
  for (const def of WORKFLOW_CATALOG) {
    const pref: WorkflowPreference = { enabled: true };
    if (def.defaultParams) {
      pref.letters = def.defaultParams.letters;
      pref.digits = def.defaultParams.digits;
      pref.symbols = def.defaultParams.symbols;
    }
    map[def.id] = pref;
  }
  return map;
}

export function mergePreferences(partial?: Partial<WorkflowPreferencesMap> | null): WorkflowPreferencesMap {
  const base = defaultPreferences();
  if (!partial) {
    return base;
  }
  for (const def of WORKFLOW_CATALOG) {
    const incoming = partial[def.id];
    if (!incoming) {
      continue;
    }
    const next: WorkflowPreference = {
      enabled: incoming.enabled !== false,
    };
    if (def.defaultParams) {
      next.letters = clampCount(incoming.letters ?? def.defaultParams.letters, def.defaultParams.letters);
      next.digits = clampCount(incoming.digits ?? def.defaultParams.digits, def.defaultParams.digits);
      next.symbols = clampCount(incoming.symbols ?? def.defaultParams.symbols, def.defaultParams.symbols);
    }
    base[def.id] = next;
  }
  return base;
}

export function loadWorkflowPreferences(): WorkflowPreferencesMap {
  if (typeof localStorage === 'undefined') {
    return defaultPreferences();
  }
  try {
    const raw = localStorage.getItem(WORKFLOWS_STORAGE_KEY);
    if (!raw) {
      return defaultPreferences();
    }
    const parsed = JSON.parse(raw) as WorkflowsStateFile;
    return mergePreferences(parsed?.workflows);
  }
  catch {
    return defaultPreferences();
  }
}

export function saveWorkflowPreferences(map: WorkflowPreferencesMap): void {
  if (typeof localStorage === 'undefined') {
    return;
  }
  const payload: WorkflowsStateFile = { version: 1, workflows: map };
  localStorage.setItem(WORKFLOWS_STORAGE_KEY, JSON.stringify(payload));
}

export function passwordParamsFromPref(pref: WorkflowPreference | undefined): PasswordWorkflowParams {
  const def = WORKFLOW_CATALOG.find(w => w.id === 'password')!.defaultParams!;
  return {
    letters: clampCount(pref?.letters ?? def.letters, def.letters),
    digits: clampCount(pref?.digits ?? def.digits, def.digits),
    symbols: clampCount(pref?.symbols ?? def.symbols, def.symbols),
  };
}

export function isWorkflowEnabled(map: WorkflowPreferencesMap, id: WorkflowId): boolean {
  return map[id]?.enabled !== false;
}
