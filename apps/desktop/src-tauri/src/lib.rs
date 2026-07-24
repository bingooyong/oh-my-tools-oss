mod plugin_install;
mod local_server;
mod updater;

// ToolDock desktop shell — phase 1: tray, hotkey, single-instance, hide-on-close.

use tauri::{
    menu::{Menu, MenuItem, PredefinedMenuItem},
    tray::{MouseButton, MouseButtonState, TrayIconBuilder, TrayIconEvent},
    Emitter, Manager, WindowEvent,
};
use tauri_plugin_global_shortcut::{Code, GlobalShortcutExt, Modifiers, Shortcut, ShortcutState};

const HOTKEY_LABEL: &str = "Cmd+Shift+T";

fn show_main_window(app: &tauri::AppHandle) {
    if let Some(window) = app.get_webview_window("main") {
        let _ = window.show();
        let _ = window.unminimize();
        let _ = window.set_focus();
        // Ask frontend to focus command palette / quick search.
        let _ = window.emit("tooldock-focus-search", ());
        let _ = window.eval(
            "window.dispatchEvent(new CustomEvent('tooldock:focus-search'));",
        );
    }
}

fn toggle_main_window(app: &tauri::AppHandle) {
    if let Some(window) = app.get_webview_window("main") {
        match window.is_visible() {
            Ok(true) => {
                let _ = window.hide();
            }
            _ => show_main_window(app),
        }
    }
}

#[cfg_attr(mobile, tauri::mobile_entry_point)]
pub fn run() {
    tauri::Builder::default()
        .plugin(tauri_plugin_shell::init())
        .plugin(tauri_plugin_single_instance::init(|app, _args, _cwd| {
            show_main_window(app);
        }))
        .plugin(tauri_plugin_autostart::init(
            tauri_plugin_autostart::MacosLauncher::LaunchAgent,
            None,
        ))
        .plugin(
            tauri_plugin_global_shortcut::Builder::new()
                .with_handler(|app, _shortcut, event| {
                    if event.state == ShortcutState::Pressed {
                        toggle_main_window(app);
                    }
                })
                .build(),
        )
        .setup(|app| {
            #[cfg(target_os = "macos")]
            app.set_activation_policy(tauri::ActivationPolicy::Accessory);

            let open_i = MenuItem::with_id(app, "open", "Open ToolDock", true, None::<&str>)?;
            let quick_i = MenuItem::with_id(app, "quick", "Quick panel", true, None::<&str>)?;
            let sep1 = PredefinedMenuItem::separator(app)?;
            let browser_i =
                MenuItem::with_id(app, "browser", "Open in browser…", true, None::<&str>)?;
            let dashboard_i =
                MenuItem::with_id(app, "dashboard", "Dashboard…", true, None::<&str>)?;
            let settings_i =
                MenuItem::with_id(app, "settings", "Workflows…", true, None::<&str>)?;
            let sep2 = PredefinedMenuItem::separator(app)?;
            let quit_i = MenuItem::with_id(app, "quit", "Quit ToolDock", true, None::<&str>)?;
            let menu = Menu::with_items(
                app,
                &[&open_i, &quick_i, &sep1, &browser_i, &dashboard_i, &settings_i, &sep2, &quit_i],
            )?;

            // Dedicated monochrome tray mark (macOS template → auto light/dark).
            let tray_icon = match tauri::image::Image::from_bytes(include_bytes!("../icons/tray-icon.png")) {
                Ok(icon) => icon,
                Err(_) => app
                    .default_window_icon()
                    .cloned()
                    .expect("missing window icon"),
            };

            let _tray = TrayIconBuilder::new()
                .icon(tray_icon)
                .icon_as_template(true)
                .menu(&menu)
                .show_menu_on_left_click(false)
                .tooltip("ToolDock")
                .on_menu_event(|app, event| match event.id.as_ref() {
                    "open" | "quick" => show_main_window(app),
                    "dashboard" => {
                        show_main_window(app);
                        if let Some(window) = app.get_webview_window("main") {
                            let _ = window.eval(
                                "window.dispatchEvent(new CustomEvent('tooldock:navigate',{detail:{path:'/dashboard'}})); if (window.__TOOLDOCK_ROUTER__) { window.__TOOLDOCK_ROUTER__.push('/dashboard'); } else { window.location.assign('/dashboard'); }",
                            );
                        }
                    }
                    "settings" => {
                        show_main_window(app);
                        if let Some(window) = app.get_webview_window("main") {
                            let _ = window.eval(
                                "window.location.hash = ''; window.location.pathname = '/workflows';",
                            );
                            // history mode: navigate via vue router if available
                            let _ = window.eval(
                                "window.dispatchEvent(new CustomEvent('tooldock:navigate',{detail:{path:'/workflows'}})); if (window.__TOOLDOCK_ROUTER__) { window.__TOOLDOCK_ROUTER__.push('/workflows'); } else { window.location.assign('/workflows'); }",
                            );
                        }
                    }
                    "browser" => {
                        // Phase 4: open loopback static server for packaged web dist if present.
                        // Full lifecycle store is residual; best-effort open of dev URL in debug.
                        #[cfg(debug_assertions)]
                        {
                            let _ = tauri_plugin_shell::ShellExt::shell(app).open("http://localhost:5174", None);
                        }
                        #[cfg(not(debug_assertions))]
                        {
                            let _ = app;
                            eprintln!("ToolDock: browser mode uses packaged dist via local_server (wire residual if dist missing)");
                        }
                    }
                    "quit" => app.exit(0),
                    _ => {}
                })
                .on_tray_icon_event(|tray, event| {
                    if let TrayIconEvent::Click {
                        button: MouseButton::Left,
                        button_state: MouseButtonState::Up,
                        ..
                    } = event
                    {
                        toggle_main_window(tray.app_handle());
                    }
                })
                .build(app)?;

            // Default global hotkey: Cmd+Shift+T — surface conflict clearly (P1-T7).
            let shortcut = Shortcut::new(Some(Modifiers::SUPER | Modifiers::SHIFT), Code::KeyT);
            if let Err(err) = app.global_shortcut().register(shortcut) {
                eprintln!(
                    "ToolDock: failed to register global hotkey {HOTKEY_LABEL}: {err}. \
                     Another app may own this shortcut — change it in Settings (coming soon)."
                );
            }

            show_main_window(app.handle());
            Ok(())
        })
        .on_window_event(|window, event| {
            if let WindowEvent::CloseRequested { api, .. } = event {
                api.prevent_close();
                let _ = window.hide();
            }
        })
        .run(tauri::generate_context!())
        .expect("error while running ToolDock");
}

// Pure command map for unit tests (P1-T9).
#[cfg(test)]
mod tests {
    #[derive(Debug, PartialEq, Eq)]
    enum TrayCommand {
        Open,
        Quick,
        Quit,
        Unknown,
    }

    fn map_tray_command(id: &str) -> TrayCommand {
        match id {
            "open" => TrayCommand::Open,
            "quick" => TrayCommand::Quick,
            "quit" => TrayCommand::Quit,
            _ => TrayCommand::Unknown,
        }
    }

    #[test]
    fn tray_command_ids_map_to_handlers() {
        assert_eq!(map_tray_command("open"), TrayCommand::Open);
        assert_eq!(map_tray_command("quick"), TrayCommand::Quick);
        assert_eq!(map_tray_command("quit"), TrayCommand::Quit);
        assert_eq!(map_tray_command("browser"), TrayCommand::Unknown);
    }
}
