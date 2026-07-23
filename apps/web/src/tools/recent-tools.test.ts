import { describe, expect, it } from 'vitest';
import {
  isFavoritePath,
  pushRecentPath,
  resolveToolsByPaths,
  toggleFavoritePath,
} from './recent-tools';
import { MVP_TOOL_ROUTES } from './registry/tool-definition';

describe('recent/favorites pure helpers (P2-T3/T4/T13)', () => {
  it('records recent paths in MRU order without duplicates', () => {
    let paths: string[] = [];
    paths = pushRecentPath(paths, MVP_TOOL_ROUTES['uuid-generator']);
    paths = pushRecentPath(paths, MVP_TOOL_ROUTES['url-encoder']);
    paths = pushRecentPath(paths, MVP_TOOL_ROUTES['uuid-generator']);
    expect(paths[0]).toBe(MVP_TOOL_ROUTES['uuid-generator']);
    expect(paths[1]).toBe(MVP_TOOL_ROUTES['url-encoder']);
    expect(paths.filter(p => p === MVP_TOOL_ROUTES['uuid-generator'])).toHaveLength(1);
  });

  it('ignores non-path payloads', () => {
    expect(pushRecentPath([], 'not-a-path')).toEqual([]);
    expect(pushRecentPath([], '')).toEqual([]);
    const raw = JSON.stringify(pushRecentPath([], '/json-prettify'));
    expect(raw).not.toMatch(/rawJson|input|payload|encodeInput/);
    expect(JSON.parse(raw)).toEqual(['/json-prettify']);
  });

  it('resolves tools by path order', () => {
    const tools = [
      { path: '/a', name: 'A' },
      { path: '/b', name: 'B' },
    ];
    expect(resolveToolsByPaths(['/b', '/a', '/missing'], tools).map(t => t.path)).toEqual(['/b', '/a']);
  });

  it('favorites use path identity', () => {
    let favs: string[] = [];
    favs = toggleFavoritePath(favs, '/uuid-generator', true);
    expect(isFavoritePath(favs, '/uuid-generator')).toBe(true);
    favs = toggleFavoritePath(favs, '/uuid-generator', false);
    expect(isFavoritePath(favs, '/uuid-generator')).toBe(false);
  });
});
