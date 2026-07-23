import { describe, expect, it } from 'vitest';
import { formatJson } from './json.models';

describe('json format (P2-T7)', () => {
  it('pretty formats with sorted keys', () => {
    const out = formatJson({ rawJson: '{"b":2,"a":1}', sortKeys: true, indentSize: 2 });
    expect(out).toBe('{\n  "a": 1,\n  "b": 2\n}');
  });

  it('minifies when indent is 0', () => {
    const out = formatJson({ rawJson: '{ "a": 1, "b": 2 }', sortKeys: false, indentSize: 0 });
    expect(out).toBe('{"a":1,"b":2}');
  });

  it('throws on invalid JSON', () => {
    expect(() => formatJson({ rawJson: '{bad' })).toThrow();
  });

  it('accepts JSON5-ish trailing flexibility via JSON5', () => {
    const out = formatJson({ rawJson: "{a: 1,}", sortKeys: true, indentSize: 0 });
    expect(out).toContain('"a"');
  });
});
