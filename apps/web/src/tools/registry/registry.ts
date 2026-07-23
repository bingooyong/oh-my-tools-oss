import { toolsWithCategory } from '../index';
import {
  assertMvpAntiDrift,
  buildRegistry,
  deriveQuickPanelCandidates,
  deriveRoutes,
  deriveSearchIndex,
  deriveTrayCandidates,
  findMvpRouteDrift,
} from './adapter';
import type { ToolDefinition } from './tool-definition';

export interface ToolRegistry {
  all: ToolDefinition[]
  routes: string[]
  searchIndex: ReturnType<typeof deriveSearchIndex>
  quickPanel: ToolDefinition[]
  trayCandidates: ToolDefinition[]
  byId: Map<string, ToolDefinition>
  byRoute: Map<string, ToolDefinition>
}

export function createToolRegistry(source = toolsWithCategory): ToolRegistry {
  const all = buildRegistry(source);
  assertMvpAntiDrift(all);

  const byId = new Map(all.map(t => [t.id, t]));
  const byRoute = new Map(all.map(t => [t.route, t]));

  return {
    all,
    routes: deriveRoutes(all),
    searchIndex: deriveSearchIndex(all),
    quickPanel: deriveQuickPanelCandidates(all),
    trayCandidates: deriveTrayCandidates(all),
    byId,
    byRoute,
  };
}

export function getMvpDrift(source = toolsWithCategory) {
  return findMvpRouteDrift(buildRegistry(source));
}
