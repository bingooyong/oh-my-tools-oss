import { describe, expect, it } from 'vitest';
import { decodeUrlComponent, encodeUrlComponent, tryDecodeUrlComponent } from './url-encoder.models';

describe('url encoder models (P2-T8)', () => {
  it('roundtrips reserved chars and unicode', () => {
    const samples = ['Hello world :)', 'a&b=c?d', '中文测试', 'emoji 😀', 'space and\nnewline'];
    for (const s of samples) {
      expect(decodeUrlComponent(encodeUrlComponent(s))).toBe(s);
    }
  });

  it('encodes percent-worthy characters', () => {
    expect(encodeUrlComponent('a b')).toBe('a%20b');
    expect(encodeUrlComponent('a/b')).toBe('a%2Fb');
  });

  it('handles invalid decode pairs', () => {
    const bad = tryDecodeUrlComponent('%E0%A4%A');
    expect(bad.ok).toBe(false);
  });
});
