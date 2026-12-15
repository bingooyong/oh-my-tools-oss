<script setup lang="ts">
import { useEventListener, useTimestamp } from '@vueuse/core';
import { useMessage } from 'naive-ui';
import { computed, onMounted, ref } from 'vue';
import { useI18n } from 'vue-i18n';
import { generateTOTP } from '../otp-code-generator-and-validator/otp.service';
import { createAccount, normalizeSecret, parseAccountLines, parseOtpAuthPayload } from './2fa.parser';
import { loadAccounts, parseAccountsJson, runConfirmedExport, saveAccounts, usesTemporaryAccounts } from './2fa.storage';
import type { ImportError, TwoFactorAccount } from './2fa.types';
import { getTwoFactorErrorCode, twoFactorError } from './2fa.errors';
import { useCopy } from '@/composable/copy';

const accounts = ref<TwoFactorAccount[]>([]);
const batchInput = ref('');
const search = ref('');
const importErrors = ref<ImportError[]>([]);
const importSummary = ref('');
const storageError = ref(false);
const qrStatus = ref<{ type: 'success' | 'error'; text: string } | null>(null);
const qrInput = ref<HTMLInputElement>();
const jsonInput = ref<HTMLInputElement>();
const editing = ref<TwoFactorAccount | null>(null);
const editLabel = ref('');
const editEmail = ref('');
const editSecret = ref('');
const confirmation = ref<'export' | 'clear' | null>(null);
const sensitiveInputProps = {
  autocomplete: 'off',
  autocapitalize: 'off',
  autocorrect: 'off',
  spellcheck: false,
} as const;
const now = useTimestamp({ interval: 1000 });
const message = useMessage();
const { t } = useI18n();
const { copy } = useCopy();
const temporaryAccounts = usesTemporaryAccounts();

if (temporaryAccounts) {
  useEventListener('pagehide', () => {
    accounts.value = [];
    batchInput.value = '';
    editing.value = null;
    editSecret.value = '';
    confirmation.value = null;
  });
}

const secondsRemaining = computed(() => 30 - (Math.floor(now.value / 1000) % 30));
const filteredAccounts = computed(() => {
  const term = search.value.trim().toLowerCase();
  if (!term) {
    return accounts.value;
  }
  return accounts.value.filter(account =>
    [account.label, account.email, account.issuer].some(value => value?.toLowerCase().includes(term)),
  );
});

onMounted(() => {
  const result = loadAccounts();
  if (!result.ok) {
    storageError.value = true;
    return;
  }
  accounts.value = result.accounts;
});

function commitAccounts(next: TwoFactorAccount[]): boolean {
  try {
    accounts.value = saveAccounts(next);
    return true;
  }
  catch {
    message.error(t('tools.2fa.errors.save'));
    return false;
  }
}

function resetStorage(): void {
  if (commitAccounts([])) {
    storageError.value = false;
    message.success(t('tools.2fa.messages.reset'));
  }
}

function formatCode(secret: string): string {
  const code = generateTOTP({ key: secret, now: now.value });
  return `${code.slice(0, 3)} ${code.slice(3)}`;
}

function addAccounts(incoming: TwoFactorAccount[]): { duplicates: number; imported: number; saved: boolean } {
  const seen = new Set(accounts.value.map(account => account.secret));
  const unique = incoming.filter((account) => {
    if (seen.has(account.secret)) {
      return false;
    }
    seen.add(account.secret);
    return true;
  });
  const saved = unique.length === 0 || commitAccounts([...accounts.value, ...unique]);
  return { duplicates: incoming.length - unique.length, imported: saved ? unique.length : 0, saved };
}

function importBatch(): void {
  const result = parseAccountLines(batchInput.value, {
    existingSecrets: accounts.value.map(account => account.secret),
    labelFactory: line => t('tools.2fa.defaultLabel', { line }),
  });
  importErrors.value = result.errors;
  if (result.accounts.length && !commitAccounts([...accounts.value, ...result.accounts])) {
    importSummary.value = t('tools.2fa.errors.save');
    return;
  }
  const details = [
    t('tools.2fa.messages.imported', { count: result.accounts.length }),
    result.duplicates ? t('tools.2fa.messages.duplicates', { count: result.duplicates }) : '',
    result.errors.length ? t('tools.2fa.messages.invalid', { count: result.errors.length }) : '',
  ].filter(Boolean);
  importSummary.value = details.join(', ');
  if (result.accounts.length) {
    batchInput.value = '';
  }
}

async function onQrSelected(event: Event): Promise<void> {
  const input = event.target as HTMLInputElement;
  const file = input.files?.[0];
  input.value = '';
  if (!file) {
    return;
  }
  qrStatus.value = null;
  try {
    const { decodeQrFile } = await import('./2fa.qr');
    const uri = await decodeQrFile(file);
    const incoming = parseOtpAuthPayload(uri).map(draft => createAccount(draft));
    const { duplicates, imported, saved } = addAccounts(incoming);
    if (!saved) {
      qrStatus.value = { type: 'error', text: t('tools.2fa.errors.save') };
      return;
    }
    if (!imported) {
      const text = t('tools.2fa.messages.qrDuplicates');
      qrStatus.value = { type: 'success', text };
      message.info(text);
      return;
    }
    const summary = duplicates
      ? t('tools.2fa.messages.qrImportedWithDuplicates', { imported, duplicates })
      : t(imported === 1 ? 'tools.2fa.messages.qrImportedOne' : 'tools.2fa.messages.qrImportedMany', {
        count: imported,
      });
    qrStatus.value = { type: 'success', text: summary };
    message.success(summary);
  }
  catch (error) {
    const text = translateError(error, 'qrImport');
    qrStatus.value = { type: 'error', text };
    message.error(text);
  }
}

async function onJsonSelected(event: Event): Promise<void> {
  const input = event.target as HTMLInputElement;
  const file = input.files?.[0];
  input.value = '';
  if (!file) {
    return;
  }
  try {
    const incoming = parseAccountsJson(await file.text());
    const { duplicates, imported, saved } = addAccounts(incoming);
    if (!saved) {
      return;
    }
    message.success(
      duplicates
        ? t('tools.2fa.messages.jsonImportedWithDuplicates', { imported, duplicates })
        : t(imported === 1 ? 'tools.2fa.messages.jsonImportedOne' : 'tools.2fa.messages.jsonImportedMany', {
          count: imported,
        }),
    );
  }
  catch (error) {
    message.error(translateError(error, 'jsonImport'));
  }
}

function downloadBackup(content: string): void {
  const blob = new Blob([content], { type: 'application/json' });
  const url = URL.createObjectURL(blob);
  const anchor = document.createElement('a');
  anchor.href = url;
  anchor.download = `tooldock-2fa-${new Date().toISOString().slice(0, 10)}.json`;
  anchor.click();
  URL.revokeObjectURL(url);
}

function requestExport(): void {
  confirmation.value = 'export';
}

function requestClear(): void {
  confirmation.value = 'clear';
}

function confirmAction(): void {
  if (confirmation.value === 'export') {
    runConfirmedExport(true, accounts.value, downloadBackup);
  }
  else if (confirmation.value === 'clear') {
    if (!commitAccounts([])) {
      return;
    }
  }
  confirmation.value = null;
}

function openEdit(account: TwoFactorAccount): void {
  editing.value = account;
  editLabel.value = account.label;
  editEmail.value = account.email ?? '';
  editSecret.value = account.secret;
}

function saveEdit(): void {
  if (!editing.value) {
    return;
  }
  try {
    const secret = normalizeSecret(editSecret.value);
    if (accounts.value.some(account => account.id !== editing.value?.id && account.secret === secret)) {
      throw twoFactorError('duplicateSecret');
    }
    const updated = accounts.value.map(account =>
      account.id === editing.value?.id
        ? {
            ...account,
            label: editLabel.value.trim() || t('tools.2fa.accountFallback'),
            email: editEmail.value.trim() || undefined,
            secret,
            updatedAt: Date.now(),
          }
        : account,
    );
    if (commitAccounts(updated)) {
      editing.value = null;
    }
  }
  catch (error) {
    message.error(translateError(error, 'update'));
  }
}

function removeAccount(account: TwoFactorAccount): void {
  commitAccounts(accounts.value.filter(item => item.id !== account.id));
}

function translateError(error: unknown, fallback: 'invalidLine' | 'jsonImport' | 'qrImport' | 'update'): string {
  return t(`tools.2fa.errors.${getTwoFactorErrorCode(error) ?? fallback}`);
}
</script>

<template>
  <div class="two-factor-tool">
    <section class="import-band">
      <div class="section-heading">
        <div>
          <h2>{{ t('tools.2fa.import.title') }}</h2>
          <p>
            {{ t('tools.2fa.import.hintBefore') }} <code>UID|password|2FA|email|...</code>
            {{ t('tools.2fa.import.hintAfter') }}
          </p>
        </div>
        <n-tag type="success" :bordered="false">
          {{ t('tools.2fa.localOnly') }}
        </n-tag>
      </div>

      <n-input
        v-model:value="batchInput"
        type="textarea"
        :input-props="sensitiveInputProps"
        :disabled="Boolean(storageError)"
        :autosize="{ minRows: 4, maxRows: 10 }"
        placeholder="JBSWY3DPEHPK3PXP&#10;user123|password|JBSWY3DPEHPK3PXP|user@example.com|mail-password"
        :aria-label="t('tools.2fa.import.inputLabel')"
      />

      <div class="toolbar">
        <n-button type="primary" :disabled="Boolean(storageError) || !batchInput.trim()" @click="importBatch">
          {{ t('tools.2fa.import.button') }}
        </n-button>
        <n-button :disabled="Boolean(storageError)" @click="qrInput?.click()">
          <template #icon>
            <icon-mdi-qrcode-scan />
          </template>
          {{ t('tools.2fa.import.qr') }}
        </n-button>
        <n-button :disabled="Boolean(storageError)" @click="jsonInput?.click()">
          <template #icon>
            <icon-mdi-upload />
          </template>
          {{ t('tools.2fa.import.json') }}
        </n-button>
        <n-button :disabled="!accounts.length" @click="requestExport">
          <template #icon>
            <icon-mdi-download />
          </template>
          {{ t('tools.2fa.export.json') }}
        </n-button>
        <input ref="qrInput" hidden type="file" accept="image/*" @change="onQrSelected">
        <input ref="jsonInput" hidden type="file" accept=".json,application/json" @change="onJsonSelected">
      </div>

      <n-alert v-if="storageError" type="error" :title="t('tools.2fa.storage.title')">
        <div class="storage-error">
          <span>{{ t('tools.2fa.storage.loadError') }}</span>
          <n-button size="small" type="error" @click="resetStorage">
            {{ t('tools.2fa.storage.reset') }}
          </n-button>
        </div>
      </n-alert>
      <n-alert type="warning" :bordered="false">
        {{ t(temporaryAccounts ? 'tools.2fa.storage.temporary' : 'tools.2fa.storage.warning') }}
      </n-alert>

      <n-alert v-if="importSummary" type="info" :bordered="false">
        {{ importSummary }}
      </n-alert>
      <n-alert v-if="qrStatus" :type="qrStatus.type" :bordered="false">
        {{ qrStatus.text }}
      </n-alert>
      <n-alert v-if="importErrors.length" type="warning" :title="t('tools.2fa.import.skippedTitle')">
        <ul class="error-list">
          <li v-for="error in importErrors" :key="`${error.line}-${error.reason}`">
            {{
              t('tools.2fa.import.lineError', {
                line: error.line,
                reason: t(`tools.2fa.errors.${error.reason}`),
              })
            }}
          </li>
        </ul>
      </n-alert>
    </section>

    <section class="accounts-band">
      <div class="accounts-toolbar">
        <div class="account-count">
          <h2>{{ t('tools.2fa.authenticator') }}</h2>
          <span>{{
            t(accounts.length === 1 ? 'tools.2fa.accountCountOne' : 'tools.2fa.accountCountMany', {
              count: accounts.length,
            })
          }}</span>
        </div>
        <n-input
          v-model:value="search"
          clearable
          :placeholder="t('tools.2fa.search')"
          :aria-label="t('tools.2fa.search')"
        >
          <template #prefix>
            <icon-mdi-magnify />
          </template>
        </n-input>
        <n-button quaternary type="error" :disabled="!accounts.length" @click="requestClear">
          {{ t('tools.2fa.clearAll') }}
        </n-button>
      </div>

      <n-empty v-if="!accounts.length" :description="t('tools.2fa.empty')" />
      <n-empty v-else-if="!filteredAccounts.length" :description="t('tools.2fa.noMatches')" />

      <div v-else class="desktop-table">
        <table>
          <thead>
            <tr>
              <th>{{ t('tools.2fa.table.account') }}</th>
              <th>{{ t('tools.2fa.table.secret') }}</th>
              <th>{{ t('tools.2fa.table.code') }}</th>
              <th>{{ t('tools.2fa.table.refresh') }}</th>
              <th class="actions-heading">
                {{ t('tools.2fa.table.actions') }}
              </th>
            </tr>
          </thead>
          <tbody>
            <tr v-for="account in filteredAccounts" :key="account.id">
              <td>
                <strong>{{ account.label }}</strong>
                <small v-if="account.email || account.issuer">{{ account.email || account.issuer }}</small>
              </td>
              <td>
                <code>•••• {{ account.secret.slice(-4) }}</code>
              </td>
              <td>
                <button
                  class="otp-code"
                  :aria-label="t('tools.2fa.actions.copyFor', { label: account.label })"
                  @click="copy(generateTOTP({ key: account.secret, now }))"
                >
                  {{ formatCode(account.secret) }}
                </button>
              </td>
              <td>
                <div class="countdown">
                  <n-progress type="line" :show-indicator="false" :percentage="(secondsRemaining / 30) * 100" />
                  <span>{{ secondsRemaining }}s</span>
                </div>
              </td>
              <td class="actions">
                <n-tooltip trigger="hover">
                  <template #trigger>
                    <n-button
                      quaternary
                      circle
                      :aria-label="t('tools.2fa.actions.copyFor', { label: account.label })"
                      @click="copy(generateTOTP({ key: account.secret, now }))"
                    >
                      <template #icon>
                        <icon-mdi-content-copy />
                      </template>
                    </n-button>
                  </template>
                  {{ t('tools.2fa.actions.copy') }}
                </n-tooltip>
                <n-tooltip trigger="hover">
                  <template #trigger>
                    <n-button
                      circle
                      quaternary
                      :aria-label="t('tools.2fa.actions.editFor', { label: account.label })"
                      @click="openEdit(account)"
                    >
                      <template #icon>
                        <icon-mdi-pencil-outline />
                      </template>
                    </n-button>
                  </template>
                  {{ t('tools.2fa.actions.edit') }}
                </n-tooltip>
                <n-tooltip trigger="hover">
                  <template #trigger>
                    <n-button
                      circle
                      quaternary
                      type="error"
                      :aria-label="t('tools.2fa.actions.deleteFor', { label: account.label })"
                      @click="removeAccount(account)"
                    >
                      <template #icon>
                        <icon-mdi-delete-outline />
                      </template>
                    </n-button>
                  </template>
                  {{ t('tools.2fa.actions.delete') }}
                </n-tooltip>
              </td>
            </tr>
          </tbody>
        </table>
      </div>

      <div class="mobile-list">
        <article v-for="account in filteredAccounts" :key="account.id" class="account-row">
          <div class="mobile-account">
            <strong>{{ account.label }}</strong>
            <small v-if="account.email || account.issuer">{{ account.email || account.issuer }}</small>
            <code>•••• {{ account.secret.slice(-4) }}</code>
          </div>
          <button
            class="otp-code"
            :aria-label="t('tools.2fa.actions.copyFor', { label: account.label })"
            @click="copy(generateTOTP({ key: account.secret, now }))"
          >
            {{ formatCode(account.secret) }}
          </button>
          <span class="mobile-seconds">{{ secondsRemaining }}s</span>
          <n-button
            circle
            quaternary
            :aria-label="t('tools.2fa.actions.editFor', { label: account.label })"
            @click="openEdit(account)"
          >
            <template #icon>
              <icon-mdi-pencil-outline />
            </template>
          </n-button>
          <n-button
            circle
            quaternary
            type="error"
            :aria-label="t('tools.2fa.actions.deleteFor', { label: account.label })"
            @click="removeAccount(account)"
          >
            <template #icon>
              <icon-mdi-delete-outline />
            </template>
          </n-button>
        </article>
      </div>
    </section>

    <n-modal
      :show="Boolean(editing)"
      preset="card"
      :title="t('tools.2fa.edit.title')"
      class="edit-modal"
      @update:show="
        (value) => {
          if (!value) editing = null;
        }
      "
    >
      <n-form label-placement="top">
        <n-form-item :label="t('tools.2fa.edit.label')">
          <n-input v-model:value="editLabel" />
        </n-form-item>
        <n-form-item :label="t('tools.2fa.edit.email')">
          <n-input v-model:value="editEmail" />
        </n-form-item>
        <n-form-item :label="t('tools.2fa.edit.secret')">
          <n-input
            v-model:value="editSecret"
            type="password"
            show-password-on="click"
            :input-props="sensitiveInputProps"
          />
        </n-form-item>
      </n-form>
      <template #footer>
        <div class="modal-actions">
          <n-button @click="editing = null">
            {{ t('tools.2fa.cancel') }}
          </n-button>
          <n-button type="primary" @click="saveEdit">
            {{ t('tools.2fa.save') }}
          </n-button>
        </div>
      </template>
    </n-modal>

    <n-modal
      :show="Boolean(confirmation)"
      preset="card"
      :title="confirmation === 'export' ? t('tools.2fa.export.title') : t('tools.2fa.deleteAll.title')"
      class="confirm-modal"
      @update:show="
        (value) => {
          if (!value) confirmation = null;
        }
      "
    >
      <n-alert v-if="confirmation === 'export'" type="warning" :bordered="false">
        {{ t('tools.2fa.export.warning') }}
      </n-alert>
      <p v-else>
        {{ t(temporaryAccounts ? 'tools.2fa.deleteAll.temporary' : 'tools.2fa.deleteAll.warning') }}
      </p>
      <template #footer>
        <div class="modal-actions">
          <n-button @click="confirmation = null">
            {{ t('tools.2fa.cancel') }}
          </n-button>
          <n-button :type="confirmation === 'clear' ? 'error' : 'primary'" @click="confirmAction">
            {{ confirmation === 'export' ? t('tools.2fa.export.confirm') : t('tools.2fa.deleteAll.confirm') }}
          </n-button>
        </div>
      </template>
    </n-modal>
  </div>
</template>

<style scoped lang="less">
.two-factor-tool {
  width: 100%;
  display: grid;
  gap: 28px;
}

.import-band,
.accounts-band {
  width: 100%;
}

.section-heading,
.accounts-toolbar,
.toolbar,
.account-count,
.modal-actions {
  display: flex;
  align-items: center;
}

.section-heading,
.accounts-toolbar {
  justify-content: space-between;
  gap: 16px;
  margin-bottom: 14px;
}

h2 {
  margin: 0;
  font-size: 20px;
  letter-spacing: 0;
}

p {
  margin: 4px 0 0;
  color: var(--n-text-color-3);
}

.toolbar {
  flex-wrap: wrap;
  gap: 8px;
  margin: 12px 0;
}

.error-list {
  margin: 0;
  padding-left: 20px;
}

.storage-error {
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 12px;
}

.accounts-toolbar .n-input {
  width: min(360px, 40vw);
}

.account-count {
  gap: 10px;
  white-space: nowrap;
}

.account-count span,
small {
  color: var(--n-text-color-3);
}

.desktop-table {
  overflow-x: auto;
  border-top: 1px solid var(--n-border-color);
}

table {
  width: 100%;
  border-collapse: collapse;
  table-layout: fixed;
}

th,
td {
  padding: 14px 12px;
  border-bottom: 1px solid var(--n-border-color);
  text-align: left;
  vertical-align: middle;
}

th {
  color: var(--n-text-color-3);
  font-size: 12px;
  font-weight: 600;
  text-transform: uppercase;
}

th:nth-child(1) {
  width: 27%;
}
th:nth-child(2) {
  width: 16%;
}
th:nth-child(3) {
  width: 20%;
}
th:nth-child(4) {
  width: 18%;
}
th:nth-child(5) {
  width: 132px;
}

td strong,
td small {
  display: block;
  overflow: hidden;
  text-overflow: ellipsis;
  white-space: nowrap;
}

.otp-code {
  appearance: none;
  padding: 0;
  border: 0;
  background: transparent;
  color: var(--n-text-color);
  cursor: pointer;
  font:
    600 24px/1.1 ui-monospace,
    SFMono-Regular,
    Menlo,
    monospace;
  letter-spacing: 0;
  white-space: nowrap;
}

.otp-code:hover {
  color: var(--n-color-target);
}

.countdown {
  display: grid;
  grid-template-columns: minmax(70px, 1fr) 30px;
  align-items: center;
  gap: 8px;
}

.actions,
.actions-heading {
  text-align: right;
  white-space: nowrap;
}

.mobile-list {
  display: none;
}

.modal-actions {
  justify-content: flex-end;
  gap: 8px;
}

:deep(.edit-modal) {
  width: min(520px, calc(100vw - 32px));
}

:deep(.confirm-modal) {
  width: min(540px, calc(100vw - 32px));
}

@media (max-width: 760px) {
  .section-heading,
  .accounts-toolbar {
    align-items: flex-start;
    flex-wrap: wrap;
  }

  .accounts-toolbar .n-input {
    order: 3;
    width: 100%;
  }

  .desktop-table {
    display: none;
  }

  .mobile-list {
    display: grid;
    border-top: 1px solid var(--n-border-color);
  }

  .account-row {
    display: grid;
    grid-template-columns: minmax(90px, 1fr) auto 28px 34px 34px;
    align-items: center;
    gap: 8px;
    min-height: 68px;
    border-bottom: 1px solid var(--n-border-color);
  }

  .mobile-account {
    min-width: 0;
  }

  .mobile-account strong,
  .mobile-account small,
  .mobile-account code {
    display: block;
    overflow: hidden;
    text-overflow: ellipsis;
    white-space: nowrap;
  }

  .mobile-seconds {
    color: var(--n-text-color-3);
    font-variant-numeric: tabular-nums;
  }

  .otp-code {
    font-size: 20px;
  }
}

@media (max-width: 480px) {
  .account-row {
    grid-template-columns: minmax(64px, 1fr) auto 28px 34px 34px;
  }

  .toolbar .n-button {
    flex: 1 1 calc(50% - 8px);
  }
}
</style>
