use serde_json::{json, Value};

fn observe(kind: &str) -> Value {
    super::require_linked_backend();
    crate::common::batch("linked-z5t_values", &[json!({ "kind": kind })])
        .pop()
        .unwrap()
}

fn on_ios() -> bool {
    super::reference_platform() == "ios"
}

#[test]
fn a_lone_surrogate_is_replaced_when_parsing_json_and_cannot_be_rendered() {
    assert_eq!(
        observe("json"),
        json!({
            "loneString": true,
            "loneDocument": false,
            "loneDocumentUnits": [91, 34, 65533, 34, 93],
            "loneRendered": null,
            "rendered": "[1,\"a\",true,null]",
            "parsed": "[2,\"b\"]"
        })
    );
}

#[test]
fn engine_short_log_lines_reach_the_critical_log_newest_first() {
    assert_eq!(
        observe("shortLog"),
        json!({"lines": ["z5t second", "z5t first"]})
    );
}

#[test]
fn the_cloud_backup_context_exists_where_cloud_data_is_built_in() {
    let swift_package = std::env::var_os("TELEGRAM_CORE_LINKED_BUNDLE").is_some_and(|bundle| {
        std::path::Path::new(&bundle).ends_with("TelegramCoreRustPackageTests.xctest")
    });
    let context = if on_ios() && !swift_package {
        json!("CloudDataContextImpl")
    } else {
        json!(null)
    };
    assert_eq!(observe("cloudContext"), json!({ "context": context }));
}

#[test]
fn pixel_dimensions_truncate_sizes_toward_zero() {
    let expected = if on_ios() {
        json!({"fromSize": [12, -3], "size": [7, 9]})
    } else {
        json!({"fields": [12, -3]})
    };
    assert_eq!(observe("pixelDimensions"), expected);
}

#[test]
fn reachability_maps_to_the_network_type_of_the_platform() {
    let expected = if on_ios() {
        json!({
            "technologies": [
                "gprs", "edge", "edge", "lte", "thirdG", "thirdG", "thirdG", "thirdG", "thirdG",
                "thirdG", "thirdG", "unknown"
            ],
            "mapped": ["none", "wifi", "cellular-lte"],
            "emitted": true,
            "known": true,
            "repeats": false
        })
    } else {
        json!({
            "mapped": ["none", "wifi", "wifi"],
            "emitted": true,
            "known": true,
            "repeats": false
        })
    };
    assert_eq!(observe("networkType"), expected);
}

#[test]
fn a_failure_description_built_without_a_request_carries_no_sizes() {
    assert_eq!(
        observe("requestDescription"),
        json!({"info": [10.5, 4, "upload.getFile"], "bytes": [0, 0]})
    );
}
