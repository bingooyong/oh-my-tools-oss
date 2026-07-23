import { describe, expect, it } from 'vitest';
import {
  PASSWORD_CANDIDATE_LENGTHS,
  buildQuickActionOptions,
  generatePasswordCandidates,
  matchQuickAction,
  strengthLabel,
} from './quick-actions';

describe('matchQuickAction', () => {
  it('matches exact alfred-style keywords', () => {
    expect(matchQuickAction('pwd')?.kind).toBe('password');
    expect(matchQuickAction('UUID')?.kind).toBe('uuid');
    expect(matchQuickAction(' token ')?.kind).toBe('token');
    expect(matchQuickAction('ts')?.kind).toBe('timestamp');
  });

  it('does not steal long free-text tool searches', () => {
    expect(matchQuickAction('password strength analyser')).toBeNull();
    expect(matchQuickAction('json formatter')).toBeNull();
  });

  it('allows short prefixes', () => {
    expect(matchQuickAction('uu')?.kind).toBe('uuid');
  });
});

describe('password candidates', () => {
  it('generates one candidate per configured length', () => {
    const list = generatePasswordCandidates();
    expect(list).toHaveLength(PASSWORD_CANDIDATE_LENGTHS.length);
    list.forEach((pwd, i) => {
      expect(pwd).toHaveLength(PASSWORD_CANDIDATE_LENGTHS[i]);
    });
  });

  it('labels longer mixed passwords as stronger', () => {
    expect(strengthLabel('Aa1!Aa1!Aa1!Aa1!Aa1!')).toMatch(/strong|good/);
    expect(strengthLabel('short')).toBe('weak');
  });
});

describe('buildQuickActionOptions', () => {
  it('returns empty for normal queries', () => {
    expect(buildQuickActionOptions('base64')).toEqual([]);
  });

  it('returns copyable password options for pwd', () => {
    const options = buildQuickActionOptions('pwd');
    expect(options.length).toBeGreaterThanOrEqual(3);
    expect(options.every(o => o.category === 'Quick Actions')).toBe(true);
    expect(options.every(o => typeof o.action === 'function')).toBe(true);
    expect(options[0].name.length).toBeGreaterThan(8);
  });

  it('returns uuid options for uuid', () => {
    const options = buildQuickActionOptions('uuid');
    expect(options.length).toBe(5);
    expect(options[0].name).toMatch(
      /^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i,
    );
  });
});
