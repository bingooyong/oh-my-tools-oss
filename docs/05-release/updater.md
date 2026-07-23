# Updater skeleton

- Tauri updater endpoints configured only when signing key present.
- Update failure **must not brick** the app: keep last good binary; surface non-blocking UI.
- Check-for-updates tray item remains grayed until updater keys + endpoint exist.
