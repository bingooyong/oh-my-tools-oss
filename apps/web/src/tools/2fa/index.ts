import { ShieldLock } from '@vicons/tabler';
import { defineTool } from '../tool';
import { translate } from '@/plugins/i18n.plugin';

export const tool = defineTool({
  name: translate('tools.2fa.title'),
  path: '/2fa',
  description: translate('tools.2fa.description'),
  keywords: ['2fa', 'mfa', 'totp', 'authenticator', 'otp', 'multi account', 'security'],
  component: () => import('./two-factor-authenticator.vue'),
  icon: ShieldLock,
  createdAt: new Date('2026-08-05'),
});
