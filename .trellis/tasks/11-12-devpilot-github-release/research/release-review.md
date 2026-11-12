# Release infrastructure review

Independent read-only review on 2026-11-12. No code mutation, build, test run, service action, git mutation or GitHub publication was performed by this lane. Only this report was written.

## Verdict

No actionable blocker found in the reviewed release script, new tag workflow, native workflow prerequisite edits or release instructions. Hosted jobs are reported by the root as blocked before execution by account billing; this source review does not turn those jobs into a pass. Authorized fallback must build and package the exact clean final tag locally, and identify that provenance in the published notes/evidence.

## Checked contracts

- **Monorepo isolation:** only `mac-devpilot-v*` triggers the new release workflow. A stricter full version regex is applied before build. Existing ToolDock `v*` workflow is unchanged. Both create and publish explicitly use `--latest=false`; no repository visibility mutation exists.
- **Source/tag checks:** workflow verifies tag commit equals HEAD, tag belongs to main ancestry, checkout is clean and plist version matches. Inputs are carried through an environment variable and quoted rather than interpolated into shell code. Package `--tag` independently requires exact local tag HEAD plus clean status and matching bundle/source version/build number. Publication checks remote tag commit and provenance commit/version/tag before creation.
- **Build boundary:** release build checks out the tag on a fresh runner, installs/checks tmux and Node before the required integration suites, runs Core tests, then the existing universal Release/ad-hoc build and packaging/smoke. Native main CI now also provisions the tools and watches release workflow/docs changes.
- **Credentials/permissions:** default contents permission is read; the build checkout disables persisted credentials; only the separate publish job receives contents write. No Apple signing or notarization secrets are read. There is no force-push/tag rewrite or release asset clobber.
- **Publication staging:** verified assets upload only after a successful build; publish verifies checksums, exact seven-file asset set and provenance. Existing Release causes refusal. A new Release is created as a draft; uploaded asset names are compared before publication. A partial draft is retained for an explicit recovery decision, documented in RELEASE.md.
- **Package payload:** only App, Applications symlink and four fixed documentation/example files enter the DMG. Standalone release assets additionally contain provenance and checksums. No user config, trust, ownership, logs, rollback or local verification logs enter the public asset set.
- **Bundle checks:** expected identifier/version/build number, deep strict signature plus each executable's ad-hoc signature, both arm64/x86_64 slices, helper refusal smoke. Internal bundle symlinks are recorded; links escaping the App and nonregular entries fail. Staging bytes and mounted bundle/document hashes are compared.
- **Cleanup/overwrite:** output must be empty/absent; output symlink rejected; final file copies use exclusive create. Staging is a fresh mkdtemp. The DMG is read-only/nobrowse/noautoopen mounted at an owned location, detached without force, and a still-mounted stage is retained rather than recursively removed.

## Provenance limit and local fallback

`package-release.py` consumes a prebuilt App. It records the packaging checkout's SHA and verifies bundle/source version/build, but cannot by itself establish which source produced an arbitrary same-version `--app`. RELEASE.md states this limitation operationally: local publishers must rebuild from the exact clean tag. The hosted workflow's fresh checkout/build sequence supplies that relationship; the billing-blocked fallback must do the same and retain actual build evidence. Do not reuse the older locally installed 0.1.0 bundle solely because its version matches.

Repository visibility must remain private as currently configured. An asset published in that repository is available to its authorized users, not a reason to convert repository visibility. No GitHub-hosted test/build success claim is justified while jobs never start.

## Verification

- Ruff check + Ruff format check of package-release.py: PASS.
- Python AST parsing and `--help`: PASS; no build or packaging side effects in this check.
- System Ruby YAML parse of both workflows: PASS. Local Python has no PyYAML, so it was not used or installed.
- Every workflow `run` body: `bash -n` and ShellCheck PASS. Actionlint was not installed; actual GitHub workflow run is still needed when account runners become available.
- Git diff whitespace and RELEASE.md local links: PASS.
- Installed gh help confirms create/edit draft/latest flags and create verify-tag semantics.
- Build/type-check/Core tests/DMG creation/Release download checks: root-owned, not executed by this review lane.

## Reviewed bytes

```json
{
  "apps/mac-devpilot/scripts/package-release.py": "883cd2e5c54c2738ccdfe6b90eaa38ffa5d7533b3053fe5751885a7c83b7d8cc",
  ".github/workflows/mac-devpilot-release.yml": "16e06d5640c2b2135325c77004c101e889ec3afd987540863a56507bdeab68ec",
  ".github/workflows/mac-devpilot.yml": "5bb8a82dccf612bd2d8dd30d4f76dce5d0eb067e5981745221913ef7ac15eeaf",
  "apps/mac-devpilot/docs/RELEASE.md": "1ccb2d3868d891245bf7557777b2a3508109f2c77604d66ddab8cac85d6660a4"
}
```
