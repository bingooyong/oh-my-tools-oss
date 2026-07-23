/**
 * ToolDock ToolDefinition freeze (phase 2).
 * Routes, sidebar, search, favorites/recent resolution, tray/quick candidates
 * must derive from registry entries — not hand-maintained parallel lists for MVP tools.
 */

export type ToolRuntime = 'builtin-vue' | 'worker' | 'iframe';

export type ToolPermission =
  | 'clipboard-read'
  | 'clipboard-write'
  | 'fs-read'
  | 'fs-write'
  | 'network'
  | 'shell';

export interface ToolDefinition {
  id: string
  name: string
  description: string
  keywords: string[]
  category: string
  route: string
  runtime: ToolRuntime
  permissions: ToolPermission[]
  supportsQuickPanel: boolean
  supportsClipboardInput: boolean
  redirectFrom?: string[]
  featured?: boolean
  searchBoost?: number
}

/** First-usable MVP tools — freeze for anti-drift gate (P2-T15). */
export const MVP_TOOL_IDS = [
  'uuid-generator',
  'base64-string-converter',
  'json-prettify',
  'url-encoder',
  'date-converter',
] as const;

export type MvpToolId = (typeof MVP_TOOL_IDS)[number];

export const MVP_TOOL_ROUTES: Record<MvpToolId, string> = {
  'uuid-generator': '/uuid-generator',
  'base64-string-converter': '/base64-string-converter',
  'json-prettify': '/json-prettify',
  'url-encoder': '/url-encoder',
  'date-converter': '/date-converter',
};

/** Extra zh keywords so palette search works in Chinese locales (P2-T2). */
export const MVP_ZH_KEYWORDS: Record<MvpToolId, string[]> = {
  'uuid-generator': ['uuid', '唯一标识', '标识符', '生成器'],
  'base64-string-converter': ['base64', '编码', '解码', '字符串'],
  'json-prettify': ['json', '格式化', '美化', '压缩'],
  'url-encoder': ['url', '编码', '解码', '百分号', '链接'],
  'date-converter': ['时间戳', '日期', '时间', '转换', 'timestamp'],
};
