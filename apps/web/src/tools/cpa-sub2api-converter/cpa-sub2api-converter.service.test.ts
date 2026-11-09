import { describe, expect, it } from 'vitest';
import {
  SAMPLE_CPA_JSON,
  SAMPLE_SUB2API_JSON,
  convertEntries,
  parseInputText,
  runConversion,
} from './cpa-sub2api-converter.service';

describe('cpa-sub2api-converter', () => {
  it('converts CPA xai auth to sub2api grok account', () => {
    const parsed = parseInputText(SAMPLE_CPA_JSON, 'xai.json');
    expect(parsed.entries).toHaveLength(1);
    const bundle = convertEntries('cpa-to-sub', parsed.entries);
    expect(bundle.stats.accounts).toBe(1);
    expect(bundle.stats.skipped).toBe(0);
    const account = (bundle.output as any).accounts[0];
    expect(account.platform).toBe('grok');
    expect(account.concurrency).toBe(1);
    expect(account.credentials.email).toBe('xai@example.com');
    expect(account.credentials.access_token).toBe('access-token-example');
    expect(bundle.sub2apiFiles.length).toBe(1);
  });

  it('converts sub2api grok account back to CPA xai auth', () => {
    const parsed = parseInputText(SAMPLE_SUB2API_JSON, 'sub2api.json');
    const bundle = convertEntries('sub-to-cpa', parsed.entries);
    expect(bundle.stats.accounts).toBe(1);
    expect(bundle.cpaFiles[0].data.type).toBe('xai');
    expect(bundle.cpaFiles[0].data.email).toBe('grok@example.com');
    expect(bundle.cpaFiles[0].data.access_token).toBe('access-grok');
    // proxy details must not be reintroduced
    expect(bundle.cpaFiles[0].data.proxy_url).toBeUndefined();
  });

  it('skips CPA disabled accounts', () => {
    const { bundle } = runConversion('cpa-to-sub', JSON.stringify({
      type: 'codex',
      access_token: 'a',
      disabled: true,
    }));
    expect(bundle?.stats.accounts).toBe(0);
    expect(bundle?.skipped[0].reason).toMatch(/disabled/i);
  });

  it('skips sub2api gemini reverse conversion', () => {
    const payload = {
      type: 'sub2api-data',
      version: 1,
      exported_at: '2026-07-14T00:00:00Z',
      proxies: [],
      accounts: [{
        name: 'Gemini account',
        platform: 'gemini',
        type: 'oauth',
        credentials: { access_token: 'access-gemini' },
      }],
    };
    const { bundle } = runConversion('sub-to-cpa', JSON.stringify(payload));
    expect(bundle?.stats.accounts).toBe(0);
    expect(bundle?.skipped[0].reason).toMatch(/Gemini/);
  });

  it('accepts arrays of CPA auth objects', () => {
    const arr = [
      { type: 'codex', access_token: 'a1', account_id: 'acc-1' },
      { type: 'claude', access_token: 'a2' },
    ];
    const { bundle } = runConversion('cpa-to-sub', JSON.stringify(arr));
    expect(bundle?.stats.accounts).toBe(2);
    const platforms = (bundle?.output as any).accounts.map((a: any) => a.platform).sort();
    expect(platforms).toEqual(['anthropic', 'openai']);
  });

  it('wraps consecutive sub2api account objects pasted after instruction text', () => {
    const accounts = [
      {
        name: 'alpha@example.com',
        platform: 'openai',
        type: 'oauth',
        credentials: {
          access_token: 'access-alpha',
          refresh_token: 'refresh-alpha',
          email: 'alpha@example.com',
        },
        model_mapping: { 'gpt-test': 'gpt-test' },
        concurrency: 10,
        priority: 1,
        rate_multiplier: 1,
        auto_pause_on_expired: true,
      },
      {
        name: 'beta@example.com',
        platform: 'openai',
        type: 'oauth',
        credentials: {
          access_token: 'access-beta',
          email: 'beta@example.com',
        },
      },
      {
        name: 'gamma@example.com',
        platform: 'openai',
        type: 'oauth',
        credentials: {
          access_token: 'access-gamma',
          email: 'gamma@example.com',
        },
      },
    ];
    const pasted = [
      '=== 使用说明 ===',
      '转格式到：convert.example.test',
      '',
      '=== 卡密内容 ===',
      ...accounts.map(account => JSON.stringify(account)),
    ].join('\n');

    const { bundle, parseErrors } = runConversion('cpa-to-sub', pasted);

    expect(parseErrors).toEqual([]);
    expect(bundle?.stats.accounts).toBe(3);
    expect(bundle?.stats.skipped).toBe(0);
    expect(bundle?.sub2apiFiles).toHaveLength(3);
    expect((bundle?.output as any).accounts).toEqual(accounts);
  });

  it('accepts a GPTSession2CPAandSub2API document without type and version fields', () => {
    const account = {
      name: 'session@example.com',
      platform: 'openai',
      type: 'oauth',
      credentials: {
        access_token: 'access-session',
        email: 'session@example.com',
      },
    };
    const input = {
      exported_at: '2026-08-07T00:00:00.000Z',
      proxies: [],
      accounts: [account],
    };

    const { bundle, parseErrors } = runConversion('cpa-to-sub', JSON.stringify(input));

    expect(parseErrors).toEqual([]);
    expect(bundle?.stats.accounts).toBe(1);
    expect((bundle?.output as any).accounts).toEqual([account]);
  });
});
