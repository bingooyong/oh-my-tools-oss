export function secondsToDate(sec: number): Date {
  return new Date(sec * 1000);
}

export function msToDate(ms: number): Date {
  return new Date(ms);
}

export function parseTimestampInput(raw: string): { ok: true, date: Date, unit: 's' | 'ms' } | { ok: false, error: string } {
  const trimmed = raw.trim();
  if (!trimmed) {
    return { ok: false, error: 'Empty timestamp' };
  }
  if (!/^-?\d+$/.test(trimmed)) {
    return { ok: false, error: 'Not an integer timestamp' };
  }
  const n = Number(trimmed);
  if (!Number.isFinite(n)) {
    return { ok: false, error: 'Non-finite timestamp' };
  }
  // Heuristic: 13+ digits → ms, else seconds (supports extreme values)
  if (Math.abs(n) >= 1e12 || trimmed.replace('-', '').length >= 13) {
    return { ok: true, date: msToDate(n), unit: 'ms' };
  }
  return { ok: true, date: secondsToDate(n), unit: 's' };
}
