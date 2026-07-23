import { defineStore } from 'pinia';
import type { WorkflowId } from './workflows.registry';
import { WORKFLOW_CATALOG } from './workflows.registry';
import type { WorkflowPreference, WorkflowPreferencesMap } from './workflows.storage';
import {
  defaultPreferences,
  loadWorkflowPreferences,
  passwordParamsFromPref,
  saveWorkflowPreferences,
} from './workflows.storage';

export const useWorkflowsStore = defineStore('tooldock-workflows', () => {
  const preferences = ref<WorkflowPreferencesMap>(loadWorkflowPreferences());

  function persist() {
    saveWorkflowPreferences(preferences.value);
  }

  function reload() {
    preferences.value = loadWorkflowPreferences();
  }

  function setEnabled(id: WorkflowId, enabled: boolean) {
    preferences.value = {
      ...preferences.value,
      [id]: { ...preferences.value[id], enabled },
    };
    persist();
  }

  function setPasswordParams(partial: Partial<{ letters: number; digits: number; symbols: number }>) {
    const current = preferences.value.password ?? { enabled: true };
    const next: WorkflowPreference = {
      ...current,
      ...partial,
    };
    // normalize via passwordParamsFromPref
    const normalized = passwordParamsFromPref(next);
    preferences.value = {
      ...preferences.value,
      password: {
        enabled: current.enabled !== false,
        ...normalized,
      },
    };
    persist();
  }

  function resetDefaults() {
    preferences.value = defaultPreferences();
    persist();
  }

  const catalog = computed(() =>
    WORKFLOW_CATALOG.map(def => ({
      ...def,
      preference: preferences.value[def.id],
      enabled: preferences.value[def.id]?.enabled !== false,
      passwordParams: def.id === 'password' ? passwordParamsFromPref(preferences.value.password) : undefined,
    })),
  );

  return {
    preferences,
    catalog,
    setEnabled,
    setPasswordParams,
    resetDefaults,
    reload,
  };
});
