import { describe, expect, it } from 'vitest';
import { assertSameSession, isIframeEnvelope } from './protocol';

describe('iframe protocol (P5)', () => {
  it('accepts valid envelope', () => {
    expect(isIframeEnvelope({
      protocolVersion: 1,
      type: 'ready',
      pluginId: 'md-preview',
      sessionId: 's1',
      requestId: 'r1',
    })).toBe(true);
  });

  it('rejects spoof / bad protocol', () => {
    expect(isIframeEnvelope({ protocolVersion: 2, type: 'ready', pluginId: 'x', sessionId: 's', requestId: 'r' })).toBe(false);
    expect(isIframeEnvelope({ protocolVersion: 1, type: 'eval', pluginId: 'x', sessionId: 's', requestId: 'r' })).toBe(false);
  });

  it('session binding', () => {
    const msg = {
      protocolVersion: 1 as const,
      type: 'result' as const,
      pluginId: 'p',
      sessionId: 's1',
      requestId: 'r',
    };
    expect(assertSameSession(msg, 's1', 'p')).toBe(true);
    expect(assertSameSession(msg, 's2', 'p')).toBe(false);
  });
});
