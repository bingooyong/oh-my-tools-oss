import { describe, expect, it } from 'vitest';
import { base64ToText, textToBase64 } from './base64';

describe('base64 MVP edges (P2-T6)', () => {
  it('roundtrips utf8 / zh / emoji', () => {
    const samples = ['你好世界', 'emoji 🚀✨', 'mixed 中文 and English', ''];
    for (const s of samples) {
      expect(base64ToText(textToBase64(s))).toBe(s);
    }
  });

  it('invalid decode errors', () => {
    expect(() => base64ToText('@@@')).toThrow(/Incorrect base64/);
  });
});
