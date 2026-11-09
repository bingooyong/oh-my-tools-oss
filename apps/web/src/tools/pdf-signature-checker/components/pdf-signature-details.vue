<script setup lang="ts">
import type { SignatureInfo } from '../pdf-signature-checker.types';

const props = defineProps<{ signature: SignatureInfo }>();
const { signature } = toRefs(props);
type Certificate = SignatureInfo['meta']['certs'][number];

function asValidityPeriod(value: unknown): Certificate['validityPeriod'] {
  return value as Certificate['validityPeriod'];
}

function asCertificateParty(value: unknown): Certificate['issuedBy'] {
  return value as Certificate['issuedBy'];
}

const tableHeaders = {
  validityPeriod: 'Validity period',
  issuedBy: 'Issued by',
  issuedTo: 'Issued to',
  pemCertificate: 'PEM certificate',
};

const certs = computed(() => signature.value.meta.certs.map((certificate, index) => ({
  ...certificate,
  validityPeriod: {
    notBefore: new Date(certificate.validityPeriod.notBefore).toLocaleString(),
    notAfter: new Date(certificate.validityPeriod.notAfter).toLocaleString(),
  },
  certificateName: `Certificate ${index + 1}`,
})),
);
</script>

<template>
  <div flex flex-col gap-2>
    <c-table :data="certs" :headers="tableHeaders">
      <template #validityPeriod="{ value }">
        <c-key-value-list
          :items="[{
            label: 'Not before',
            value: asValidityPeriod(value).notBefore,
          }, {
            label: 'Not after',
            value: asValidityPeriod(value).notAfter,
          }]"
        />
      </template>

      <template #issuedBy="{ value }">
        <c-key-value-list
          :items="[{
            label: 'Common name',
            value: asCertificateParty(value).commonName,
          }, {
            label: 'Organization name',
            value: asCertificateParty(value).organizationName,
          }, {
            label: 'Country name',
            value: asCertificateParty(value).countryName,
          }, {
            label: 'Locality name',
            value: asCertificateParty(value).localityName,
          }, {
            label: 'Organizational unit name',
            value: asCertificateParty(value).organizationalUnitName,
          }, {
            label: 'State or province name',
            value: asCertificateParty(value).stateOrProvinceName,
          }]"
        />
      </template>

      <template #issuedTo="{ value }">
        <c-key-value-list
          :items="[{
            label: 'Common name',
            value: asCertificateParty(value).commonName,
          }, {
            label: 'Organization name',
            value: asCertificateParty(value).organizationName,
          }, {
            label: 'Country name',
            value: asCertificateParty(value).countryName,
          }, {
            label: 'Locality name',
            value: asCertificateParty(value).localityName,
          }, {
            label: 'Organizational unit name',
            value: asCertificateParty(value).organizationalUnitName,
          }, {
            label: 'State or province name',
            value: asCertificateParty(value).stateOrProvinceName,
          }]"
        />
      </template>

      <template #pemCertificate="{ value }">
        <c-modal-value :value="String(value)" label="View PEM cert">
          <template #value>
            <div break-all text-xs>
              {{ value }}
            </div>
          </template>
        </c-modal-value>
      </template>
    </c-table>
  </div>
</template>
