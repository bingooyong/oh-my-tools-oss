<script setup lang="ts">
import { NSwitch, NInputNumber, NTag, NButton, NAlert } from 'naive-ui';
import { storeToRefs } from 'pinia';
import { useWorkflowsStore } from '@/modules/command-palette/workflows.store';

const workflowsStore = useWorkflowsStore();
const { catalog } = storeToRefs(workflowsStore);

workflowsStore.reload();
</script>

<template>
  <div mx-auto max-w-900px px-4 py-8>
    <div mb-6 flex flex-wrap items-start justify-between gap-3>
      <div>
        <h1 m-0 text-28px font-bold>
          Workflows
        </h1>
        <p mt-2 op-70>
          Alfred-style quick actions for <code>Cmd+K</code>. Enable/disable built-in workflows and set defaults.
        </p>
      </div>
      <NButton secondary @click="workflowsStore.resetDefaults()">
        Reset defaults
      </NButton>
    </div>

    <NAlert type="info" mb-5 title="How to use">
      Open the command palette (<strong>Cmd+K</strong>), type a keyword (for example
      <code>pwd</code> or <code>pwd 12 1 1</code>), then press Enter to copy.
      There is no separate Alfred canvas yet — this page lists the built-in workflows.
    </NAlert>

    <div flex flex-col gap-4>
      <div
        v-for="item in catalog"
        :key="item.id"
        border border-base rounded-lg p-4
        class="workflow-card"
      >
        <div flex flex-wrap items-start justify-between gap-3>
          <div flex-1>
            <div flex flex-wrap items-center gap-2>
              <h2 m-0 text-18px font-semibold>
                {{ item.name }}
              </h2>
              <NTag size="small" :bordered="false" type="info">
                {{ item.category }}
              </NTag>
              <NTag size="small" :bordered="false" :type="item.enabled ? 'success' : 'default'">
                {{ item.enabled ? 'Enabled' : 'Disabled' }}
              </NTag>
            </div>
            <p mt-2 mb-0 op-70>
              {{ item.description }}
            </p>
          </div>
          <div flex items-center gap-2>
            <span text-sm op-60>Enabled</span>
            <NSwitch
              :value="item.enabled"
              @update:value="(v: boolean) => workflowsStore.setEnabled(item.id, v)"
            />
          </div>
        </div>

        <div mt-4 grid gap-3 class="meta-grid">
          <div>
            <div text-xs font-bold uppercase tracking-wide op-50>
              Keywords
            </div>
            <div mt-1 flex flex-wrap gap-1>
              <NTag v-for="kw in item.keywords" :key="kw" size="small" round>
                {{ kw }}
              </NTag>
            </div>
          </div>

          <div>
            <div text-xs font-bold uppercase tracking-wide op-50>
              Syntax
            </div>
            <code mt-1 block text-13px>{{ item.syntax }}</code>
          </div>

          <div>
            <div text-xs font-bold uppercase tracking-wide op-50>
              Examples
            </div>
            <div mt-1 flex flex-wrap gap-2>
              <code v-for="ex in item.examples" :key="ex" text-13px>{{ ex }}</code>
            </div>
          </div>
        </div>

        <div v-if="item.id === 'password'" mt-4 border-t border-base pt-4>
          <div mb-2 text-sm font-semibold>
            Default composition (when typing bare <code>pwd</code>)
          </div>
          <div flex flex-wrap gap-4>
            <label flex items-center gap-2>
              <span text-sm op-70>Letters</span>
              <NInputNumber
                :value="item.passwordParams?.letters ?? 10"
                :min="0"
                :max="128"
                size="small"
                style="width: 110px"
                @update:value="(v: number | null) => workflowsStore.setPasswordParams({ letters: v ?? 10 })"
              />
            </label>
            <label flex items-center gap-2>
              <span text-sm op-70>Digits</span>
              <NInputNumber
                :value="item.passwordParams?.digits ?? 3"
                :min="0"
                :max="128"
                size="small"
                style="width: 110px"
                @update:value="(v: number | null) => workflowsStore.setPasswordParams({ digits: v ?? 3 })"
              />
            </label>
            <label flex items-center gap-2>
              <span text-sm op-70>Symbols</span>
              <NInputNumber
                :value="item.passwordParams?.symbols ?? 3"
                :min="0"
                :max="128"
                size="small"
                style="width: 110px"
                @update:value="(v: number | null) => workflowsStore.setPasswordParams({ symbols: v ?? 3 })"
              />
            </label>
          </div>
          <p mt-2 mb-0 text-sm op-60>
            Effective default length:
            <strong>
              {{ (item.passwordParams?.letters ?? 0) + (item.passwordParams?.digits ?? 0) + (item.passwordParams?.symbols ?? 0) }}
            </strong>
            · Override anytime with <code>pwd 12 1 1</code>
          </p>
        </div>
      </div>
    </div>
  </div>
</template>

<style scoped>
.meta-grid {
  grid-template-columns: repeat(auto-fit, minmax(180px, 1fr));
}
.workflow-card {
  background: color-mix(in srgb, canvas 92%, transparent);
}
</style>
