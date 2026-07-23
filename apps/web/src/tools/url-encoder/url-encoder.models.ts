export function encodeUrlComponent(input: string): string {
  return encodeURIComponent(input);
}

export function decodeUrlComponent(input: string): string {
  return decodeURIComponent(input);
}

export function tryDecodeUrlComponent(input: string): { ok: true, value: string } | { ok: false, error: string } {
  try {
    return { ok: true, value: decodeURIComponent(input) };
  }
  catch (e) {
    return { ok: false, error: e instanceof Error ? e.message : 'Invalid URL encoding' };
  }
}
