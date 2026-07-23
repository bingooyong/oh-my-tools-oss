import { type MaybeRef, get, useStorage } from '@vueuse/core';
import { defineStore } from 'pinia';
import type { Ref } from 'vue';
import _ from 'lodash';
import type { Tool, ToolCategory, ToolWithCategory } from './tools.types';
import { toolsWithCategory } from './index';
import { createToolRegistry } from './registry';
import {
  FAVORITE_STORAGE_KEY,
  RECENT_STORAGE_KEY,
  isFavoritePath,
  pushRecentPath,
  resolveToolsByPaths,
  toggleFavoritePath,
} from './recent-tools';

export const useToolStore = defineStore('tools', () => {
  const favoriteToolsName = useStorage(FAVORITE_STORAGE_KEY, []) as Ref<string[]>;
  const recentToolPaths = useStorage(RECENT_STORAGE_KEY, [] as string[]) as Ref<string[]>;
  const { t } = useI18n();

  const tools = computed<ToolWithCategory[]>(() => toolsWithCategory.map((tool) => {
    const toolI18nKey = tool.path.replace(/\//g, '');

    return ({
      ...tool,
      path: tool.path,
      name: t(`tools.${toolI18nKey}.title`, tool.name),
      description: t(`tools.${toolI18nKey}.description`, tool.description),
      category: t(`tools.categories.${tool.category.toLowerCase()}`, tool.category),
    });
  }));

  const toolsByCategory = computed<ToolCategory[]>(() => {
    return _.chain(tools.value)
      .groupBy('category')
      .map((components, name, path) => ({
        name,
        path,
        components,
      }))
      .value();
  });

  const favoriteTools = computed(() => {
    return favoriteToolsName.value
      .map(favoriteName => tools.value.find(({ name, path }) => name === favoriteName || path === favoriteName))
      .filter(Boolean) as ToolWithCategory[];
  });

  const recentTools = computed(() => resolveToolsByPaths(recentToolPaths.value, tools.value));

  /** Registry snapshot derived from upstream tool list (P2-T1). */
  const registry = computed(() => createToolRegistry(toolsWithCategory));

  return {
    tools,
    favoriteTools,
    recentTools,
    recentToolPaths,
    toolsByCategory,
    registry,
    newTools: computed(() => tools.value.filter(({ isNew }) => isNew)),

    addToolToFavorites({ tool }: { tool: MaybeRef<Tool> }) {
      const toolPath = get(tool).path;
      favoriteToolsName.value = toggleFavoritePath(favoriteToolsName.value, toolPath, true);
    },

    removeToolFromFavorites({ tool }: { tool: MaybeRef<Tool> }) {
      const tref = get(tool);
      favoriteToolsName.value = favoriteToolsName.value.filter(
        name => tref.name !== name && tref.path !== name,
      );
    },

    isToolFavorite({ tool }: { tool: MaybeRef<Tool> }) {
      const tref = get(tool);
      return isFavoritePath(favoriteToolsName.value, tref.path, tref.name);
    },

    updateFavoriteTools(newOrder: ToolWithCategory[]) {
      favoriteToolsName.value = newOrder.map(tool => tool.path);
    },

    /** Record tool open — path only, never payload (P2-T4 / P2-T13). */
    recordRecentTool(pathOrTool: string | { path: string }) {
      const path = typeof pathOrTool === 'string' ? pathOrTool : pathOrTool.path;
      recentToolPaths.value = pushRecentPath(recentToolPaths.value, path);
    },

    clearRecentTools() {
      recentToolPaths.value = [];
    },
  };
});
