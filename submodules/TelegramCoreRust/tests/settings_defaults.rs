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

#[test]
fn server_flags_replace_both_lists_without_normalizing_titles_or_removing_duplicates() {
    let link = json!({"domain":"a.example","url":"https://a.example/","title":"Café","favicon":"-9223372036854775808"});
    let other = json!({"domain":"b.example","url":"","title":"","favicon":null});
    let previous =
        json!({"external":true,"externalExceptions":[],"inAppExceptions":[link],"hash":"-9"});
    for (flags, enabled) in [
        (0, false),
        (1, true),
        (2, false),
        (3, true),
        (i32::MIN, false),
        (-1, true),
    ] {
        let input = json!({"operation":"api","flags":flags,"hash":"9223372036854775807","externalExceptions":[link,link],"inAppExceptions":[other],"settings":previous});
        let actual = invoke("settings-defaults", input);
        assert_eq!(
            actual,
            json!({"external":enabled,"hash":"9223372036854775807","externalExceptions":[link,link],"inAppExceptions":[other]})
        );
    }
}

#[test]
fn unchanged_reply_distinguishes_a_cold_cache_from_an_explicit_setting() {
    let previous = json!({"external":true,"externalExceptions":[],"inAppExceptions":[],"hash":"-9223372036854775808"});
    let empty = invoke(
        "settings-defaults",
        json!({"operation":"api","notModified":true}),
    );
    let cached = invoke(
        "settings-defaults",
        json!({"operation":"api","notModified":true,"settings":previous}),
    );
    assert_eq!(
        empty,
        json!({"external":false,"externalExceptions":[],"inAppExceptions":[],"hash":"0"})
    );
    assert_eq!(cached, previous);
}

#[test]
fn deletion_target_is_tri_state_and_every_edit_invalidates_the_hash() {
    let old = json!({"domain":"A","url":"x","title":"old","favicon":null});
    let keep = json!({"domain":"a","url":"X","title":"keep","favicon":"-1"});
    let new = json!({"domain":"B","url":"x","title":"new","favicon":"2"});
    let settings = json!({"external":true,"hash":"-8","externalExceptions":[old,keep],"inAppExceptions":[keep,old]});
    for (target, delete, external, internal) in [
        (Some(true), true, json!([keep]), json!([keep, old])),
        (Some(false), true, json!([old, keep]), json!([keep])),
        (None, true, json!([keep]), json!([keep])),
        (Some(true), false, json!([keep, new]), json!([keep, old])),
        (Some(false), false, json!([old, keep]), json!([keep, new])),
        (None, false, json!([old, keep]), json!([keep, old])),
    ] {
        let actual = invoke(
            "settings-defaults",
            json!({"operation":"apply","target":target,"delete":delete,"settings":settings,"exception":new}),
        );
        assert_eq!(
            actual,
            json!({"external":true,"hash":"0","externalExceptions":external,"inAppExceptions":internal})
        );
    }
}

#[test]
fn persisted_browser_settings_require_typed_fields_and_keep_signed_limits() {
    let record = json!({"openExternalBrowser":true,"externalExceptions":[{"domain":"a","url":"","title":"A","favicon":i64::MIN}],"inAppExceptions":[],"hash":i64::MAX});
    let decode = |value: serde_json::Value| {
        invoke(
            "settings-defaults",
            json!({"operation":"codec","stored":value.to_string()}),
        )
    };
    assert_eq!(
        decode(record.clone()),
        json!({"accepted":true,"value":{"external":true,"externalExceptions":[{"domain":"a","url":"","title":"A","favicon":"-9223372036854775808"}],"inAppExceptions":[],"hash":"9223372036854775807"}})
    );
    for field in [
        "openExternalBrowser",
        "externalExceptions",
        "inAppExceptions",
        "hash",
    ] {
        let mut missing = record.clone();
        missing.as_object_mut().unwrap().remove(field);
        assert_eq!(decode(missing), json!({"accepted":false}));
    }
    let mut bad = record;
    bad["externalExceptions"][0]["favicon"] = json!("1");
    assert_eq!(decode(bad), json!({"accepted":false}));
}
