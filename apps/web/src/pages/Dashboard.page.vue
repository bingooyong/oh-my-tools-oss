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
  NTag,
  NAlert,
  NEmpty,
  useMessage,
  useThemeVars,
} from 'naive-ui';
import Draggable from 'vuedraggable';
import { storeToRefs } from 'pinia';
import { useDashboardStore } from '@/modules/dashboard/store';
import type { DashboardShortcut, ShortcutDraft } from '@/modules/dashboard/types';

useHead({ title: 'Dashboard - ToolDock' });

const router = useRouter();
const message = useMessage();
const theme = useThemeVars();
const store = useDashboardStore();
const { shortcuts, appearance, notes, wallpaperStyle, columns } = storeToRefs(store);

store.reload();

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
  now.value.toLocaleTimeString([], { hour: '2-digit', minute: '2-digit' }),
);
const dateText = computed(() =>
  now.value.toLocaleDateString([], { weekday: 'short', month: 'short', day: 'numeric' }),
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
    color: '',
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
    color: item.color ?? '',
    openInNewTab: item.openInNewTab !== false,
  };
  editorOpen.value = true;
}

function saveEditor() {
  if (editingId.value) {
    if (!store.updateShortcut(editingId.value, draft.value)) {
      message.error('保存失败：请填写名称和链接');
      return;
    }
    message.success('已更新快捷方式');
  }
  else {
    if (!store.addShortcut(draft.value)) {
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

function openShortcut(item: DashboardShortcut) {
  if (editMode.value) {
    openEdit(item);
    return;
  }
  if (item.kind === 'route') {
    void router.push(item.target);
    return;
  }
  window.open(item.target, item.openInNewTab === false ? '_self' : '_blank', 'noopener,noreferrer');
}

const gridStyle = computed(() => ({
  gridTemplateColumns: `repeat(auto-fill, minmax(${columns.value >= 6 ? 160 : 200}px, 1fr))`,
}));

const hasCustomWallpaper = computed(() => appearance.value.wallpaperMode !== 'none');

const wallpaperModeOptions = [
  { label: '跟随主题（推荐）', value: 'none' },
  { label: '纯色', value: 'solid' },
  { label: '渐变', value: 'gradient' },
  { label: '图片 URL', value: 'image' },
];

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
  notesTimer = window.setTimeout(() => store.setNotes(v), 300);
});

const isExternalDraft = computed(() => {
  const t = draft.value.target.trim();
  return /^https?:\/\//i.test(t) || (!t.startsWith('/') && t.includes('.'));
});
</script>

<template>
  <div
    class="dashboard-page"
    :class="{ 'has-wallpaper': hasCustomWallpaper }"
    :style="hasCustomWallpaper ? wallpaperStyle : undefined"
  >
    <div class="page-shell">
      <div class="page-header">
        <div>
          <h1 class="title">
            Dashboard
          </h1>
          <p class="subtitle">
            快捷方式起始页。支持添加、编辑、删除与拖拽排序，数据保存在本机。
          </p>
        </div>
        <div class="header-actions">
          <NButton secondary @click="editMode = !editMode">
            {{ editMode ? '完成编辑' : '编辑模式' }}
          </NButton>
          <NButton type="primary" @click="openCreate">
            添加快捷方式
          </NButton>
          <NButton secondary @click="settingsOpen = true">
            外观
          </NButton>
          <NButton quaternary @click="router.push('/')">
            全部工具
          </NButton>
        </div>
      </div>

      <NAlert v-if="appearance.showSearchHint" type="info" class="mb-5" title="使用提示">
        点击磁贴打开链接或工具；开启「编辑模式」可拖拽排序；右键或点编辑可改删。
        命令面板仍用 <strong>Cmd+K</strong>。
      </NAlert>

      <div v-if="appearance.showClock" class="meta-row">
        <div class="clock-chip">
          <span class="clock">{{ clockText }}</span>
          <span class="date">{{ dateText }}</span>
        </div>
        <NTag v-if="editMode" type="warning" size="small" :bordered="false">
          编辑模式：拖拽排序 / 点击编辑
        </NTag>
      </div>

      <section class="section">
        <div class="section-head">
          <h2>快捷方式</h2>
          <span class="muted">{{ dialList.length }} 个</span>
        </div>

        <NEmpty v-if="dialList.length === 0" description="还没有快捷方式">
          <template #extra>
            <NButton type="primary" size="small" @click="openCreate">
              添加第一个
            </NButton>
          </template>
        </NEmpty>

        <Draggable
          v-else
          :list="dialList"
          item-key="id"
          class="dial-grid"
          :style="gridStyle"
          ghost-class="dial-ghost"
          :animation="160"
          :disabled="!editMode"
          @end="onReorder"
        >
          <template #item="{ element }">
            <div
              class="dial-card-wrap"
              :class="{ editing: editMode }"
              @click="openShortcut(element)"
              @contextmenu.prevent="openEdit(element)"
            >
              <c-card class="dial-card transition !border-2px !hover:border-primary">
                <div class="dial-top">
                  <div
                    class="dial-icon"
                    :style="element.color ? { backgroundColor: element.color, color: '#fff' } : {
                      backgroundColor: theme.primaryColorSuppl || theme.primaryColor,
                      color: '#fff',
                    }"
                  >
                    {{ element.icon || element.title.slice(0, 1) }}
                  </div>
                  <NTag size="tiny" :bordered="false" :type="element.kind === 'route' ? 'info' : 'default'">
                    {{ element.kind === 'route' ? '工具' : '链接' }}
                  </NTag>
                </div>
                <div class="dial-title">
                  {{ element.title }}
                </div>
                <div class="dial-target">
                  {{ element.target }}
                </div>
                <div v-if="editMode" class="edit-hint">
                  点击编辑 · 拖拽排序
                </div>
              </c-card>
            </div>
          </template>
        </Draggable>

        <div v-if="editMode" class="add-row">
          <NButton dashed block @click="openCreate">
            + 添加快捷方式
          </NButton>
        </div>
      </section>

      <section v-if="appearance.showNotes" class="section">
        <div class="section-head">
          <h2>便签</h2>
          <span class="muted">本地自动保存</span>
        </div>
        <c-card>
          <NInput
            v-model:value="notesLocal"
            type="textarea"
            :rows="5"
            placeholder="写点备忘…"
          />
        </c-card>
      </section>
    </div>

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
            <NInput v-model:value="draft.icon" placeholder="🐙 或 UUID" maxlength="16" />
          </NFormItem>
          <NFormItem label="强调色（可选）">
            <NColorPicker v-model:value="draft.color" :modes="['hex']" style="width: 140px" />
          </NFormItem>
        </div>
        <NFormItem v-if="isExternalDraft" label="外链打开方式">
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

    <NDrawer v-model:show="settingsOpen" :width="360" placement="right">
      <NDrawerContent title="外观与布局" closable>
        <div class="settings-stack">
          <div>
            <div class="label">
              背景模式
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
              :value="appearance.solidColor || '#ffffff'"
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

          <div v-if="appearance.wallpaperMode !== 'none'">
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
              网格密度（影响最小列宽）{{ appearance.columns }}
            </div>
            <NInputNumber
              :value="appearance.columns"
              :min="3"
              :max="10"
              @update:value="(v: number | null) => store.updateAppearance({ columns: v ?? 4 })"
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
            <span>显示使用提示</span>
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
            默认跟随应用主题（与 Workflows / 工具页一致）。壁纸仅为可选增强，数据在
            <code>tooldock.dashboard.v1</code>。
          </p>
        </div>
      </NDrawerContent>
    </NDrawer>
  </div>
</template>

<style scoped lang="less">
.dashboard-page {
  min-height: calc(100vh - 80px);
}

.dashboard-page.has-wallpaper {
  margin: -8px -4px 0;
  border-radius: 12px;
  overflow: hidden;
}

.page-shell {
  max-width: 1100px;
  margin: 0 auto;
  padding: 32px 16px 48px;
}

.page-header {
  display: flex;
  flex-wrap: wrap;
  align-items: flex-start;
  justify-content: space-between;
  gap: 12px;
  margin-bottom: 16px;
}

.title {
  margin: 0;
  font-size: 28px;
  font-weight: 700;
  line-height: 1.2;
}

.subtitle {
  margin: 8px 0 0;
  opacity: 0.7;
  max-width: 52ch;
  line-height: 1.5;
}

.header-actions {
  display: flex;
  flex-wrap: wrap;
  gap: 8px;
}

.meta-row {
  display: flex;
  flex-wrap: wrap;
  align-items: center;
  gap: 10px;
  margin-bottom: 18px;
}

.clock-chip {
  display: inline-flex;
  align-items: baseline;
  gap: 10px;
  padding: 6px 12px;
  border-radius: 999px;
  border: 1px solid var(--n-border-color, rgba(128, 128, 128, 0.28));
  background: var(--n-color, transparent);
}

.clock {
  font-size: 18px;
  font-weight: 650;
  font-variant-numeric: tabular-nums;
}

.date {
  font-size: 13px;
  opacity: 0.65;
}

.section {
  margin-top: 8px;
  margin-bottom: 28px;
}

.section-head {
  display: flex;
  align-items: baseline;
  justify-content: space-between;
  margin-bottom: 12px;
}

.section-head h2 {
  margin: 0;
  font-size: 16px;
  font-weight: 600;
  opacity: 0.85;
}

.muted {
  font-size: 12px;
  opacity: 0.55;
}

.dial-grid {
  display: grid;
  gap: 12px;
}

.dial-card-wrap {
  cursor: pointer;
}

.dial-card-wrap.editing {
  cursor: grab;
}

.dial-card {
  height: 100%;
  transition: border-color 0.2s ease, transform 0.15s ease;
}

.dial-card-wrap:hover .dial-card {
  transform: translateY(-1px);
}

.dial-top {
  display: flex;
  align-items: flex-start;
  justify-content: space-between;
  gap: 8px;
}

.dial-icon {
  width: 40px;
  height: 40px;
  border-radius: 10px;
  display: grid;
  place-items: center;
  font-size: 18px;
  font-weight: 700;
}

.dial-title {
  margin-top: 10px;
  font-size: 16px;
  font-weight: 600;
  line-height: 1.3;
  overflow: hidden;
  text-overflow: ellipsis;
  white-space: nowrap;
}

.dial-target {
  margin-top: 4px;
  font-size: 12px;
  opacity: 0.55;
  overflow: hidden;
  text-overflow: ellipsis;
  white-space: nowrap;
}

.edit-hint {
  margin-top: 10px;
  font-size: 11px;
  opacity: 0.55;
}

.dial-ghost {
  opacity: 0.4;
}

.add-row {
  margin-top: 12px;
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
  .page-shell {
    padding: 20px 12px 36px;
  }

  .title {
    font-size: 24px;
  }
}
</style>
