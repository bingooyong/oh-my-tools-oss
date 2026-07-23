import { describe, expect, it } from 'vitest';
import { generateUuidV4Bulk, isUuidV4 } from './uuid.models';

describe('uuid models (P2-T5)', () => {
  it('generates valid v4 UUIDs', () => {
    const one = generateUuidV4Bulk(1);
    expect(one).toHaveLength(1);
    expect(isUuidV4(one[0])).toBe(true);
  });

  it('bulk N respects bounds', () => {
    expect(generateUuidV4Bulk(0)).toEqual([]);
    expect(generateUuidV4Bulk(5)).toHaveLength(5);
    expect(generateUuidV4Bulk(100)).toHaveLength(50);
    expect(generateUuidV4Bulk(-3)).toEqual([]);
  });

  it('bulk values are unique enough', () => {
    const bulk = generateUuidV4Bulk(20);
    expect(new Set(bulk).size).toBe(20);
    expect(bulk.every(isUuidV4)).toBe(true);
  });
});
