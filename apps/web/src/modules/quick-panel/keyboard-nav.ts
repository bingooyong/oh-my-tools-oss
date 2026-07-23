export function moveSelection(current: number, delta: number, size: number): number {
  if (size <= 0) {
    return 0;
  }
  const max = size - 1;
  return Math.min(Math.max(current + delta, 0), max);
}

export function selectIndex(size: number, index: number): number | null {
  if (size <= 0) {
    return null;
  }
  if (index < 0 || index >= size) {
    return null;
  }
  return index;
}
