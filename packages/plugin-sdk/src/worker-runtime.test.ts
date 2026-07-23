import { describe, expect, it } from 'vitest';
import { PluginWorkerRuntime } from './worker-runtime';

describe('PluginWorkerRuntime', () => {
  it('invokes handler and returns result', async () => {
    const rt = new PluginWorkerRuntime({ pluginId: 'p1', sessionId: 's1', timeoutMs: 1000 });
    rt.register('run', (args) => ({ echo: args }));
    const res = await rt.handle({
      protocolVersion: 1,
      type: 'invoke',
      requestId: 'r1',
      pluginId: 'p1',
      sessionId: 's1',
      payload: { method: 'run', args: { a: 1 } },
    });
    expect(res.type).toBe('result');
    expect(res.result).toEqual({ echo: { a: 1 } });
  });

  it('times out long handlers', async () => {
    const rt = new PluginWorkerRuntime({ pluginId: 'p1', sessionId: 's1', timeoutMs: 50 });
    rt.register('run', () => new Promise((resolve) => setTimeout(resolve, 500)));
    const res = await rt.handle({
      protocolVersion: 1,
      type: 'invoke',
      requestId: 'r2',
      pluginId: 'p1',
      sessionId: 's1',
      payload: { method: 'run' },
    });
    expect(res.type).toBe('error');
    expect(res.error?.code).toBe('timeout');
  });

  it('denies missing permission', async () => {
    const rt = new PluginWorkerRuntime({
      pluginId: 'p1',
      sessionId: 's1',
      requiredPermission: 'network',
      assertPermission: () => false,
    });
    rt.register('run', () => 1);
    const res = await rt.handle({
      protocolVersion: 1,
      type: 'invoke',
      requestId: 'r3',
      pluginId: 'p1',
      sessionId: 's1',
      payload: { method: 'run' },
    });
    expect(res.error?.code).toBe('permission_denied');
  });
});
