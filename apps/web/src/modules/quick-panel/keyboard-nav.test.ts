import { describe, expect, it } from 'vitest';
import { moveSelection, selectIndex } from './keyboard-nav';

describe('quick panel keyboard nav (P1-T10)', () => {
  it('moves within bounds', () => {
    expect(moveSelection(0, 1, 5)).toBe(1);
    expect(moveSelection(4, 1, 5)).toBe(4);
    expect(moveSelection(0, -1, 5)).toBe(0);
    expect(moveSelection(2, -1, 5)).toBe(1);
  });

  it('handles empty list', () => {
    expect(moveSelection(0, 1, 0)).toBe(0);
    expect(selectIndex(0, 0)).toBeNull();
  });

  it('selectIndex validates range', () => {
    expect(selectIndex(3, 1)).toBe(1);
    expect(selectIndex(3, 3)).toBeNull();
    expect(selectIndex(3, -1)).toBeNull();
  });
});
