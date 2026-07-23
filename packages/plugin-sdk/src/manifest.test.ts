import { describe, expect, it } from 'vitest';
import { validateManifest } from './manifest';

describe('plugin manifest v1', () => {
  it('accepts valid worker manifest', () => {
    const r = validateManifest({
      schemaVersion: 1,
      id: 'base64-worker',
      name: 'Base64 Worker',
      version: '1.0.0',
      runtime: 'worker',
      entry: 'index.js',
      permissions: [],
      timeoutMs: 2000,
    });
    expect(r.ok).toBe(true);
    expect(r.manifest?.id).toBe('base64-worker');
  });

  it('rejects path traversal entry and bad id', () => {
    const r = validateManifest({
      schemaVersion: 1,
      id: '../evil',
      name: 'x',
      version: '1.0.0',
      runtime: 'worker',
      entry: '../etc/passwd',
    });
    expect(r.ok).toBe(false);
    expect(r.errors.join(' ')).toMatch(/id|entry/);
  });

  it('rejects unknown permission', () => {
    const r = validateManifest({
      schemaVersion: 1,
      id: 'ok-plugin',
      name: 'ok',
      version: '0.0.1',
      runtime: 'iframe',
      entry: 'index.html',
      permissions: ['root'],
    });
    expect(r.ok).toBe(false);
  });
});
