import { describe, expect, it } from 'vitest';
import {
  DEFAULT_PASSWORD_SPEC,
  buildQuickActionOptions,
  countComposition,
  generateComposedPassword,
  generatePasswordCandidates,
  matchQuickAction,
  parsePasswordQuery,
  strengthLabel,
  totalPasswordLength,
} from './quick-actions';
import { defaultPreferences } from './workflows.storage';

describe('parsePasswordQuery / matchQuickAction (alfred-pwd-gen style)', () => {
  it('defaults to letters=10 digits=3 symbols=3', () => {
    const m = parsePasswordQuery('pwd');
    expect(m?.kind).toBe('password');
    expect(m?.passwordSpec).toEqual(DEFAULT_PASSWORD_SPEC);
    expect(totalPasswordLength(m!.passwordSpec!)).toBe(16);
  });

  it('parses pwd 12 1 1', () => {
    const m = parsePasswordQuery('pwd 12 1 1');
    expect(m?.passwordSpec).toEqual({ letters: 12, digits: 1, symbols: 1 });
  });

  it('fills missing trailing args with provided defaults', () => {
    expect(parsePasswordQuery('pwd 12')?.passwordSpec).toEqual({
      letters: 12,
      digits: 3,
      symbols: 3,
    });
    expect(parsePasswordQuery('pwd 12 1')?.passwordSpec).toEqual({
      letters: 12,
      digits: 1,
      symbols: 3,
    });
  });

  it('does not steal free-text tool searches', () => {
    expect(parsePasswordQuery('password strength analyser')).toBeNull();
    expect(matchQuickAction('json formatter')).toBeNull();
    expect(matchQuickAction('base64')).toBeNull();
  });

  it('matches uuid/token/ts exact keywords', () => {
    expect(matchQuickAction('uuid')?.kind).toBe('uuid');
    expect(matchQuickAction('token')?.kind).toBe('token');
    expect(matchQuickAction('ts')?.kind).toBe('timestamp');
  });

  it('respects disabled workflows', () => {
    const prefs = defaultPreferences();
    prefs.password.enabled = false;
    expect(matchQuickAction('pwd', prefs)).toBeNull();
    expect(buildQuickActionOptions('pwd', prefs)).toEqual([]);
  });

  it('uses configured password defaults for bare pwd', () => {
    const prefs = defaultPreferences();
    prefs.password.letters = 8;
    prefs.password.digits = 2;
    prefs.password.symbols = 0;
    const m = matchQuickAction('pwd', prefs);
    expect(m?.passwordSpec).toEqual({ letters: 8, digits: 2, symbols: 0 });
  });
});

describe('generateComposedPassword', () => {
  it('honors exact composition counts', () => {
    const spec = { letters: 12, digits: 1, symbols: 1 };
    for (let i = 0; i < 20; i += 1) {
      const pwd = generateComposedPassword(spec);
      expect(pwd).toHaveLength(14);
      expect(countComposition(pwd)).toEqual(spec);
    }
  });

  it('default pwd total length is 16', () => {
    const pwd = generateComposedPassword();
    expect(pwd).toHaveLength(16);
    expect(countComposition(pwd)).toEqual(DEFAULT_PASSWORD_SPEC);
  });

  it('returns multiple candidates', () => {
    const list = generatePasswordCandidates({ letters: 10, digits: 3, symbols: 3 }, 6);
    expect(list).toHaveLength(6);
    expect(new Set(list).size).toBeGreaterThan(1);
  });
});

describe('strengthLabel', () => {
  it('labels longer mixed passwords as stronger', () => {
    expect(strengthLabel('Aa1!Aa1!Aa1!Aa1!Aa1!')).toMatch(/strong|good/);
    expect(strengthLabel('short')).toBe('weak');
  });
});

describe('buildQuickActionOptions', () => {
  it('returns empty for normal queries', () => {
    expect(buildQuickActionOptions('base64')).toEqual([]);
  });

  it('returns copyable password options for bare pwd', () => {
    const options = buildQuickActionOptions('pwd');
    expect(options.length).toBe(6);
    expect(options.every(o => o.category === 'Quick Actions')).toBe(true);
    expect(options.every(o => typeof o.action === 'function')).toBe(true);
    expect(options[0].name).toHaveLength(16);
    expect(options[0].description).toContain('pwd 10 3 3');
  });

  it('returns passwords matching pwd 12 1 1', () => {
    const options = buildQuickActionOptions('pwd 12 1 1');
    expect(options.length).toBe(6);
    for (const opt of options) {
      expect(opt.name).toHaveLength(14);
      expect(countComposition(opt.name)).toEqual({ letters: 12, digits: 1, symbols: 1 });
      expect(opt.description).toContain('pwd 12 1 1');
    }
  });

  it('returns uuid options for uuid', () => {
    const options = buildQuickActionOptions('uuid');
    expect(options.length).toBe(5);
    expect(options[0].name).toMatch(
      /^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i,
    );
  });
});
