import { readFileSync, readdirSync, statSync } from 'node:fs';
import { join } from 'node:path';
import { describe, expect, it } from 'vitest';

const MVP_DIRS = [
  'uuid-generator',
  'base64-string-converter',
  'json-viewer',
  'url-encoder',
  'date-time-converter',
];

const FORBIDDEN = [
  /\bfetch\s*\(/,
  /\bXMLHttpRequest\b/,
  /\bWebSocket\b/,
  /\baxios\b/,
];

function walk(dir: string): string[] {
  const out: string[] = [];
  for (const name of readdirSync(dir)) {
    const p = join(dir, name);
    const st = statSync(p);
    if (st.isDirectory()) {
      out.push(...walk(p));
    }
    else if (/\.(ts|vue|js)$/.test(name) && !name.includes('.test.') && !name.includes('.spec.') && !name.includes('.e2e.')) {
      out.push(p);
    }
  }
  return out;
}

describe('MVP tools offline (P2-T10)', () => {
  it('MVP tool modules do not use network APIs', () => {
    const root = join(__dirname, '..');
    for (const dirName of MVP_DIRS) {
      const dir = join(root, dirName);
      const files = walk(dir);
      expect(files.length, dirName).toBeGreaterThan(0);
      for (const file of files) {
        const src = readFileSync(file, 'utf8');
        for (const re of FORBIDDEN) {
          expect(src, `${file} matched ${re}`).not.toMatch(re);
        }
      }
    }
  });
});
