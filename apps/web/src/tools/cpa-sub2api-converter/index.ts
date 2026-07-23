import { ArrowsLeftRight } from '@vicons/tabler';
import { defineTool } from '../tool';

export const tool = defineTool({
  name: '账号凭证格式转换台',
  path: '/cpa-sub2api-converter',
  description:
    'CLIProxyAPI (CPA) ↔ sub2api 账号凭证本地转换。浏览器内解析/生成，不上传服务器。',
  keywords: [
    'cpa',
    'cliproxyapi',
    'sub2api',
    'oauth',
    'credential',
    'converter',
    '账号',
    '凭证',
    '转换',
    'codex',
    'claude',
    'xai',
    'grok',
  ],
  component: () => import('./cpa-sub2api-converter.vue'),
  icon: ArrowsLeftRight,
  createdAt: new Date('2026-07-23'),
});
