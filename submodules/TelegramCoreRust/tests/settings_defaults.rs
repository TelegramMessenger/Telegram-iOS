mod common;

use common::invoke;
use serde_json::json;

#[test]
fn browser_defaults_open_links_in_app_without_exceptions() {
    let input = json!({"operation": "default"});
    let actual = invoke("settings-defaults", input);
    assert_eq!(
        actual,
        json!({"external": false, "externalExceptions": [], "inAppExceptions": [], "hash": "0"})
    );
}

#[test]
fn changing_the_default_browser_keeps_existing_exceptions_and_resets_hash() {
    let input = json!({
        "operation": "toggle", "external": true,
        "settings": {
            "external": false, "hash": "9007199254740997", "externalExceptions": [],
            "inAppExceptions": [{"domain": "reader.example", "url": "https://reader.example/", "title": "Reader"}]
        }
    });
    let actual = invoke("settings-defaults", input);
    assert_eq!(
        actual,
        json!({
            "external": true, "hash": "0", "externalExceptions": [],
            "inAppExceptions": [{"domain": "reader.example", "url": "https://reader.example/", "title": "Reader", "favicon": null}]
        })
    );
}

#[test]
fn external_exception_upsert_replaces_domain_and_url_matches_in_that_list() {
    let replacement = json!({"domain": "docs.example", "url": "https://docs.example/new", "title": "New", "favicon": "9223372036854775807"});
    let unaffected = json!({"domain": "mail.example", "url": "https://mail.example/", "title": "Mail", "favicon": null});
    let input = json!({
        "operation": "apply", "target": true, "delete": false, "exception": replacement.clone(),
        "settings": {
            "external": false, "hash": "41",
            "externalExceptions": [
                {"domain": "docs.example", "url": "https://docs.example/old", "title": "Old"},
                {"domain": "mirror.example", "url": "https://docs.example/new", "title": "Alias"},
                unaffected.clone()
            ],
            "inAppExceptions": [{"domain": "docs.example", "url": "https://docs.example/app", "title": "In app"}]
        }
    });
    let actual = invoke("settings-defaults", input);
    assert_eq!(
        actual,
        json!({
            "external": false, "hash": "0", "externalExceptions": [unaffected, replacement],
            "inAppExceptions": [{"domain": "docs.example", "url": "https://docs.example/app", "title": "In app", "favicon": null}]
        })
    );
}

#[test]
fn untargeted_deletion_matches_empty_urls_only_by_domain_in_both_lists() {
    let removed = json!({"domain": "remove.example", "url": "", "title": "Remove"});
    let kept = json!({"domain": "keep.example", "url": "", "title": "Keep", "favicon": null});
    let input = json!({
        "operation": "apply", "target": null, "delete": true, "exception": removed.clone(),
        "settings": {
            "external": true, "hash": "-83", "externalExceptions": [removed.clone(), kept.clone()],
            "inAppExceptions": [kept.clone(), removed]
        }
    });
    let actual = invoke("settings-defaults", input);
    assert_eq!(
        actual,
        json!({"external": true, "hash": "0", "externalExceptions": [kept.clone()], "inAppExceptions": [kept]})
    );
}
