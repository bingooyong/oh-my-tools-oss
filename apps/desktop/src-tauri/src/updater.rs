//! Updater skeleton (phase 6) — failure must not brick the app.

#[derive(Debug, Clone, PartialEq, Eq)]
pub enum UpdateCheck {
    Disabled,
    UpToDate,
    Available { version: String },
    Failed { message: String },
}

/// Without configured endpoint/keys, updater is disabled (non-fatal).
pub fn check_for_updates(endpoint: Option<&str>) -> UpdateCheck {
    match endpoint {
        None | Some("") => UpdateCheck::Disabled,
        Some(_) => {
            // Real network check deferred until secrets + endpoint exist.
            // Never panic / never force-quit on failure.
            UpdateCheck::Failed {
                message: "updater endpoint configured but network check not enabled in this build".into(),
            }
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn disabled_without_endpoint() {
        assert_eq!(check_for_updates(None), UpdateCheck::Disabled);
        assert_eq!(check_for_updates(Some("")), UpdateCheck::Disabled);
    }

    #[test]
    fn failure_is_soft() {
        match check_for_updates(Some("https://example.invalid/updates")) {
            UpdateCheck::Failed { message } => assert!(!message.is_empty()),
            other => panic!("expected Failed, got {other:?}"),
        }
    }
}
