/** Schema v1 recent/favorites helpers — path ids only, never tool payloads (P2-T13). */

export const RECENT_LIMIT = 12;
export const RECENT_STORAGE_KEY = 'tooldock.recentToolPaths.v1';
export const FAVORITE_STORAGE_KEY = 'favoriteToolsName';

export function pushRecentPath(paths: string[], path: string, limit = RECENT_LIMIT): string[] {
  if (!path || !path.startsWith('/')) {
    return paths.slice();
  }
  return [path, ...paths.filter(p => p !== path)].slice(0, limit);
}

export function resolveToolsByPaths<T extends { path: string }>(
  paths: string[],
  tools: T[],
): T[] {
  return paths
    .map(path => tools.find(tool => tool.path === path))
    .filter((tool): tool is T => Boolean(tool));
}

export function toggleFavoritePath(favorites: string[], path: string, add: boolean): string[] {
  if (!path) {
    return favorites.slice();
  }
  if (add) {
    return favorites.includes(path) ? favorites.slice() : [...favorites, path];
  }
  return favorites.filter(p => p !== path);
}

export function isFavoritePath(favorites: string[], path: string, name?: string): boolean {
  return favorites.includes(path) || (name ? favorites.includes(name) : false);
}
