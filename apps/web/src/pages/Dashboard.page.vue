<script setup lang="ts">
import { computed, onMounted, onUnmounted, ref, watch } from 'vue';
import { useRouter } from 'vue-router';
import { useHead } from '@vueuse/head';
import {
  NButton,
  NDrawer,
  NDrawerContent,
  NForm,
  NFormItem,
  NInput,
  NInputNumber,
  NModal,
  NSelect,
  NSlider,
  NSwitch,
  NColorPicker,
  useMessage,
} from 'naive-ui';
import Draggable from 'vuedraggable';
import { storeToRefs } from 'pinia';
import { useDashboardStore } from '@/modules/dashboard/store';
import type { DashboardShortcut, ShortcutDraft } from '@/modules/dashboard/types';

useHead({ title: 'Dashboard - ToolDock' });

const router = useRouter();
const message = useMessage();
const store = useDashboardStore();
const { shortcuts, appearance, notes, wallpaperStyle, columns } = storeToRefs(store);

store.reload();

// Local writable copy so vuedraggable can reorder without fighting readonly computed refs.
const dialList = ref<DashboardShortcut[]>([]);
watch(
  shortcuts,
  (list) => {
    dialList.value = list.map(s => ({ ...s }));
  },
  { immediate: true, deep: true },
);

const now = ref(new Date());
let clockTimer: number | undefined;

onMounted(() => {
  clockTimer = window.setInterval(() => {
    now.value = new Date();
  }, 1000);
});

onUnmounted(() => {
  if (clockTimer) {
    window.clearInterval(clockTimer);
  }
});

const clockText = computed(() =>
  now.value.toLocaleTimeString([], { hour: '2-digit', minute: '2-digit', second: '2-digit' }),
);
const dateText = computed(() =>
  now.value.toLocaleDateString([], { weekday: 'long', year: 'numeric', month: 'long', day: 'numeric' }),
);

const settingsOpen = ref(false);
const editorOpen = ref(false);
const editingId = ref<string | null>(null);
const draft = ref<ShortcutDraft>(emptyDraft());
const editMode = ref(false);

function emptyDraft(): ShortcutDraft {
  return {
    title: '',
    target: '',
    icon: '',
    color: '#3b82f6',
    openInNewTab: true,
  };
}

function openCreate() {
  editingId.value = null;
  draft.value = emptyDraft();
  editorOpen.value = true;
}

function openEdit(item: DashboardShortcut) {
  editingId.value = item.id;
  draft.value = {
    title: item.title,
    target: item.target,
    icon: item.icon ?? '',
    color: item.color ?? '#3b82f6',
    openInNewTab: item.openInNewTab !== false,
  };
  editorOpen.value = true;
}

function saveEditor() {
  if (editingId.value) {
    const ok = store.updateShortcut(editingId.value, draft.value);
    if (!ok) {
      message.error('保存失败：请填写名称和链接');
      return;
    }
    message.success('已更新快捷方式');
  }
  else {
    const created = store.addShortcut(draft.value);
    if (!created) {
      message.error('添加失败：请填写名称和链接');
      return;
    }
    message.success('已添加快捷方式');
  }
  editorOpen.value = false;
}

function removeCurrent() {
  if (!editingId.value) {
    return;
  }
  store.removeShortcut(editingId.value);
  editorOpen.value = false;
  message.success('已删除');
}

function onReorder() {
  store.reorderShortcuts(dialList.value);
}

function openShortcut(item: DashboardShortcut, event?: MouseEvent) {
  if (editMode.value) {
    event?.preventDefault();
    openEdit(item);
    return;
  }
  if (item.kind === 'route') {
    void router.push(item.target);
    return;
  }
  const target = item.openInNewTab === false ? '_self' : '_blank';
  window.open(item.target, target, 'noopener,noreferrer');
}

const gridStyle = computed(() => ({
  gridTemplateColumns: `repeat(${columns.value}, minmax(0, 1fr))`,
}));

const wallpaperModeOptions = [
  { label: '渐变', value: 'gradient' },
  { label: '纯色', value: 'solid' },
  { label: '图片 URL', value: 'image' },
];

// Debounced notes persist while typing
const notesLocal = ref(notes.value);
watch(notes, (v) => {
  if (v !== notesLocal.value) {
    notesLocal.value = v;
  }
});
let notesTimer: number | undefined;
watch(notesLocal, (v) => {
  if (notesTimer) {
    window.clearTimeout(notesTimer);
  }
  notesTimer = window.setTimeout(() => {
    store.setNotes(v);
  }, 300);
});
</script>

<template>
  <div class="dashboard" :style="wallpaperStyle">
    <div class="dashboard-inner">
      <header class="topbar">
        <div class="brand">
          <div class="brand-title">
            ToolDock Dashboard
          </div>
          <div class="brand-sub">
            自定义快捷方式 · 本地保存 · 支持 CRUD
          </div>
        </div>
        <div class="top-actions">
          <NButton size="small" quaternary @click="editMode = !editMode">
            {{ editMode ? '完成编辑' : '编辑模式' }}
          </NButton>
          <NButton size="small" type="primary" @click="openCreate">
            添加快捷方式
          </NButton>
          <NButton size="small" secondary @click="settingsOpen = true">
            外观设置
          </NButton>
          <NButton size="small" quaternary @click="router.push('/')">
            全部工具
          </NButton>
        </div>
      </header>

      <section v-if="appearance.showClock" class="clock-block">
        <div class="clock">
          {{ clockText }}
        </div>
        <div class="date">
          {{ dateText }}
        </div>
        <div v-if="appearance.showSearchHint" class="hint">
          按 <kbd>⌘</kbd><kbd>K</kbd> 打开命令面板 · 点击磁贴打开 · 编辑模式可改删排序
        </div>
      </section>

      <section class="dial-section">
        <Draggable
          :list="dialList"
          item-key="id"
          class="dial-grid"
          :style="gridStyle"
          ghost-class="dial-ghost"
          :animation="180"
          :disabled="!editMode"
          @end="onReorder"
        >
          <template #item="{ element }">
            <button
              type="button"
              class="dial-tile"
              :class="{ editing: editMode }"
              :style="{ '--tile-color': element.color || '#3b82f6' }"
              :title="element.target"
              @click="openShortcut(element, $event)"
              @contextmenu.prevent="openEdit(element)"
            >
              <div class="dial-icon">
                <span>{{ element.icon || element.title.slice(0, 1) }}</span>
              </div>
              <div class="dial-title">
                {{ element.title }}
              </div>
              <div v-if="editMode" class="dial-badge">
                编辑
              </div>
            </button>
          </template>
        </Draggable>

        <button v-if="editMode || dialList.length === 0" type="button" class="add-tile" @click="openCreate">
          <div class="add-plus">
            +
          </div>
          <div>添加</div>
        </button>
      </section>

      <section v-if="appearance.showNotes" class="notes-card">
        <div class="notes-head">
          <strong>便签</strong>
          <span class="op">本地自动保存</span>
        </div>
        <NInput
          v-model:value="notesLocal"
          type="textarea"
          :rows="5"
          placeholder="写点备忘…（仅保存在本机浏览器/应用）"
          class="notes-input"
        />
      </section>
    </div>

    <!-- Shortcut editor -->
    <NModal
      v-model:show="editorOpen"
      preset="card"
      :title="editingId ? '编辑快捷方式' : '添加快捷方式'"
      style="width: min(520px, 92vw)"
      :bordered="false"
      segmented
    >
      <NForm label-placement="top">
        <NFormItem label="名称" required>
          <NInput v-model:value="draft.title" placeholder="例如 GitHub / UUID 生成" maxlength="64" show-count />
        </NFormItem>
        <NFormItem label="链接或工具路径" required>
          <NInput
            v-model:value="draft.target"
            placeholder="https://example.com 或 /uuid-generator"
            maxlength="2048"
          />
        </NFormItem>
        <div class="form-row">
          <NFormItem label="图标（emoji 或短文本）" class="grow">
            <NInput v-model:value="draft.icon" placeholder="🐙 / UUID" maxlength="16" />
          </NFormItem>
          <NFormItem label="磁贴颜色">
            <NColorPicker v-model:value="draft.color" :modes="['hex']" style="width: 140px" />
          </NFormItem>
        </div>
        <NFormItem v-if="/^https?:\/\//i.test(draft.target.trim()) || (!draft.target.startsWith('/') && draft.target.includes('.'))" label="外链打开方式">
          <div class="switch-row">
            <span>新标签页打开</span>
            <NSwitch v-model:value="draft.openInNewTab" />
          </div>
        </NFormItem>
      </NForm>
      <template #footer>
        <div class="modal-footer">
          <NButton v-if="editingId" type="error" secondary @click="removeCurrent">
            删除
          </NButton>
          <div class="spacer" />
          <NButton @click="editorOpen = false">
            取消
          </NButton>
          <NButton type="primary" @click="saveEditor">
            保存
          </NButton>
        </div>
      </template>
    </NModal>

    <!-- Appearance drawer -->
    <NDrawer v-model:show="settingsOpen" :width="360" placement="right">
      <NDrawerContent title="外观与布局" closable>
        <div class="settings-stack">
          <div>
            <div class="label">
              壁纸模式
            </div>
            <NSelect
              :value="appearance.wallpaperMode"
              :options="wallpaperModeOptions"
              @update:value="(v: any) => store.updateAppearance({ wallpaperMode: v })"
            />
          </div>

          <div v-if="appearance.wallpaperMode === 'solid'">
            <div class="label">
              纯色
            </div>
            <NColorPicker
              :value="appearance.solidColor"
              :modes="['hex']"
              @update:value="(v: string) => store.updateAppearance({ solidColor: v })"
            />
          </div>

          <template v-if="appearance.wallpaperMode === 'gradient'">
            <div>
              <div class="label">
                渐变起始
              </div>
              <NColorPicker
                :value="appearance.gradientFrom"
                :modes="['hex']"
                @update:value="(v: string) => store.updateAppearance({ gradientFrom: v })"
              />
            </div>
            <div>
              <div class="label">
                渐变结束
              </div>
              <NColorPicker
                :value="appearance.gradientTo"
                :modes="['hex']"
                @update:value="(v: string) => store.updateAppearance({ gradientTo: v })"
              />
            </div>
          </template>

          <div v-if="appearance.wallpaperMode === 'image'">
            <div class="label">
              图片 URL
            </div>
            <NInput
              :value="appearance.imageUrl"
              placeholder="https://.../wallpaper.jpg"
              @update:value="(v: string) => store.updateAppearance({ imageUrl: v })"
            />
          </div>

          <div>
            <div class="label">
              遮罩浓度 {{ Math.round(appearance.overlay * 100) }}%
            </div>
            <NSlider
              :value="appearance.overlay"
              :min="0"
              :max="0.85"
              :step="0.05"
              @update:value="(v: number) => store.updateAppearance({ overlay: v })"
            />
          </div>

          <div>
            <div class="label">
              快捷方式列数 {{ appearance.columns }}
            </div>
            <NInputNumber
              :value="appearance.columns"
              :min="3"
              :max="10"
              @update:value="(v: number | null) => store.updateAppearance({ columns: v ?? 6 })"
            />
          </div>

          <div class="switch-row">
            <span>显示时钟</span>
            <NSwitch
              :value="appearance.showClock"
              @update:value="(v: boolean) => store.updateAppearance({ showClock: v })"
            />
          </div>
          <div class="switch-row">
            <span>显示便签</span>
            <NSwitch
              :value="appearance.showNotes"
              @update:value="(v: boolean) => store.updateAppearance({ showNotes: v })"
            />
          </div>
          <div class="switch-row">
            <span>显示快捷提示</span>
            <NSwitch
              :value="appearance.showSearchHint"
              @update:value="(v: boolean) => store.updateAppearance({ showSearchHint: v })"
            />
          </div>

          <div class="settings-actions">
            <NButton block secondary @click="store.resetAppearanceOnly()">
              重置外观
            </NButton>
            <NButton block secondary @click="store.resetShortcutsOnly()">
              重置默认快捷方式
            </NButton>
            <NButton block type="error" secondary @click="store.resetDefaults()">
              全部恢复默认
            </NButton>
          </div>

          <p class="settings-note">
            数据保存在本机 <code>localStorage</code>（key: tooldock.dashboard.v1）。
            不含账号同步、书签读取或 Gmail 等浏览器扩展能力。
          </p>
        </div>
      </NDrawerContent>
    </NDrawer>
  </div>
</template>

<style scoped lang="less">
.dashboard {
  min-height: calc(100vh - 70px);
  margin: -12px -8px 0;
  border-radius: 16px;
  color: #f8fafc;
  overflow: hidden;
}

.dashboard-inner {
  max-width: 1200px;
  margin: 0 auto;
  padding: 28px 20px 48px;
}

.topbar {
  display: flex;
  flex-wrap: wrap;
  align-items: flex-start;
  justify-content: space-between;
  gap: 12px;
}

.brand-title {
  font-size: 22px;
  font-weight: 700;
  letter-spacing: 0.2px;
}

.brand-sub {
  margin-top: 4px;
  opacity: 0.75;
  font-size: 13px;
}

.top-actions {
  display: flex;
  flex-wrap: wrap;
  gap: 8px;
}

.clock-block {
  margin-top: 36px;
  text-align: center;
}

.clock {
  font-size: clamp(42px, 8vw, 72px);
  font-weight: 650;
  letter-spacing: 1px;
  line-height: 1.05;
  text-shadow: 0 8px 30px rgba(0, 0, 0, 0.35);
}

.date {
  margin-top: 8px;
  opacity: 0.8;
  font-size: 15px;
}

.hint {
  margin-top: 10px;
  opacity: 0.7;
  font-size: 13px;
}

kbd {
  display: inline-block;
  min-width: 1.4em;
  padding: 1px 6px;
  border-radius: 6px;
  border: 1px solid rgba(255, 255, 255, 0.25);
  background: rgba(255, 255, 255, 0.08);
  font-size: 12px;
}

.dial-section {
  margin-top: 34px;
  position: relative;
}

.dial-grid {
  display: grid;
  gap: 18px 14px;
}

.dial-tile {
  appearance: none;
  border: 0;
  background: transparent;
  color: inherit;
  cursor: pointer;
  display: flex;
  flex-direction: column;
  align-items: center;
  gap: 10px;
  padding: 6px;
  border-radius: 16px;
  transition: transform 0.15s ease, background 0.15s ease;
  position: relative;
}

.dial-tile:hover {
  transform: translateY(-2px);
  background: rgba(255, 255, 255, 0.06);
}

.dial-tile.editing {
  cursor: grab;
}

.dial-icon {
  width: 72px;
  height: 72px;
  border-radius: 20px;
  display: grid;
  place-items: center;
  font-size: 28px;
  font-weight: 700;
  background: linear-gradient(160deg, color-mix(in srgb, var(--tile-color) 78%, white), var(--tile-color));
  box-shadow: 0 10px 28px rgba(0, 0, 0, 0.28);
}

.dial-title {
  max-width: 96px;
  font-size: 13px;
  text-align: center;
  line-height: 1.25;
  opacity: 0.92;
  overflow: hidden;
  text-overflow: ellipsis;
  white-space: nowrap;
}

.dial-badge {
  position: absolute;
  top: 2px;
  right: 8px;
  font-size: 10px;
  padding: 1px 6px;
  border-radius: 999px;
  background: rgba(15, 23, 42, 0.55);
  border: 1px solid rgba(255, 255, 255, 0.18);
}

.dial-ghost {
  opacity: 0.35;
}

.add-tile {
  margin: 18px auto 0;
  display: flex;
  flex-direction: column;
  align-items: center;
  gap: 8px;
  appearance: none;
  border: 1px dashed rgba(255, 255, 255, 0.35);
  background: rgba(255, 255, 255, 0.05);
  color: inherit;
  width: 96px;
  padding: 14px 8px;
  border-radius: 16px;
  cursor: pointer;
}

.add-plus {
  font-size: 28px;
  line-height: 1;
}

.notes-card {
  margin-top: 34px;
  padding: 14px 14px 12px;
  border-radius: 16px;
  background: rgba(15, 23, 42, 0.42);
  border: 1px solid rgba(255, 255, 255, 0.12);
  backdrop-filter: blur(10px);
}

.notes-head {
  display: flex;
  justify-content: space-between;
  margin-bottom: 8px;
  font-size: 13px;
}

.notes-head .op {
  opacity: 0.65;
}

.notes-input :deep(textarea) {
  background: rgba(255, 255, 255, 0.06) !important;
  color: #f8fafc !important;
}

.form-row {
  display: flex;
  gap: 12px;
  flex-wrap: wrap;
}

.form-row .grow {
  flex: 1 1 200px;
}

.switch-row {
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 12px;
  width: 100%;
}

.modal-footer {
  display: flex;
  align-items: center;
  gap: 8px;
}

.modal-footer .spacer {
  flex: 1;
}

.settings-stack {
  display: flex;
  flex-direction: column;
  gap: 16px;
}

.settings-stack .label {
  margin-bottom: 6px;
  font-size: 12px;
  opacity: 0.7;
}

.settings-actions {
  display: flex;
  flex-direction: column;
  gap: 8px;
  margin-top: 8px;
}

.settings-note {
  font-size: 12px;
  opacity: 0.7;
  line-height: 1.5;
}

@media (max-width: 700px) {
  .dashboard-inner {
    padding: 18px 12px 36px;
  }

  .dial-icon {
    width: 60px;
    height: 60px;
    border-radius: 16px;
    font-size: 24px;
  }

  .clock {
    font-size: 40px;
  }
}
</style>
