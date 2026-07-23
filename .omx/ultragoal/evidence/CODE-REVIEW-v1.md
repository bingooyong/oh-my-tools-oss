# Code review notes (post first-usable + stretch)

## Strengths
- Registry anti-drift hard gate for MVP tools
- Pure helpers for recent/favorites avoid i18n test trap
- Rust security boundaries: plugin path validation, loopback-only server
- Soft-fail updater + signing residual policy documented

## Risks / follow-ups
1. Tray browser production path should bind `LocalStaticServer` to `frontendDist` (residual TD-4)
2. Plugin install UX not end-to-end (residual TD-3)
3. Iframe host Vue component missing (residual TD-5)
4. Upstream `vue-tsc` residual remains; CI intentionally gates on vite/vitest/cargo
5. Dead-code warnings on unused enum variants — cleanup later

## Verdict
Implementation-ready for daily local use of five MVP tools + menubar shell; stretch foundations in place with documented soft residuals (not phase blockers per ralplan).
