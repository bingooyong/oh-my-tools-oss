/** ToolDock plugin manifest v1 */

export type PluginRuntime = 'worker' | 'iframe';

export type PluginPermission =
  | 'clipboard-read'
  | 'clipboard-write'
  | 'fs-read'
  | 'fs-write'
  | 'network'
  | 'shell'
  | 'storage';

export interface PluginManifestV1 {
  schemaVersion: 1
  id: string
  name: string
  version: string
  description?: string
  author?: string
  runtime: PluginRuntime
  entry: string
  keywords?: string[]
  permissions?: PluginPermission[]
  /** Max execution ms for worker tools; default 5000 */
  timeoutMs?: number
  homepage?: string
  license?: string
}

export const MANIFEST_FILENAME = 'tool.manifest.json';

const ID_RE = /^[a-z0-9][a-z0-9._-]{1,63}$/;
const SEMVER_RE = /^\d+\.\d+\.\d+(-[0-9A-Za-z.-]+)?$/;

export interface ManifestValidationResult {
  ok: boolean
  errors: string[]
  manifest?: PluginManifestV1
}

export function validateManifest(input: unknown): ManifestValidationResult {
  const errors: string[] = [];
  if (!input || typeof input !== 'object') {
    return { ok: false, errors: ['manifest must be an object'] };
  }
  const m = input as Record<string, unknown>;
  if (m.schemaVersion !== 1) {
    errors.push('schemaVersion must be 1');
  }
  if (typeof m.id !== 'string' || !ID_RE.test(m.id)) {
    errors.push('id must match [a-z0-9][a-z0-9._-]{1,63}');
  }
  if (typeof m.name !== 'string' || !m.name.trim()) {
    errors.push('name is required');
  }
  if (typeof m.version !== 'string' || !SEMVER_RE.test(m.version)) {
    errors.push('version must be semver X.Y.Z');
  }
  if (m.runtime !== 'worker' && m.runtime !== 'iframe') {
    errors.push('runtime must be worker|iframe');
  }
  if (typeof m.entry !== 'string' || !m.entry.trim()) {
    errors.push('entry is required');
  } else if (m.entry.includes('..') || m.entry.startsWith('/') || m.entry.includes('\\')) {
    errors.push('entry must be a relative path without .. or absolute roots');
  }
  if (m.permissions !== undefined) {
    if (!Array.isArray(m.permissions)) {
      errors.push('permissions must be an array');
    } else {
      const allowed = new Set([
        'clipboard-read', 'clipboard-write', 'fs-read', 'fs-write', 'network', 'shell', 'storage',
      ]);
      for (const p of m.permissions) {
        if (!allowed.has(String(p))) {
          errors.push(`unknown permission: ${p}`);
        }
      }
    }
  }
  if (m.timeoutMs !== undefined) {
    if (typeof m.timeoutMs !== 'number' || m.timeoutMs < 100 || m.timeoutMs > 60_000) {
      errors.push('timeoutMs must be 100..60000');
    }
  }
  if (errors.length) {
    return { ok: false, errors };
  }
  return {
    ok: true,
    errors: [],
    manifest: {
      schemaVersion: 1,
      id: String(m.id),
      name: String(m.name),
      version: String(m.version),
      description: m.description ? String(m.description) : undefined,
      author: m.author ? String(m.author) : undefined,
      runtime: m.runtime as PluginRuntime,
      entry: String(m.entry),
      keywords: Array.isArray(m.keywords) ? m.keywords.map(String) : [],
      permissions: Array.isArray(m.permissions) ? (m.permissions as PluginPermission[]) : [],
      timeoutMs: typeof m.timeoutMs === 'number' ? m.timeoutMs : 5000,
      homepage: m.homepage ? String(m.homepage) : undefined,
      license: m.license ? String(m.license) : undefined,
    },
  };
}
