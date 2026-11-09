/**
 * Typed facade over the ported semyin/cvt converter core.
 * All parsing/generation is browser-local.
 */

import {
  buildCPA as buildCPARaw,
  buildSub2API as buildSub2APIRaw,
  buildZip as buildZipRaw,
  collectEntries as collectEntriesRaw,
  parseInputText as parseInputTextRaw,
  validateSub2APIDataHeader as validateSub2APIDataHeaderRaw,
} from './converter.core';

export type ConvertDirection = 'cpa-to-sub' | 'sub-to-cpa';

export interface InputEntry {
  name: string
  value: unknown
}

export interface ParseError {
  source: string
  reason: string
}

export interface SkippedRecord {
  source: string
  reason: string
}

export interface PreviewRow {
  name: string
  platform: string
  type: string
  expires?: string
  status: string
  reason?: string
  email?: string
}

export interface ConvertStats {
  records: number
  accounts: number
  proxies: number
  skipped: number
}

export interface ConvertBundle {
  direction: ConvertDirection
  stats: ConvertStats
  skipped: SkippedRecord[]
  issues: Array<{ source?: string; reason: string } | string>
  preview: PreviewRow[]
  /** Pretty JSON for the right-hand output panel */
  outputText: string
  /** Suggested download filename for the primary artifact */
  fileName: string
  /** Primary JSON body (sub2api DataPayload or CPA list preview) */
  output: unknown
  /** CPA -> sub2api per-account files */
  sub2apiFiles: Array<{ name: string; content: string }>
  /** sub2api -> CPA per-account auth files */
  cpaFiles: Array<{ name: string; content: string; data: Record<string, unknown> }>
}

function asPreviewRows(previews: any[] = [], skipped: SkippedRecord[] = []): PreviewRow[] {
  const rows: PreviewRow[] = (previews || []).map((p: any) => ({
    name: String(p.name ?? p.source ?? 'account'),
    platform: String(p.platform ?? '-'),
    type: String(p.type ?? '-'),
    expires: p.expires ? String(p.expires) : undefined,
    status: String(p.status ?? 'ok'),
    email: p.email ? String(p.email) : undefined,
  }));
  for (const s of skipped) {
    rows.push({
      name: s.source,
      platform: '-',
      type: '-',
      status: 'skipped',
      reason: s.reason,
    });
  }
  return rows;
}

export function parseInputText(text: string, sourceName = 'input') {
  return parseInputTextRaw(text, sourceName) as {
    entries: InputEntry[]
    errors: ParseError[]
  };
}

export function collectEntries(
  text: string,
  files: Array<{ name: string; text: string }> = [],
) {
  const textResult = text.trim()
    ? parseInputText(text, '粘贴输入')
    : { entries: [] as InputEntry[], errors: [] as ParseError[] };
  const collect = collectEntriesRaw as unknown as (
    input: { entries: InputEntry[]; errors: ParseError[] },
    inputFiles: Array<{ name: string; text: string }>,
  ) => { entries: InputEntry[]; errors: ParseError[] };
  return collect(textResult, files) as {
    entries: InputEntry[]
    errors: ParseError[]
  };
}

export function convertEntries(direction: ConvertDirection, entries: InputEntry[]): ConvertBundle {
  if (direction === 'cpa-to-sub') {
    const result = buildSub2APIRaw(entries) as any;
    const skipped: SkippedRecord[] = result.skipped ?? [];
    const sub2apiFiles = (result.sub2apiFiles ?? []).map((f: any) => ({
      name: String(f.name),
      content: JSON.stringify(f.data ?? f, null, 2),
    }));
    return {
      direction,
      stats: {
        records: entries.length,
        accounts: result.accountCount ?? 0,
        proxies: result.proxyCount ?? 0,
        skipped: skipped.length,
      },
      skipped,
      issues: result.issues ?? [],
      preview: asPreviewRows(result.previews, skipped),
      outputText: result.outputText || (result.output ? JSON.stringify(result.output, null, 2) : ''),
      fileName: result.fileName || 'sub2api-import.json',
      output: result.output,
      sub2apiFiles,
      cpaFiles: [],
    };
  }

  const result = buildCPARaw(entries) as any;
  const skipped: SkippedRecord[] = result.skipped ?? [];
  const cpaFiles = (result.cpaFiles ?? []).map((f: any) => ({
    name: String(f.name),
    data: f.data as Record<string, unknown>,
    content: JSON.stringify(f.data, null, 2),
  }));
  return {
    direction,
    stats: {
      records: result.totalRecordsOverride ?? entries.length,
      accounts: result.accountCount ?? 0,
      proxies: 0,
      skipped: skipped.length,
    },
    skipped,
    issues: result.issues ?? [],
    preview: asPreviewRows(result.previews, skipped),
    outputText: result.outputText || (result.output ? JSON.stringify(result.output, null, 2) : ''),
    fileName: result.fileName || 'cliproxyapi-auth-files.zip',
    output: result.output,
    sub2apiFiles: [],
    cpaFiles,
  };
}

export function runConversion(
  direction: ConvertDirection,
  text: string,
  files: Array<{ name: string; text: string }> = [],
): { bundle: ConvertBundle | null; parseErrors: ParseError[] } {
  const collected = collectEntries(text, files);
  const parseErrors = collected.errors ?? [];
  if (!collected.entries.length) {
    return { bundle: null, parseErrors };
  }
  return {
    bundle: convertEntries(direction, collected.entries),
    parseErrors,
  };
}

export function validateSub2APIDataHeader(value: unknown): string {
  return String(validateSub2APIDataHeaderRaw(value) || '');
}

export async function zipTextFiles(files: Array<{ name: string; content: string }>): Promise<Blob> {
  const bytes: Uint8Array = buildZipRaw(files);
  const copy = new Uint8Array(bytes.byteLength);
  copy.set(bytes);
  return new Blob([copy.buffer], { type: 'application/zip' });
}

export function downloadBlob(filename: string, blob: Blob) {
  const url = URL.createObjectURL(blob);
  const a = document.createElement('a');
  a.href = url;
  a.download = filename;
  document.body.appendChild(a);
  a.click();
  a.remove();
  URL.revokeObjectURL(url);
}

export function downloadText(filename: string, text: string, mime = 'application/json;charset=utf-8') {
  downloadBlob(filename, new Blob([text], { type: mime }));
}

export const SAMPLE_CPA_JSON = `{
  "type": "xai",
  "email": "xai@example.com",
  "access_token": "access-token-example",
  "refresh_token": "refresh-token-example",
  "id_token": "id-token-example",
  "expired": "2099-01-01T00:00:00Z",
  "base_url": "https://cli-chat-proxy.grok.com/v1",
  "auth_kind": "oauth"
}`;

export const SAMPLE_SUB2API_JSON = `{
  "type": "sub2api-data",
  "version": 1,
  "exported_at": "2026-07-14T00:00:00.000Z",
  "proxies": [],
  "accounts": [
    {
      "name": "Grok account",
      "platform": "grok",
      "type": "oauth",
      "credentials": {
        "access_token": "access-grok",
        "refresh_token": "refresh-grok",
        "id_token": "id-grok",
        "token_type": "Bearer",
        "expires_at": "2099-01-01T00:00:00Z",
        "email": "grok@example.com",
        "sub": "subject-2",
        "base_url": "https://cli-chat-proxy.grok.com/v1"
      },
      "concurrency": 1,
      "priority": 1
    }
  ]
}`;
