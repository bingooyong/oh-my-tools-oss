export type ShortcutTargetKind = 'url' | 'route';

export interface DashboardShortcut {
  id: string
  title: string
  /** External URL (https://...) or internal app route (/uuid-generator) */
  target: string
  kind: ShortcutTargetKind
  /** Optional emoji / short mark shown on the tile */
  icon?: string
  /** Optional custom background color (css color) */
  color?: string
  /** Open external URL in new tab; routes always navigate in-app */
  openInNewTab?: boolean
}

export type WallpaperMode = 'none' | 'solid' | 'gradient' | 'image';

export interface DashboardAppearance {
  wallpaperMode: WallpaperMode
  solidColor: string
  gradientFrom: string
  gradientTo: string
  imageUrl: string
  /** 0–1 overlay darkness for readability */
  overlay: number
  columns: number
  showClock: boolean
  showNotes: boolean
  showSearchHint: boolean
}

export interface DashboardState {
  version: 1
  shortcuts: DashboardShortcut[]
  appearance: DashboardAppearance
  notes: string
}

export interface ShortcutDraft {
  title: string
  target: string
  icon: string
  color: string
  openInNewTab: boolean
}
