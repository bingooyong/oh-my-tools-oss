import { describe, expect, it } from 'vitest';
import { tools, toolsWithCategory } from '../index';
import {
  assertMvpAntiDrift,
  buildRegistry,
  deriveRoutes,
  deriveSearchIndex,
  findMvpRouteDrift,
  toToolDefinition,
} from './adapter';
import { MVP_TOOL_IDS, MVP_TOOL_ROUTES, MVP_ZH_KEYWORDS } from './tool-definition';
import { createToolRegistry } from './registry';

describe('ToolRegistry (P2-T1 / P2-T15)', () => {
  const registry = createToolRegistry();

  it('builds one definition per upstream tool', () => {
    expect(registry.all.length).toBe(toolsWithCategory.length);
    expect(registry.routes.length).toBe(tools.length);
  });

  it('derives routes only from registry (no parallel hand list for MVP)', () => {
    const derived = deriveRoutes(registry.all);
    for (const id of MVP_TOOL_IDS) {
      const route = MVP_TOOL_ROUTES[id];
      expect(derived.filter(r => r === route)).toHaveLength(1);
      expect(tools.filter(t => t.path === route)).toHaveLength(1);
    }
  });

  it('anti-drift hard gate: MVP tools appear exactly once with frozen routes', () => {
    expect(() => assertMvpAntiDrift(registry.all)).not.toThrow();
    expect(findMvpRouteDrift(registry.all)).toEqual([]);

    for (const id of MVP_TOOL_IDS) {
      const matches = registry.all.filter(t => t.id === id);
      expect(matches).toHaveLength(1);
      expect(matches[0].route).toBe(MVP_TOOL_ROUTES[id]);
      expect(registry.byRoute.get(MVP_TOOL_ROUTES[id])?.id).toBe(id);
    }
  });

  it('search index includes en + zh keywords for MVP tools (P2-T2)', () => {
    const index = deriveSearchIndex(registry.all);
    for (const id of MVP_TOOL_IDS) {
      const entry = index.find(t => t.id === id);
      expect(entry, id).toBeTruthy();
      for (const kw of MVP_ZH_KEYWORDS[id]) {
        expect(entry!.keywords.map(k => k.toLowerCase())).toContain(kw.toLowerCase());
      }
    }
  });

  it('quick panel + tray candidates are registry-derived', () => {
    expect(registry.quickPanel.length).toBeGreaterThanOrEqual(MVP_TOOL_IDS.length);
    for (const id of MVP_TOOL_IDS) {
      expect(registry.quickPanel.some(t => t.id === id)).toBe(true);
    }
    expect(registry.trayCandidates.length).toBeGreaterThan(0);
    expect(registry.trayCandidates.every(t => t.route.startsWith('/'))).toBe(true);
  });

  it('adapter preserves redirectFrom', () => {
    const json = tools.find(t => t.path === '/json-prettify')!;
    const def = toToolDefinition(json);
    expect(def.redirectFrom).toContain('/json-viewer');
  });

  it('fails closed when MVP route is duplicated', () => {
    const dup = buildRegistry(toolsWithCategory);
    dup.push({ ...dup[0], id: 'uuid-generator', route: '/uuid-generator' });
    expect(() => assertMvpAntiDrift(dup)).toThrow(/anti-drift/);
  });
});
