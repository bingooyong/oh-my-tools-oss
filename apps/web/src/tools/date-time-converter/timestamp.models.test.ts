import { describe, expect, it } from 'vitest';
import { parseTimestampInput, secondsToDate } from './timestamp.models';

describe('timestamp models (P2-T9)', () => {
  it('parses seconds', () => {
    const r = parseTimestampInput('0');
    expect(r.ok).toBe(true);
    if (r.ok) {
      expect(r.unit).toBe('s');
      expect(r.date.toISOString()).toBe('1970-01-01T00:00:00.000Z');
    }
  });

  it('parses ms', () => {
    const r = parseTimestampInput('1609459200000');
    expect(r.ok).toBe(true);
    if (r.ok) {
      expect(r.unit).toBe('ms');
      expect(r.date.toISOString()).toBe('2021-01-01T00:00:00.000Z');
    }
  });

  it('handles extreme and invalid', () => {
    expect(parseTimestampInput('').ok).toBe(false);
    expect(parseTimestampInput('abc').ok).toBe(false);
    expect(parseTimestampInput('1.5').ok).toBe(false);
    const extreme = parseTimestampInput('9999999999');
    expect(extreme.ok).toBe(true);
    if (extreme.ok) {
      expect(secondsToDate(9999999999).getTime()).toBe(extreme.date.getTime());
    }
  });
});
