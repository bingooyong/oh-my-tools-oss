import type { Tool, ToolWithCategory } from '../tools.types';
import type { ToolDefinition } from './tool-definition';
import { MVP_TOOL_IDS, MVP_TOOL_ROUTES, MVP_ZH_KEYWORDS, type MvpToolId } from './tool-definition';

function routeToId(route: string): string {
  return route.replace(/^\//, '');
}

function isMvpId(id: string): id is MvpToolId {
  return (MVP_TOOL_IDS as readonly string[]).includes(id);
}

/**
 * Map IT-Tools tool meta → ToolDefinition (strangler adapter).
 * Does not drop non-MVP tools; enriches MVP with zh keywords + freeze fields.
 */
export function toToolDefinition(tool: Tool | ToolWithCategory): ToolDefinition {
  const route = tool.path;
  const id = routeToId(route);
  const category = 'category' in tool && tool.category ? tool.category : 'Tools';
  const zh = isMvpId(id) ? MVP_ZH_KEYWORDS[id] : [];
  const keywords = Array.from(new Set([...(tool.keywords ?? []), ...zh]));

  return {
    id,
    name: tool.name,
    description: tool.description,
    keywords,
    category,
    route,
    runtime: 'builtin-vue',
    permissions: [],
    supportsQuickPanel: true,
    supportsClipboardInput: isMvpId(id),
    redirectFrom: tool.redirectFrom,
    featured: isMvpId(id),
    searchBoost: isMvpId(id) ? 2 : 1,
  };
}

export function buildRegistry(tools: Array<Tool | ToolWithCategory>): ToolDefinition[] {
  return tools.map(toToolDefinition);
}

export function deriveRoutes(registry: ToolDefinition[]): string[] {
  return registry.map(t => t.route);
}

export function deriveSearchIndex(registry: ToolDefinition[]): Array<{
  id: string
  route: string
  name: string
  keywords: string[]
  category: string
  featured?: boolean
}> {
  return registry.map(t => ({
    id: t.id,
    route: t.route,
    name: t.name,
    keywords: t.keywords,
    category: t.category,
    featured: t.featured,
  }));
}

export function deriveQuickPanelCandidates(registry: ToolDefinition[]): ToolDefinition[] {
  return registry.filter(t => t.supportsQuickPanel);
}

export function deriveTrayCandidates(registry: ToolDefinition[], limit = 5): ToolDefinition[] {
  return registry
    .filter(t => t.featured || t.supportsQuickPanel)
    .slice()
    .sort((a, b) => (b.searchBoost ?? 0) - (a.searchBoost ?? 0))
    .slice(0, limit);
}

export function findMvpRouteDrift(registry: ToolDefinition[]): Array<{ id: string, expected: string, actual?: string }> {
  const byId = new Map(registry.map(t => [t.id, t]));
  const drift: Array<{ id: string, expected: string, actual?: string }> = [];

  for (const id of MVP_TOOL_IDS) {
    const expected = MVP_TOOL_ROUTES[id];
    const entry = byId.get(id);
    if (!entry) {
      drift.push({ id, expected, actual: undefined });
      continue;
    }
    if (entry.route !== expected) {
      drift.push({ id, expected, actual: entry.route });
    }
  }
  return drift;
}

/** Fail-closed: each MVP id appears exactly once with frozen route. */
export function assertMvpAntiDrift(registry: ToolDefinition[]): void {
  for (const id of MVP_TOOL_IDS) {
    const matches = registry.filter(t => t.id === id || t.route === MVP_TOOL_ROUTES[id]);
    if (matches.length !== 1) {
      throw new Error(`MVP anti-drift: expected exactly one registry entry for ${id}, found ${matches.length}`);
    }
    if (matches[0].route !== MVP_TOOL_ROUTES[id]) {
      throw new Error(`MVP anti-drift: ${id} route ${matches[0].route} !== ${MVP_TOOL_ROUTES[id]}`);
    }
  }
}
