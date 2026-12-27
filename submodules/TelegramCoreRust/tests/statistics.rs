mod common;

use common::invoke;
use serde_json::json;

#[test]
fn on_demand_graph_encodes_as_empty_and_loses_its_token_on_reload() {
    let input = json!({"type": 0, "token": "load-more"});
    let actual = invoke("statistics", input);
    assert_eq!(
        actual,
        json!({
            "empty": false, "token": "load-more",
            "encoded": {"type": 3, "token": "load-more"}, "preserved": false
        })
    );
}

#[test]
fn failed_graph_keeps_the_error_but_drops_unrelated_fields() {
    let input = json!({"type": 1, "error": "RETRY", "data": "stale", "token": "stale"});
    let actual = invoke("statistics", input);
    assert_eq!(
        actual,
        json!({
            "empty": true, "token": null,
            "encoded": {"type": 1, "error": "RETRY"}, "preserved": true
        })
    );
}

#[test]
fn loaded_graph_treats_chart_data_as_an_opaque_string() {
    let input = json!({"type": 2, "data": "not JSON", "token": null});
    let actual = invoke("statistics", input);
    assert_eq!(
        actual,
        json!({
            "empty": false, "token": null,
            "encoded": {"type": 2, "data": "not JSON"}, "preserved": true
        })
    );
}

#[test]
fn empty_zoom_token_is_distinct_from_a_missing_token() {
    let input = json!({"type": 2, "token": "", "data": "[]"});
    let actual = invoke("statistics", input);
    assert_eq!(
        actual,
        json!({
            "empty": false, "token": "",
            "encoded": {"type": 2, "token": "", "data": "[]"}, "preserved": true
        })
    );
}

#[test]
fn unknown_graph_tag_discards_payload_and_normalizes_to_empty() {
    let input = json!({"type": 2147483647, "token": 99, "data": [1, 2]});
    let actual = invoke("statistics", input);
    assert_eq!(
        actual,
        json!({"empty": true, "token": null, "encoded": {"type": 3}, "preserved": true})
    );
}

#[test]
fn loaded_graph_requires_string_data_even_with_a_zoom_token() {
    let input = json!({"type": 2, "token": "zoom", "data": {"columns": []}});
    let actual = invoke("statistics", input);
    assert_eq!(actual, json!({"typeMismatch": "data"}));
}
