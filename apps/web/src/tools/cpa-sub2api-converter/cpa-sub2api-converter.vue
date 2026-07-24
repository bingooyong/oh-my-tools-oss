<script setup lang="ts">
import { computed, ref, watch } from 'vue';
import { NTag, NSwitch } from 'naive-ui';
import { useCopy } from '@/composable/copy';
import {
  SAMPLE_CPA_JSON,
  SAMPLE_SUB2API_JSON,
  downloadText,
  runConversion,
  zipTextFiles,
  downloadBlob,
  type ConvertDirection,
  type ConvertBundle,
  type ParseError,
} from './cpa-sub2api-converter.service';

const direction = ref<ConvertDirection>('cpa-to-sub');
const sourceText = ref('');
const files = ref<Array<{ name: string; text: string }>>([]);
const pretty = ref(true);
const parseErrors = ref<ParseError[]>([]);
const bundle = ref<ConvertBundle | null>(null);

const inputTitle = computed(() =>
  direction.value === 'cpa-to-sub' ? '输入 CPA auth JSON' : '输入 sub2api DataPayload',
);
const inputHint = computed(() =>
  direction.value === 'cpa-to-sub'
    ? '支持单个对象、数组、NDJSON、连续粘贴多个 JSON 对象，也支持多选 .json 文件。'
    : '粘贴 sub2api 导出的 DataPayload（type=sub2api-data），或选择 JSON 文件。',
);
const outputTitle = computed(() =>
  direction.value === 'cpa-to-sub' ? 'sub2api 导入包' : 'CPA auth 文件包',
);
const outputHint = computed(() =>
  direction.value === 'cpa-to-sub'
    ? '输出为 sub2api 前端导入弹窗读取的 DataPayload 文件。'
    : '反向转换会生成 ZIP，解压后每个账号一个 CLIProxyAPI 原生 auth JSON。',
);

const sourcePlaceholder = computed(() =>
  direction.value === 'cpa-to-sub'
    ? '粘贴 CLIProxyAPI auth JSON，例如：\n{"type":"xai","email":"me@example.com","access_token":"..."}'
    : '粘贴 sub2api-data JSON（含 accounts 数组）',
);

const outputText = computed(() => {
  if (!bundle.value?.outputText) {
    return direction.value === 'cpa-to-sub'
      ? '转换成功后会在这里生成 JSON。'
      : '转换成功后会在这里生成 ZIP 清单预览。';
  }
  if (!pretty.value) {
    try {
      return JSON.stringify(JSON.parse(bundle.value.outputText));
    }
    catch {
      return bundle.value.outputText;
    }
  }
  return bundle.value.outputText;
});

const { copy } = useCopy({ source: outputText, text: '已复制到剪贴板' });

const canDownload = computed(() => {
  if (!bundle.value) {
    return false;
  }
  return direction.value === 'cpa-to-sub'
    ? bundle.value.stats.accounts > 0
    : bundle.value.stats.accounts > 0;
});

function convertNow() {
  const { bundle: next, parseErrors: errs } = runConversion(direction.value, sourceText.value, files.value);
  parseErrors.value = errs;
  bundle.value = next;
}

watch([direction, sourceText, files], () => {
  // Auto-convert when there is any input
  if (sourceText.value.trim() || files.value.length) {
    convertNow();
  }
  else {
    bundle.value = null;
    parseErrors.value = [];
  }
}, { deep: true });

function setDirection(next: ConvertDirection) {
  direction.value = next;
}

function loadSample() {
  sourceText.value = direction.value === 'cpa-to-sub' ? SAMPLE_CPA_JSON : SAMPLE_SUB2API_JSON;
  files.value = [];
}

function clearAll() {
  sourceText.value = '';
  files.value = [];
  bundle.value = null;
  parseErrors.value = [];
}

async function onFilesSelected(event: Event) {
  const input = event.target as HTMLInputElement;
  const list = input.files;
  if (!list?.length) {
    return;
  }
  const next: Array<{ name: string; text: string }> = [];
  for (const file of Array.from(list)) {
    next.push({ name: file.name, text: await file.text() });
  }
  files.value = [...files.value, ...next];
  input.value = '';
}

function removeFile(index: number) {
  files.value = files.value.filter((_, i) => i !== index);
}

async function onDrop(event: DragEvent) {
  event.preventDefault();
  const list = event.dataTransfer?.files;
  if (!list?.length) {
    return;
  }
  const next: Array<{ name: string; text: string }> = [];
  for (const file of Array.from(list)) {
    if (!/\.json$/i.test(file.name) && file.type && !file.type.includes('json') && !file.type.includes('text')) {
      continue;
    }
    next.push({ name: file.name, text: await file.text() });
  }
  if (next.length) {
    files.value = [...files.value, ...next];
  }
}

async function downloadPrimary() {
  if (!bundle.value || !canDownload.value) {
    return;
  }
  if (direction.value === 'cpa-to-sub') {
    downloadText(bundle.value.fileName, bundle.value.outputText || JSON.stringify(bundle.value.output, null, 2));
    return;
  }
  const zip = await zipTextFiles(bundle.value.cpaFiles.map(f => ({ name: f.name, content: f.content })));
  downloadBlob(bundle.value.fileName || 'cliproxyapi-auth-files.zip', zip);
}

async function downloadSplit() {
  if (!bundle.value || direction.value !== 'cpa-to-sub' || !bundle.value.sub2apiFiles.length) {
    return;
  }
  const zip = await zipTextFiles(bundle.value.sub2apiFiles);
  downloadBlob('sub2api-accounts-split.zip', zip);
}
</script>

<template>
  <div class="cvt-tool">
    <c-card mb-4>
      <div flex flex-wrap items-center justify-between gap-3>
        <div>
          <div text-lg font-bold>
            账号凭证格式转换台
          </div>
          <div mt-1 text-sm op-70>
            浏览器本地解析/生成。规则对齐
            <c-link href="https://github.com/semyin/cvt" target="_blank" rel="noopener">
              semyin/cvt
            </c-link>
            （CLIProxyAPI 411d7d41 / sub2api da85cc7e）。
          </div>
        </div>
        <div flex flex-wrap gap-2>
          <c-button
            size="small"
            :type="direction === 'cpa-to-sub' ? 'primary' : 'default'"
            @click="setDirection('cpa-to-sub')"
          >
            CPA → sub2api
          </c-button>
          <c-button
            size="small"
            :type="direction === 'sub-to-cpa' ? 'primary' : 'default'"
            @click="setDirection('sub-to-cpa')"
          >
            sub2api → CPA
          </c-button>
        </div>
      </div>
    </c-card>

    <div class="cvt-grid">
      <!-- Input -->
      <c-card>
        <div mb-2 flex items-start justify-between gap-2>
          <div>
            <div font-bold>
              {{ inputTitle }}
            </div>
            <div mt-1 text-sm op-70>
              {{ inputHint }}
            </div>
          </div>
        </div>

        <div mb-3 flex flex-wrap gap-2>
          <c-button size="small" @click="loadSample">
            载入示例
          </c-button>
          <c-button size="small" @click="clearAll">
            清空
          </c-button>
          <label class="file-btn">
            <input type="file" accept=".json,application/json,text/json,text/plain" multiple hidden @change="onFilesSelected">
            <span>选择 JSON 文件</span>
          </label>
        </div>

        <div
          class="dropzone"
          @dragover.prevent
          @drop="onDrop"
        >
          选择或拖入 JSON 文件（多文件会合并转换；文件只在当前浏览器会话中读取）。
        </div>

        <div v-if="files.length" mt-2 flex flex-wrap gap-2>
          <NTag
            v-for="(f, i) in files"
            :key="`${f.name}-${i}`"
            closable
            size="small"
            @close="removeFile(i)"
          >
            {{ f.name }}
          </NTag>
        </div>

        <c-input-text
          v-model:value="sourceText"
          mt-3
          multiline
          rows="14"
          raw-text
          monospace
          :placeholder="sourcePlaceholder"
        />
      </c-card>

      <!-- Output -->
      <c-card>
        <div mb-2 flex flex-wrap items-start justify-between gap-2>
          <div>
            <div font-bold>
              {{ outputTitle }}
            </div>
            <div mt-1 text-sm op-70>
              {{ outputHint }}
            </div>
          </div>
          <div flex flex-wrap gap-2>
            <c-button size="small" :disabled="!bundle?.outputText" @click="copy()">
              复制
            </c-button>
            <c-button size="small" :disabled="!canDownload" @click="downloadPrimary">
              {{ direction === 'cpa-to-sub' ? '下载 JSON' : '下载 ZIP' }}
            </c-button>
            <c-button
              v-if="direction === 'cpa-to-sub'"
              size="small"
              :disabled="!bundle?.sub2apiFiles?.length"
              @click="downloadSplit"
            >
              拆分 ZIP
            </c-button>
          </div>
        </div>

        <div class="stats">
          <div class="stat">
            <div class="stat-label">
              输入记录
            </div>
            <div class="stat-value">
              {{ bundle?.stats.records ?? 0 }}
            </div>
          </div>
          <div class="stat">
            <div class="stat-label">
              已生成
            </div>
            <div class="stat-value">
              {{ bundle?.stats.accounts ?? 0 }}
            </div>
          </div>
          <div class="stat">
            <div class="stat-label">
              代理
            </div>
            <div class="stat-value">
              {{ bundle?.stats.proxies ?? 0 }}
            </div>
          </div>
          <div class="stat">
            <div class="stat-label">
              跳过
            </div>
            <div class="stat-value">
              {{ bundle?.stats.skipped ?? 0 }}
            </div>
          </div>
        </div>

        <div mt-3 overflow-auto>
          <table class="preview-table">
            <thead>
              <tr>
                <th>名称</th>
                <th>平台</th>
                <th>类型</th>
                <th>状态</th>
              </tr>
            </thead>
            <tbody>
              <tr v-if="!bundle?.preview?.length">
                <td colspan="4" op-50>
                  等待有效账号
                </td>
              </tr>
              <tr v-for="(row, idx) in bundle?.preview || []" :key="idx">
                <td>
                  <div>{{ row.name }}</div>
                  <div v-if="row.reason" text-xs op-60>
                    {{ row.reason }}
                  </div>
                </td>
                <td>{{ row.platform }}</td>
                <td>{{ row.type }}</td>
                <td>
                  <NTag size="small" :type="row.status === 'skipped' ? 'warning' : 'success'" :bordered="false">
                    {{ row.status }}
                  </NTag>
                </td>
              </tr>
            </tbody>
          </table>
        </div>

        <div v-if="parseErrors.length || bundle?.skipped?.length" mt-3>
          <div v-for="(err, i) in parseErrors" :key="`pe-${i}`" text-sm text-red-500>
            解析：{{ err.source }} — {{ err.reason }}
          </div>
          <div v-for="(sk, i) in bundle?.skipped || []" :key="`sk-${i}`" text-sm op-70>
            跳过：{{ sk.source }} — {{ sk.reason }}
          </div>
        </div>

        <div mt-3 flex items-center justify-between>
          <div text-sm op-60>
            转换成功后在下方生成结果
          </div>
          <label flex items-center gap-2 text-sm>
            <NSwitch v-model:value="pretty" size="small" />
            格式化 JSON
          </label>
        </div>

        <c-input-text
          mt-2
          :value="outputText"
          multiline
          rows="14"
          raw-text
          monospace
          readonly
        />
      </c-card>
    </div>

    <c-card mt-4>
      <div text-sm op-70>
        <strong>说明：</strong>
        两个方向都只转换账号凭证，不携带代理配置；CPA 的 <code>disabled=true</code> 账号会跳过；
        sub2api → CPA 遇到 Gemini 会明确跳过（最新 CPA 已移除 Gemini auth）；
        无 <code>access_token</code> 的 agentIdentity 会话无法还原为 CPA 文件。
      </div>
    </c-card>
  </div>
</template>

<style scoped lang="less">
.cvt-tool {
  width: 100%;
  max-width: 100%;
  min-width: 0;
  box-sizing: border-box;
}

.cvt-grid {
  display: grid;
  grid-template-columns: 1fr;
  gap: 16px;
  width: 100%;
  align-items: stretch;
}

// Side-by-side on wide viewports (after tool shell expands beyond ~960px).
@media (min-width: 960px) {
  .cvt-grid {
    grid-template-columns: minmax(0, 1fr) minmax(0, 1fr);
  }
}

.dropzone {
  border: 1px dashed rgba(128, 128, 128, 0.45);
  border-radius: 10px;
  padding: 14px;
  font-size: 13px;
  opacity: 0.75;
  text-align: center;
}

.file-btn {
  display: inline-flex;
  align-items: center;
  padding: 0 10px;
  height: 28px;
  border-radius: 6px;
  border: 1px solid rgba(128, 128, 128, 0.35);
  font-size: 12px;
  cursor: pointer;
  user-select: none;
}

.stats {
  display: grid;
  grid-template-columns: repeat(4, minmax(0, 1fr));
  gap: 8px;
}

@media (max-width: 700px) {
  .stats {
    grid-template-columns: repeat(2, minmax(0, 1fr));
  }
}

.stat {
  border: 1px solid rgba(128, 128, 128, 0.2);
  border-radius: 10px;
  padding: 10px;
}

.stat-label {
  font-size: 12px;
  opacity: 0.65;
}

.stat-value {
  margin-top: 4px;
  font-size: 22px;
  font-weight: 700;
}

.preview-table {
  width: 100%;
  border-collapse: collapse;
  font-size: 13px;
}

.preview-table th,
.preview-table td {
  border-bottom: 1px solid rgba(128, 128, 128, 0.18);
  padding: 8px 6px;
  text-align: left;
  vertical-align: top;
}

.preview-table th {
  opacity: 0.65;
  font-weight: 600;
}

/* Keep long JSON editors usable in either stack or side-by-side layout. */
.cvt-grid :deep(textarea) {
  min-height: 280px;
}

@media (min-width: 960px) {
  .cvt-grid :deep(textarea) {
    min-height: 360px;
  }
}

@media (max-width: 700px) {
  .cvt-grid :deep(textarea) {
    min-height: 220px;
  }

  .preview-table {
    font-size: 12px;
  }
}
</style>
